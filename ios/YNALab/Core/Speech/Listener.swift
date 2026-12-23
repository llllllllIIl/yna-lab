@preconcurrency import AVFAudio
import Foundation

/// Turns the user's voice into Italian words while they are being said.
@MainActor
protocol Listener: AnyObject {
    /// All the words since the last `forget`, again at every change.
    var onText: (String) -> Void { get set }
    /// It cannot go on: start another one.
    var onFailure: (Error) -> Void { get set }
    func start() async throws
    /// Where the microphone's sound goes; from any thread, in order.
    var sink: @Sendable (AVAudioPCMBuffer) -> Void { get }
    /// The voice stopped: asks for the final words, often better than the live ones, and waits for them a moment at most.
    func settle(within limit: Duration) async -> String
    /// The sentence was taken: the next words begin a new one.
    func forget()
    func stop()
}

enum ListenerFailure: Error { case notAllowed, notInstalled, notAvailable }

/// Chooses who listens: the recognizer of iOS 26 first, which works on the phone and without limits of time, then the older one.
@MainActor
enum Listeners {
    static func start() async throws -> any Listener {
        #if targetEnvironment(simulator)
        let fake = FakeListener()
        try await fake.start()
        return fake
        #else
        var problem: Error = ListenerFailure.notAvailable
        let candidates: [any Listener] = [AnalyzerListener(.transcriber), AnalyzerListener(.dictation), SystemListener()]
        for listener in candidates {
            do {
                try await listener.start()
                PhoneLog.info(.call, "listening", ["with": "\(type(of: listener))"])
                return listener
            } catch {
                listener.stop()
                problem = error
                PhoneLog.warning(.call, "recognizer not available", ["which": "\(type(of: listener))", "error": String(describing: error).prefix(120).description])
            }
        }
        throw problem
        #endif
    }
}
