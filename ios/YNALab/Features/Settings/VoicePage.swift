import SwiftUI

/// The voice Claude speaks with in a call, and how fast.
struct VoicePage: View {
    @Environment(VoiceCatalog.self) private var voices
    @Environment(Connection.self) private var connection
    @Environment(\.dismiss) private var dismiss
    @State private var isAskingRemoval = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                section("Dal PC, le più naturali") { pack }
                section("Dall’iPhone") { phone }
                section("Velocità", detail: Self.speed(voices.speed)) { speed }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.top, 6)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .top) { PageHeader("Voce di Claude") { dismiss() } }
        .page()
        .onAppear { voices.refresh() }
        .onDisappear { voices.stop() }
        .alert("Tolgo le voci dal PC?", isPresented: $isAskingRemoval) {
            Button("Togli", role: .destructive) { voices.removePack() }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Claude parlerà con la voce dell’iPhone. Puoi scaricarle di nuovo quando vuoi.")
        }
    }

    private func section<Content: View>(_ title: String, detail: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title, detail: detail)
            content()
        }
    }

    // MARK: The PC's voices

    @ViewBuilder private var pack: some View {
        if let install = voices.install {
            switch install.state {
            case .installed:
                RowGroup(inset: 14) {
                    ForEach(voices.pcVoices, content: row)
                    Button { isAskingRemoval = true } label: {
                        Row("Togli le voci dal PC", detail: "Libera \(Self.megabytes(install.total))")
                    }
                    .buttonStyle(.plain)
                }
            case .downloading: downloading(install)
            case .missing:
                offer(title: "Una voce molto più naturale",
                      text: "La scarica e la usa il PC, non occupa spazio sull’iPhone. Sono \(Self.megabytes(install.total)), una volta sola.",
                      key: "Scarica sul PC")
            case .failed:
                offer(title: "Non sono riuscito a scaricarla", text: install.error ?? "Controlla che il PC sia su internet.", key: "Riprova", tone: .red)
            }
        } else if connection.isOnline {
            LoadingRows(rows: 2).panel()
        } else {
            Row("Il PC non risponde", glyph: .pc, detail: "Quando torna, qui trovi le sue voci.", tint: Theme.text2).panel()
        }
    }

    private func offer(title: String, text: String, key: String, tone: Tone = .blue) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).type(.strong).foregroundStyle(Theme.text)
                Text(text).type(.secondary).foregroundStyle(Theme.text2)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            Button { voices.downloadPack() } label: { KeyLabel(key, tone == .red ? .refresh : .download) }
                .buttonStyle(.key(.lit))
                .disabled(!connection.isOnline)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(live: tone == .red, tone: tone)
    }

    private func downloading(_ install: VoicePack.Install) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Il PC la sta scaricando").type(.strong).foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                Text("\(Int(install.progress * 100))%").type(.key).foregroundStyle(Theme.light).contentTransition(.numericText())
            }
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(hex: 0x1B3872))
                    Capsule().fill(Theme.neon).frame(width: space.size.width * install.progress)
                }
            }
            .frame(height: 4)
            Text("\(Self.megabytes(install.done)) di \(Self.megabytes(install.total)). Puoi chiudere questa pagina.")
                .type(.note).foregroundStyle(Theme.text2)
        }
        .padding(14)
        .animation(.linear(duration: 0.4), value: install.done)
        .panel(live: true)
        .accessibilityElement(children: .combine)
    }

    // MARK: The iPhone's voices

    @ViewBuilder private var phone: some View {
        if !voices.phoneVoices.isEmpty {
            RowGroup(inset: 14) { ForEach(voices.phoneVoices, content: row) }
        }
        if voices.hasOnlyBasicVoices {
            VStack(alignment: .leading, spacing: 3) {
                Text("L’iPhone ne ha di migliori, gratis").type(.key).foregroundStyle(Theme.text)
                Text("Si scaricano da \(VoiceCatalog.betterVoicesPath). Poi torna qui e la trovi nell’elenco.")
                    .type(.secondary).foregroundStyle(Theme.text2)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Pieces

    private func row(_ voice: VoiceCatalog.Voice) -> some View {
        let isChosen = voice.id == voices.chosen
        let isPlaying = voice.id == voices.playing
        return HStack(spacing: 0) {
            Button {
                guard !isChosen else { return }
                Haptics.selection()
                withAnimation(Theme.Motion.press) { voices.choose(voice) }
            } label: {
                Row(voice.name, detail: voice.detail) {
                    if isChosen { Text("In uso").type(.note).foregroundStyle(Theme.light) }
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isChosen ? .isSelected : [])
            Button { isPlaying ? voices.stop() : voices.play(voice) } label: {
                Icon(isPlaying ? .pause : .play, size: 21).frame(width: 44, height: 44)
            }
            .buttonStyle(KeyStyle(height: 44, ink: Theme.light, isBusy: isPlaying && voices.isLoadingSample))
            .fixedSize()
            .padding(.trailing, 10)
            .accessibilityLabel(isPlaying ? "Ferma" : "Ascolta \(voice.name)")
        }
        .overlay(alignment: .leading) {
            if isChosen { AttentionMark().padding(.vertical, 8).transition(.opacity) }
        }
    }

    private var speed: some View {
        let range = VoiceCatalog.speeds
        return VStack(spacing: 4) {
            NeonSlider(value: Binding(get: { (voices.speed - range.lowerBound) / (range.upperBound - range.lowerBound) },
                                      set: { voices.speed = Self.settled(range.lowerBound + $0 * (range.upperBound - range.lowerBound)) }),
                       name: "Velocità della voce",
                       words: { Self.speed(range.lowerBound + $0 * (range.upperBound - range.lowerBound)) })
            HStack {
                Text("Calma")
                Spacer()
                Text("Svelta")
            }
            .type(.note).foregroundStyle(Theme.text2)
            .accessibilityHidden(true)
        }
        .padding(14)
        .panel()
    }

    /// Steps of a twentieth: "normale" is easy to find again.
    static func settled(_ value: Double) -> Double { (value * 20).rounded() / 20 }

    static func speed(_ value: Double) -> String {
        let value = settled(value)
        return value == 1 ? "Normale" : "\(value.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "it_IT"))))×"
    }

    static func megabytes(_ bytes: Int) -> String { "\(Int((Double(bytes) / 1_000_000).rounded())) MB" }
}
