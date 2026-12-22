import SwiftUI

/// The app's own icons: one line, 24 × 24, drawn in Assets.xcassets/Icons.
enum Glyph: String, CaseIterable {
    case claude, pc, agenda, alarms, music, photos, image, phone, hangup, mic, micOff, keyboard, lock
    case moon, power, plus, next, back, down, up, check, close, trash, undo, send, shuffle, `repeat`
    case volumeLow, volumeHigh, voice, face, expand, video, iphone, phoneSound, flag, bell, sunrise, tap
    case trackpad, drag, rightClick, equalizer, link, arrowUp, arrowDown, arrowLeft, arrowRight
    case backspace, mute, play, sliders, question, pause, rotate, hideKeyboard, refresh, record
    case returnKey, heart, warning, scroll, download, chats, settings, search, copy, share, camera, qr
    case pencil, info, clock, nextTrack, previousTrack, more, wifi, minimize, pin, spark, menu
}

struct Icon: View {
    let glyph: Glyph
    @ScaledMetric private var size: CGFloat

    init(_ glyph: Glyph, size: CGFloat = 24) {
        self.glyph = glyph
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    var body: some View {
        Image("Icons/\(glyph.rawValue)")
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
