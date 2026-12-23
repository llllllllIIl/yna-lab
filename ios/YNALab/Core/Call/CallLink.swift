import Foundation

/// The connection of a call. It comes back by itself after a drop and asks for what was missed; what is worth sending again
/// is decided by `CallMachine`.
@MainActor
final class CallLink {
    var onMessage: (FromPC) -> Void = { _ in }
    /// The samples of a sentence, 16 bits.
    var onSound: (_ id: String, _ rate: Double, Data) -> Void = { _, _, _ in }
    var onLost: () -> Void = {}

    private let request: @MainActor () -> URLRequest?
    /// Asked at every connection: what Claude must know has changed in the meantime.
    private let hello: @MainActor (_ lastSeq: Int) -> ToPC.Hello?
    private var lastSeq = 0
    private var worker: Task<Void, Never>?
    private var pause: Task<Void, Never>?
    private var socket: BridgeSocket?
    private var outgoing: AsyncStream<JSONValue>.Continuation?
    private var failures = 0
    private var isClosed = false

    private static let waits: [Duration] = [.milliseconds(300), .milliseconds(700), .milliseconds(1500), .seconds(3), .seconds(5)]

    init(request: @escaping @MainActor () -> URLRequest?, hello: @escaping @MainActor (_ lastSeq: Int) -> ToPC.Hello?) {
        self.request = request
        self.hello = hello
    }

    func open() {
        guard worker == nil else { return }
        worker = Task { [weak self] in
            while let self, !isClosed {
                await converse()
                if !isClosed { await rest() }
            }
        }
    }

    /// Nothing is sent while there is no connection: the caller sends again when it is back.
    func send(_ message: ToPC) { outgoing?.yield(message.json) }

    /// The network changed, or the user wants it now.
    func tryNow() {
        failures = 0
        pause?.cancel()
    }

    /// The connection is there but does not work.
    func startOver() { socket?.close() }

    /// Says goodbye: the PC does not have to wait for a phone that will not come back.
    func close() {
        isClosed = true
        pause?.cancel()
        guard let socket else { return }
        self.socket = nil
        Task {
            try? await socket.send(ToPC.bye.json)
            socket.close()
        }
    }

    private func rest() async {
        let wait = Self.waits[min(failures, Self.waits.count - 1)]
        failures += 1
        let pause = Task<Void, Never> { try? await Task.sleep(for: wait) }
        self.pause = pause
        await pause.value
    }

    private func converse() async {
        guard let request = self.request(), let hello = self.hello(lastSeq) else { return }
        // Pings every two seconds: eight seconds of silence are a dead connection.
        let socket = BridgeSocket(request, pingEvery: 4)
        let (messages, outgoing) = AsyncStream.makeStream(of: JSONValue.self)
        self.socket = socket
        self.outgoing = outgoing
        socket.connect()
        outgoing.yield(ToPC.hello(hello))
        // One writer: the order of what is sent matters.
        let writer = Task {
            for await message in messages {
                do { try await socket.send(message) } catch { return socket.close() }
            }
        }
        var expected: (id: String, rate: Double)?
        do {
            for try await message in socket.messages {
                guard self.socket === socket else { break }
                switch message {
                case .text(let data):
                    expected = nil
                    if case .audio(let id, let rate)? = receive(data) { expected = (id, rate) }
                case .binary(let data):
                    if let expected { onSound(expected.id, expected.rate, data) }
                    expected = nil
                }
            }
        } catch {
            PhoneLog.warning(.call, "connection fell", ["code": String((error as NSError).code)])
        }
        outgoing.finish()
        socket.close()
        writer.cancel()
        guard self.socket === socket else { return }
        self.socket = nil
        self.outgoing = nil
        onLost()
    }

    /// The new message, nil when it is a repetition or something this version does not know.
    private func receive(_ data: Data) -> FromPC? {
        do {
            guard let numbered = try FromPC.parse(data) else { return nil }
            if case .ready(let resumed, _, _) = numbered.message {
                failures = 0
                // A new call on the PC counts from the beginning.
                lastSeq = resumed ? max(lastSeq, numbered.seq) : numbered.seq
            } else {
                guard numbered.seq > lastSeq else { return nil }
                lastSeq = numbered.seq
            }
            onMessage(numbered.message)
            return numbered.message
        } catch {
            PhoneLog.error(.call, "message not understood", ["error": String(describing: error).prefix(200).description])
            return nil
        }
    }
}
