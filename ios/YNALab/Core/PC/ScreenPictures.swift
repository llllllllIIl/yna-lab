import Observation
import UIKit

/// The monitors for the previews of the app. Each monitor has one source, however many views show it, and no source when
/// nobody looks. The last picture stays, also when the PC goes away.
@MainActor
@Observable
final class ScreenPictures {
    private(set) var images: [Int: UIImage] = [:]

    private struct Look {
        let screen: Int
        let isLive: Bool
    }

    private struct Source {
        let isLive: Bool
        let task: Task<Void, Never>
    }

    @ObservationIgnored private let connection: Connection
    @ObservationIgnored private var looks: [UUID: Look] = [:]
    @ObservationIgnored private var sources: [Int: Source] = [:]

    init(connection: Connection) { self.connection = connection }

    /// Keeps the picture of a monitor fresh until the task is cancelled.
    func follow(_ screen: Int, isLive: Bool) async {
        let id = UUID()
        looks[id] = Look(screen: screen, isLive: isLive)
        update(screen)
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(600)) }
        looks[id] = nil
        update(screen)
    }

    func connectionChanged() {
        for screen in Set(looks.values.map(\.screen)).union(sources.keys) { update(screen) }
    }

    /// The most demanding view decides.
    private func update(_ screen: Int) {
        let wanted = connection.isOnline ? looks.values.filter { $0.screen == screen } : []
        let isLive = wanted.contains(where: \.isLive)
        if let source = sources[screen] {
            if !wanted.isEmpty, source.isLive == isLive { return }
            source.task.cancel()
            sources[screen] = nil
        }
        guard !wanted.isEmpty else { return }
        sources[screen] = Source(isLive: isLive, task: Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if isLive { await self.film(screen) } else { await self.photograph(screen) }
                try? await Task.sleep(for: .seconds(isLive ? 1.5 : self.isNear ? 8 : 20))
            }
        })
    }

    /// Over the mobile network smaller pictures, and fewer.
    private var isNear: Bool { connection.current?.kind.isLocal ?? true }

    private func photograph(_ screen: Int) async {
        do {
            await take(try await connection.client.snapshot(screen: screen, width: 960), screen)
        } catch {
            connection.report(error)
        }
    }

    /// The PC sends a picture only when something changes on the monitor. Ends when the connection does.
    private func film(_ screen: Int) async {
        let query = [("screen", screen), ("fps", isNear ? 5 : 2), ("quality", 60), ("maxWidth", isNear ? 1280 : 960)]
        guard let request = connection.client.socket("/ws/screen", query.map { URLQueryItem(name: $0.0, value: String($0.1)) }) else { return }
        let socket = BridgeSocket(request, maximumMessageSize: 8 << 20)
        socket.connect()
        do {
            for try await message in socket.messages {
                if case .binary(let data) = message { await take(data, screen) }
            }
        } catch {
            if !Task.isCancelled { connection.report(BridgeError.offline) }
        }
        socket.close()
    }

    private func take(_ data: Data, _ screen: Int) async {
        guard let image = await Self.decode(data), !Task.isCancelled else { return }
        images[screen] = image
    }

    /// Away from the main thread: here the picture is really decoded, not at the first drawing.
    nonisolated static func decode(_ data: Data) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { UIImage(data: data)?.preparingForDisplay() }.value
    }
}
