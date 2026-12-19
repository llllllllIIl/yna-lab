import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class MusicViewModel {
    private(set) var media: MediaState?
    private(set) var artwork: UIImage?
    private(set) var volume = 50
    var adMute = true
    var eq = EqInfo(gainsDb: Array(repeating: 0, count: 10), preset: "flat",
                    bands: [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000], presets: ["flat", "bass", "vocal", "treble"])
    /// Position shown on screen, advanced locally between polls.
    private(set) var displayedPositionMs: Int64 = 0

    @ObservationIgnored private var lastTitle: String?
    @ObservationIgnored private var lastPoll = Date()

    static let presetGains: [String: [Float]] = [
        "flat": Array(repeating: 0, count: 10),
        "bass": [6, 5, 4, 2, 0, 0, 0, 0, 0, 0],
        "vocal": [-2, -2, -1, 0, 2, 4, 4, 2, 0, -1],
        "treble": [0, 0, 0, 0, 0, 1, 3, 5, 6, 6],
    ]
    static let presetNames = ["flat": "Flat", "bass": "Bassi", "vocal": "Voce", "treble": "Alti", "custom": "Personale"]

    func load(_ client: BridgeClient) async {
        if let v = try? await client.volume() { volume = v }
        if let s = try? await client.settings() { adMute = s.adMute }
        if let e = try? await client.eq() { eq = e }
    }

    func poll(_ client: BridgeClient) async throws {
        let state = try await client.media()
        media = state
        lastPoll = Date()
        displayedPositionMs = state?.positionMs ?? 0
        if state?.title != lastTitle {
            lastTitle = state?.title
            artwork = nil
            if state?.hasArtwork == true, let (data, _) = try? await URLSession.shared.data(from: client.artworkURL) {
                artwork = UIImage(data: data)
            }
        }
        NowPlaying.update(state, artwork: artwork)
    }

    func tick() {
        guard let media, media.isPlaying else { return }
        let elapsed = Int64(Date().timeIntervalSince(lastPoll) * 1000)
        displayedPositionMs = min(media.durationMs, media.positionMs + elapsed)
    }

    func command(_ c: MediaCommand, _ client: BridgeClient) async {
        if c == .toggle { media?.isPlaying.toggle() }
        try? await client.mediaCommand(c)
        try? await poll(client)
    }

    func setVolume(_ v: Int, _ client: BridgeClient) async {
        volume = v
        try? await client.setVolume(v)
    }

    func setAdMute(_ on: Bool, _ client: BridgeClient) async {
        adMute = on
        try? await client.setAdMute(on)
    }

    func applyPreset(_ name: String, _ client: BridgeClient) async {
        guard let gains = Self.presetGains[name] else { return }
        eq.gainsDb = gains
        eq.preset = name
        try? await client.setEq(gains: gains, preset: name)
    }

    func setBand(_ index: Int, _ gain: Float, _ client: BridgeClient) async {
        eq.gainsDb[index] = gain
        eq.preset = "custom"
        try? await client.setEq(gains: eq.gainsDb, preset: "custom")
    }
}
