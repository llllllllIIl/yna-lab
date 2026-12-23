import XCTest
@testable import YNALab

final class MusicTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 1000)

    private func song(isPlaying: Bool = true, position: Int64 = 84_000, duration: Int64 = 205_000) -> MediaState {
        MediaState(title: "Strade di mezzanotte", artist: "Costa Nord", album: "Luci basse", durationMs: duration, positionMs: position,
                   isPlaying: isPlaying, shuffle: false, repeat: "off", sourceApp: "Spotify.exe", hasArtwork: false, isAd: false)
    }

    // MARK: Words

    func testTimes() {
        XCTAssertEqual([0, 84.9, 205, 3727, -3, .nan].map(MusicWords.time), ["0:00", "1:24", "3:25", "1:02:07", "0:00", "0:00"])
        XCTAssertEqual([1, 60, 205].map(MusicWords.spoken), ["1 secondo", "1 minuto", "3 minuti e 25 secondi"])
    }

    func testStatusSaysWhereTheSoundIs() {
        XCTAssertEqual(MusicWords.status(song(), mutesAds: true, sound: .off), "Spotify sul PC, si sente sul PC")
        XCTAssertEqual(MusicWords.status(song(), mutesAds: true, sound: .playing), "Spotify sul PC, si sente sul telefono")
        XCTAssertEqual(MusicWords.status(nil, mutesAds: true, sound: .off), "Niente in riproduzione")
        var ad = song()
        ad.isAd = true
        XCTAssertEqual(MusicWords.status(ad, mutesAds: true, sound: .playing), "Pubblicità, volume di Spotify a zero")
        XCTAssertEqual(MusicWords.status(ad, mutesAds: false, sound: .off), "Pubblicità")
        XCTAssertEqual(MusicWords.detail(.playing, delay: 0.3), "In ascolto, ritardo 0,3 s")
        XCTAssertNil(MusicWords.detail(.off, delay: nil))
    }

    func testSongWithoutATitle() {
        var strange = song()
        (strange.title, strange.artist, strange.album) = ("", "Costa Nord", "Costa Nord")
        XCTAssertEqual(strange.name, "Costa Nord")
        XCTAssertEqual(strange.byline, "")
        (strange.artist, strange.album) = (nil, nil)
        XCTAssertEqual(strange.name, "Audio del PC")
    }

    // MARK: Position and commands

    func testPositionGoesOnByItselfAndStopsAtTheEnd() {
        XCTAssertEqual(song().position(at: start.addingTimeInterval(10), since: start), 94, accuracy: 0.01)
        XCTAssertEqual(song(isPlaying: false).position(at: start.addingTimeInterval(10), since: start), 84, accuracy: 0.01)
        XCTAssertEqual(song().position(at: start.addingTimeInterval(900), since: start), 205, accuracy: 0.01)
        XCTAssertEqual(song(duration: 0).position(at: start.addingTimeInterval(900), since: start), 984, accuracy: 0.01)
    }

    func testAPauseIsShownBeforeThePCConfirmsIt() throws {
        let now = start.addingTimeInterval(6)
        let pause = try XCTUnwrap(Foresight.of(.toggle, on: song(), since: start, now: now))
        let (shown, since) = pause.apply(to: song(), since: start)
        XCTAssertFalse(shown.isPlaying)
        XCTAssertEqual(shown.position(at: now.addingTimeInterval(5), since: since), 90, accuracy: 0.01)
        // The old news does not count, the new one does.
        XCTAssertFalse(pause.isTrue(of: song(), since: start))
        XCTAssertTrue(pause.isTrue(of: song(isPlaying: false, position: 90_300), since: now.addingTimeInterval(0.4)))
    }

    func testSeekWaitsForTheRightPosition() {
        var seek = Foresight(at: start)
        seek.position = 150_000
        XCTAssertFalse(seek.isTrue(of: song(), since: start))
        XCTAssertTrue(seek.isTrue(of: song(position: 150_200), since: start.addingTimeInterval(0.3)))
    }

    func testRepeatGoesAround() {
        var state = song(), seen: [String] = []
        for _ in 0..<3 {
            state = Foresight.of(.repeat, on: state, since: start, now: start)!.apply(to: state, since: start).0
            seen.append(state.repeat)
        }
        XCTAssertEqual(seen, ["list", "track", "off"])
        XCTAssertNil(Foresight.of(.next, on: song(), since: start, now: start))
    }

    // MARK: Equalizer

    func testEqualizerNames() {
        XCTAssertEqual(EqMath.bands.indices.map(EqMath.name), ["32", "64", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"])
        XCTAssertEqual([5, 0, -3].map(EqMath.text), ["+5", "0", "−3"])
        XCTAssertEqual([5, 0, -1].map(EqMath.spoken), ["più 5 decibel", "0 decibel", "meno 1 decibel"])
    }

    func testBandsAddUp() {
        var one = Array(repeating: 0.0, count: 10)
        one[5] = 6
        XCTAssertEqual(EqMath.response(one, at: 1000), 6, accuracy: 0.05)
        XCTAssertEqual(EqMath.response(one, at: 60), 0, accuracy: 0.1)
        XCTAssertEqual(EqMath.peak(EqChoice().gains(of: .bass)), 8.4, accuracy: 0.3)
        XCTAssertEqual(EqMath.peak(Array(repeating: -4, count: 10)), 0)
        XCTAssertLessThan(EqMath.preamp(EqChoice().gains(of: .treble)), -4)
    }

    func testMovingABandMakesItMine() {
        var choice = EqChoice()
        choice.preset = .bass
        choice.set(1, to: 40)
        XCTAssertEqual(choice.preset, .mine)
        XCTAssertEqual(choice.gains, [6, 12, 4, 2, 0, 0, 0, 0, 0, 0])
        // The own curve waits while another preset is on.
        choice.preset = .flat
        XCTAssertEqual(choice.gains, Array(repeating: 0, count: 10))
        XCTAssertEqual(choice.gains(of: .mine)[1], 12)
    }

    func testEqualizerIsKeptAndTheOldOneArrives() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "music-tests"))
        defaults.removePersistentDomain(forName: "music-tests")
        XCTAssertNil(EqChoice.read(defaults))
        let old = EqChoice(EqInfo(gainsDb: [3.4, 5, 4, 1, -2, -3, -1, 2, 14, 3], preset: "custom"))
        XCTAssertEqual(old.preset, .mine)
        XCTAssertEqual(old.gains, [3, 5, 4, 1, -2, -3, -1, 2, 12, 3])
        old.save(defaults)
        XCTAssertEqual(EqChoice.read(defaults), old)
    }

    func testTheFingerFindsItsColumn() {
        let grid = EqGrid(size: CGSize(width: 393, height: 352))
        XCTAssertEqual(grid.band(at: 0), 0)
        XCTAssertEqual(grid.band(at: grid.x(4) + grid.step * 0.4), 4)
        XCTAssertEqual(grid.band(at: 393), 9)
        XCTAssertEqual(grid.y(12), grid.top)
        XCTAssertEqual(grid.y(-12), grid.bottom, accuracy: 0.01)
        XCTAssertEqual(grid.points(Array(repeating: 0, count: 10)).count, 12)
    }

    func testAPresetArrivesAsAWave() {
        let motion = CurveMotion(from: Array(repeating: 0, count: 10), to: Array(repeating: 6, count: 10), start: start)
        let early = motion.gains(at: start.addingTimeInterval(0.1))
        XCTAssertGreaterThan(early[0], early[2])
        XCTAssertEqual(early[9], 0)
        XCTAssertEqual(motion.gains(at: start.addingTimeInterval(2)), Array(repeating: 6, count: 10))
    }

    func testLongTitleRestsAtBothEnds() {
        XCTAssertEqual(SlidingText.shift(at: 1, excess: 60), 0)
        XCTAssertEqual(SlidingText.shift(at: 2.6 + 84 / 28 + 1, excess: 60), 84, accuracy: 0.01)
        XCTAssertGreaterThan(SlidingText.shift(at: 3.6, excess: 60), 20)
    }

    // MARK: The page

    @MainActor
    func testVolumeFollowsTheFinger() async {
        let connection = Connection(defaults: UserDefaults(suiteName: "music-tests")!, probe: { _ in nil })
        let music = MusicModel(connection: connection, events: EventStream(connection: connection), sound: AudioSessionOwner(), banners: Banners(),
                               defaults: UserDefaults(suiteName: "music-tests")!)
        music.setVolume(1.4)
        XCTAssertEqual(music.volume, 1)
        music.setVolume(0.3, isLast: true)
        XCTAssertEqual(music.volume, 0.3)
    }
}
