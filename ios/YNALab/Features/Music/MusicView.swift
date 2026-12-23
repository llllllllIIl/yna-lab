import SwiftUI

/// What plays on the PC and its keys; the switch that brings the sound to the phone.
struct MusicView: View {
    @Environment(Router.self) private var router
    @Environment(\.isInFront) private var isInFront

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.music) {
            MusicHome()
                .environment(\.isInFront, isInFront && router.music.isEmpty)
                .navigationDestination(for: Router.MusicPage.self) { page in
                    switch page {
                    case .equalizer: EqualizerView()
                    }
                }
        }
    }
}

private struct MusicHome: View {
    @Environment(MusicModel.self) private var music
    @Environment(Connection.self) private var connection
    @Environment(Router.self) private var router
    @Environment(\.isInFront) private var isInFront
    @State private var showsOptions = false

    var body: some View {
        GeometryReader { space in
            let height = space.size.height + space.safeAreaInsets.top + space.safeAreaInsets.bottom
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        SectionHeader("Musica", status: status) {
                            if isThere { IconKey(.sliders, "Opzioni di Spotify") { showsOptions = true } }
                        }
                        .id("top")
                        content(cover: Self.coverSide(height: height, width: space.size.width))
                            .padding(.horizontal, Theme.margin)
                            .padding(.bottom, 12)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: router.topRequests) {
                    if router.tab == .music { withAnimation(Theme.Motion.panel) { scroller.scrollTo("top", anchor: .top) } }
                }
            }
        }
        .page()
        .task(id: isInFront) { if isInFront { await music.follow() } }
        .sheet(isPresented: $showsOptions) { SpotifySheet() }
        .onAppear(perform: showStep)
    }

    @ViewBuilder
    private func content(cover: CGFloat) -> some View {
        if isThere {
            VStack(spacing: 0) {
                if let song = music.song {
                    Cover(side: cover)
                    SongTitle(song: song).padding(.top, 16)
                    SeekRuler(song: song)
                    Transport(song: song).padding(.top, 2)
                } else {
                    EmptyNote(glyph: .music, title: "Niente in riproduzione", text: "Avvia Spotify sul PC e da qui lo comandi.",
                              key: "Avvia Spotify sul PC") { music.openSpotify() }
                        .frame(minHeight: cover + 120)
                }
                PCVolume()
                ListeningPanel().padding(.top, 2)
            }
            .animation(Theme.Motion.panel, value: music.song == nil)
            .disabled(!connection.isOnline)
        } else {
            PCStateCard()
        }
    }

    private var isThere: Bool { connection.isOnline || connection.state == .reconnecting }

    private var status: String {
        guard isThere else { return connection.state == .searching ? "Cerco il PC…" : "Il PC non risponde" }
        return MusicWords.status(music.song, mutesAds: music.mutesAds == true, sound: music.sound.state)
    }

    /// Large on large phones; on small ones it gives its room to the keys.
    static func coverSide(height: CGFloat, width: CGFloat) -> CGFloat {
        let side = height > 852 ? 260 + 0.72 * (height - 852) : max(200, 260 + (height - 852))
        return min(side, width - 80).rounded()
    }

    /// The states that need a finger, for the automatic pictures.
    private func showStep() {
        switch LaunchOptions.step {
        case "options": showsOptions = true
        case "listening": music.listen(true)
        default: break
        }
    }
}

// MARK: - The song

private struct Cover: View {
    let side: CGFloat
    @Environment(MusicModel.self) private var music

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        ZStack {
            shape.fill(LinearGradient(colors: [Theme.keyTop, Theme.keyBottom], startPoint: .top, endPoint: .bottom))
            if let cover = music.cover {
                Image(uiImage: cover).resizable().scaledToFill()
                    .frame(width: side, height: side)
                    .clipShape(shape)
                    .id(cover)
                    .transition(.opacity)
            } else {
                Icon(.music, size: 72).foregroundStyle(Theme.text3)
            }
        }
        .frame(width: side, height: side)
        .overlay { shape.strokeBorder(Color(hex: 0xC8E6FF, opacity: 0.28), lineWidth: 1) }
        .background { PictureLightView(music.light).id(music.light?.copy) }
        .frame(maxWidth: .infinity)
        .animation(.easeInOut(duration: 0.35), value: music.cover)
        .accessibilityElement()
        .accessibilityLabel("Copertina")
        .accessibilityHidden(music.cover == nil)
    }
}

private struct SongTitle: View {
    let song: MediaState

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            SlidingText(text: song.isAd ? "Pubblicità" : song.name, role: .heading, color: Theme.text)
            SlidingText(text: song.isAd ? "La musica riprende tra poco" : song.byline.isEmpty ? " " : song.byline, role: .body, color: Theme.text2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(song.isAd ? "Pubblicità" : [song.name, song.byline].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityIdentifier("song")
    }
}

/// One line; when it is too long it slides slowly to its end and back.
struct SlidingText: View {
    let text: String
    let role: TextRole
    let color: Color
    @State private var width: CGFloat = 0
    @State private var room: CGFloat = 0
    @State private var start = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isInFront) private var isInFront

    private static let rest = 2.6
    /// Points per second.
    private static let speed = 28.0

    var body: some View {
        let excess = max(0, width - room)
        let slides = excess > 1 && !reduceMotion
        Text(text).type(role).lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hidden()
            .overlay(alignment: .leading) {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: !slides || !isInFront)) { time in
                    let shift = slides ? Self.shift(at: time.date.timeIntervalSince(start), excess: Double(excess)) : 0
                    Text(text).type(role).foregroundStyle(color).lineLimit(1)
                        .fixedSize(horizontal: slides || width == 0, vertical: false)
                        .offset(x: -shift)
                }
            }
            .background {
                Text(text).type(role).lineLimit(1).fixedSize().hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
            .mask {
                // The end fades instead of being cut.
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: slides ? 0.94 : 1), .init(color: slides ? .clear : .black, location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            }
            .onChange(of: text) { start = Date() }
    }

    /// Rests at both ends.
    static func shift(at time: TimeInterval, excess: Double) -> Double {
        // Past the end of the fade.
        let way = excess + 24, travel = way / speed, t = time.truncatingRemainder(dividingBy: 2 * (rest + travel))
        return switch t {
        case ..<rest: 0
        case ..<(rest + travel): (t - rest) * speed
        case ..<(2 * rest + travel): way
        default: way - (t - 2 * rest - travel) * speed
        }
    }
}

// MARK: - The position

private struct SeekRuler: View {
    let song: MediaState
    @Environment(MusicModel.self) private var music
    @Environment(\.isInFront) private var isInFront
    @State private var width: CGFloat = 1
    /// 0…1 while the finger drags.
    @State private var dragged: Double?
    @State private var start = 0.0

    var body: some View {
        let length = Double(song.durationMs) / 1000
        TimelineView(.periodic(from: .now, by: song.isPlaying && isInFront && dragged == nil ? 0.5 : 3600)) { time in
            let now = dragged.map { $0 * length } ?? music.position(at: time.date)
            let value = length > 0 ? now / length : 0
            VStack(spacing: 3) {
                Ruler(value: value, growth: dragged == nil ? 8 : 12, spread: dragged == nil ? 13 : 20,
                      indexLength: length > 0 ? (dragged == nil ? 26 : 30) : nil)
                    .frame(height: 24)
                    .frame(height: 34, alignment: .bottom)
                HStack {
                    Text(MusicWords.time(now)).foregroundStyle(Theme.text).opacity(dragged == nil ? 1 : 0)
                    Spacer()
                    Text(length > 0 ? MusicWords.time(length) : "").foregroundStyle(Theme.text2)
                }
                .type(.key).monospacedDigit()
            }
            .overlay(alignment: .topLeading) {
                if dragged != nil {
                    Text(MusicWords.time(now)).type(.numeral(24)).monospacedDigit().foregroundStyle(Theme.text)
                        .shadow(color: Theme.night, radius: 6)
                        .fixedSize()
                        .position(x: min(max(width * CGFloat(value), 28), width - 28), y: -8)
                }
            }
            .contentShape(Rectangle())
            .gesture(AxisPan(.horizontal, onPhase: drag))
            .accessibilityElement()
            .accessibilityLabel("Posizione nel brano")
            .accessibilityValue("\(MusicWords.spoken(now)) di \(MusicWords.spoken(length))")
            .accessibilityAdjustableAction { direction in
                if canSeek { music.seek(to: now + (direction == .increment ? 10 : -10)) }
            }
            .accessibilityIdentifier("position")
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max(1, $0) }
        .animation(Theme.Motion.needle, value: dragged == nil)
        .onChange(of: song.name) { dragged = nil }
    }

    private var canSeek: Bool { song.canSeek != false && song.durationMs > 0 }

    private func drag(_ phase: AxisPan.Phase) {
        switch phase {
        case .began:
            guard canSeek else { return }
            start = music.position(at: Date()) / (Double(song.durationMs) / 1000)
            dragged = start
            Haptics.soft()
        case .moved(let way, _):
            guard let old = dragged else { return }
            let new = min(1, max(0, start + Double(way.x / width)))
            // One touch for every long tick.
            if Int(new * 6) != Int(old * 6) { Haptics.selection() }
            dragged = new
        case .ended:
            guard let end = dragged else { return }
            music.seek(to: end * Double(song.durationMs) / 1000)
            dragged = nil
        }
    }
}

// MARK: - The keys

private struct Transport: View {
    let song: MediaState
    @Environment(MusicModel.self) private var music

    var body: some View {
        HStack(spacing: 0) {
            side(.shuffle, "Casuale", isOn: song.shuffle, can: song.canShuffle) { music.send(.shuffle) }
            Spacer(minLength: 0)
            side(.previousTrack, "Brano precedente", can: song.canPrevious, size: 32) { music.send(.previous) }
            Spacer(minLength: 0)
            Button {
                Haptics.soft()
                music.send(song.isPlaying ? .pause : .play)
            } label: {
                Icon(song.isPlaying ? .pause : .play, size: 34)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 76, height: 60)
            }
            .buttonStyle(KeyStyle(kind: .lit, height: 60, radius: 16))
            .accessibilityLabel(song.isPlaying ? "Pausa" : "Riproduci")
            Spacer(minLength: 0)
            side(.nextTrack, "Brano successivo", can: song.canNext, size: 32) { music.send(.next) }
            Spacer(minLength: 0)
            side(.repeat, "Ripeti", isOn: song.repeat != "off", can: song.canRepeat, badge: song.repeat == "track" ? "1" : nil) { music.send(.repeat) }
        }
    }

    /// `isOn` nil: a key that acts, not a switch.
    private func side(_ glyph: Glyph, _ name: String, isOn: Bool? = nil, can: Bool?, size: CGFloat = 26, badge: String? = nil, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            Icon(glyph, size: size)
                .overlay(alignment: .topTrailing) {
                    if let badge { Text(badge).type(.label).offset(x: 7, y: -3) }
                }
                .frame(width: 52, height: 52)
                .overlay(alignment: .bottom) {
                    if isOn == true {
                        Capsule().fill(Theme.light).frame(width: 12, height: 2.4).glow(radius: 4, opacity: 0.9).padding(.bottom, 5)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
        }
        .buttonStyle(BareKeyStyle(ink: isOn == nil ? Theme.text : isOn == true ? Theme.light : Theme.text2))
        .disabled(can == false)
        .animation(Theme.Motion.segment, value: isOn)
        .accessibilityLabel(name)
        .accessibilityValue(isOn.map { $0 ? (badge == nil ? "attivo" : "solo questo brano") : "non attivo" } ?? "")
    }
}

/// A key without its plate.
private struct BareKeyStyle: ButtonStyle {
    let ink: Color
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? ink : Theme.text3.opacity(0.6))
            .contentShape(Rectangle())
            .glow(radius: 8, opacity: configuration.isPressed ? 0.8 : 0)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.9 : 1)
            .animation(Theme.Motion.press, value: configuration.isPressed)
    }
}

private struct PCVolume: View {
    @Environment(MusicModel.self) private var music

    var body: some View {
        HStack(spacing: 16) {
            Icon(.volumeLow, size: 22)
            NeonSlider(value: Binding(get: { music.volume }, set: { music.setVolume($0) }), name: "Volume del PC", onEditing: { isEditing in
                if !isEditing { music.setVolume(music.volume, isLast: true) }
            })
            Icon(.volumeHigh, size: 22)
        }
        .foregroundStyle(Theme.text2)
    }
}

// MARK: - The phone

private struct ListeningPanel: View {
    @Environment(MusicModel.self) private var music
    @Environment(Router.self) private var router

    var body: some View {
        let state = music.sound.state
        let isOn = music.isListening
        RowGroup {
            Toggle(isOn: Binding(get: { isOn }, set: { music.listen($0) })) {
                Row("Ascolta sul telefono", glyph: .phoneSound, detail: MusicWords.detail(state, delay: music.sound.delay))
                    .frame(minHeight: 61)
            }
            .toggleStyle(.neon)
            .padding(.trailing, 14)
            if state == .paused(.headphones) || state == .paused(.phone) {
                Button { music.sound.resume() } label: { KeyLabel("Riprendi ad ascoltare", .play) }
                    .buttonStyle(.key(.lit, height: 46))
                    .padding(12)
            }
            Button { router.music = [.equalizer] } label: {
                Row("Equalizzatore", glyph: .equalizer, detail: isOn ? nil : "Accendi l'ascolto sul telefono", tint: isOn ? Theme.light : Theme.text3) {
                    HStack(spacing: 14) {
                        CurveIcon(gains: music.equalizer.gains, isLit: isOn && music.equalizer.isOn).frame(width: 58, height: 20)
                        RowArrow(value: music.equalizer.isOn ? music.equalizer.preset.name : "Spento")
                    }
                }
                .frame(minHeight: 61)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Equalizzatore")
            .accessibilityValue(music.equalizer.isOn ? music.equalizer.preset.name : "spento")
            .accessibilityAddTraits(.isButton)
        }
        .animation(Theme.Motion.panel, value: state)
    }
}

/// Ads, and what to open on the PC.
private struct SpotifySheet: View {
    @Environment(MusicModel.self) private var music
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var isWriting: Bool

    var body: some View {
        SheetPage("Opzioni di Spotify") {
            RowGroup {
                Toggle(isOn: Binding(get: { music.mutesAds ?? true }, set: { music.setAdMute($0) })) {
                    Row("Silenzia la pubblicità", glyph: .mute, detail: music.song?.isAd == true && music.mutesAds == true
                        ? "Pubblicità in corso: volume di Spotify a zero" : "Il PC toglie il volume finché dura")
                }
                .toggleStyle(.neon)
                .padding(.trailing, 14)
                .disabled(music.mutesAds == nil)
            }
            TextField(text: $query, prompt: .prompt("Cerca su Spotify")) { Text("Cerca su Spotify") }
                .focused($isWriting)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit(open)
                .fieldFrame(focused: isWriting)
                .accessibilityIdentifier("spotify-search")
            Button(action: open) {
                KeyLabel(query.trimmingCharacters(in: .whitespaces).isEmpty ? "Avvia Spotify sul PC" : "Cerca sul PC", query.isEmpty ? .music : .search)
            }
            .buttonStyle(.key(.lit))
        }
    }

    private func open() {
        music.openSpotify(query)
        dismiss()
    }
}
