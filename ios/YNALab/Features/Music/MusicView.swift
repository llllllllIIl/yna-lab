import SwiftUI

struct MusicView: View {
    @Environment(AppModel.self) private var model
    @Environment(StreamPlayer.self) private var player
    @State private var vm = MusicViewModel()
    @State private var showEq = false
    @State private var glow = false

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                ScreenHeader(title: "Spotify PC", subtitle: "Streaming dal tuo computer")
                artwork
                titleRow
                if player.isPlaying {
                    StatusPill(text: "Audio in background: attivo", color: Theme.primary)
                }
                if vm.media?.isAd == true && vm.adMute {
                    StatusPill(text: "Pubblicità: volume a zero", color: Theme.accent, pulsing: false)
                }
                Waveform(active: vm.media?.isPlaying == true, bars: 30, height: 34)
                progress
                controls
                streamRow
                volumeRow
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .task { await vm.load(model.client) }
        .task { await pollLoop() }
        .task {
            NowPlaying.connect { c in Task { await vm.command(c, model.client) } }
        }
        .sheet(isPresented: $showEq) { EqualizerView(vm: vm).presentationDetents([.medium]) }
    }

    private var artwork: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Theme.gradient).blur(radius: glow ? 40 : 24).opacity(0.6)
                .frame(width: 250, height: 250)
            Group {
                if let art = vm.artwork {
                    Image(uiImage: art).resizable().aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        Rectangle().fill(.white.opacity(0.05))
                        Image(systemName: "music.note").font(.system(size: 60)).foregroundStyle(Theme.gradient)
                    }
                }
            }
            .frame(width: 260, height: 260)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(.white.opacity(0.15), lineWidth: 1))
            .scaleEffect(vm.media?.isPlaying == true ? 1 : 0.94)
            .animation(Theme.spring, value: vm.media?.isPlaying)
        }
        .padding(.top, 6)
        .onAppear { withAnimation(.easeInOut(duration: 2).repeatForever(autoreverses: true)) { glow = true } }
    }

    private var titleRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(vm.media?.title ?? "Niente in riproduzione").font(.title2.weight(.bold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(vm.media?.artist ?? (model.online ? "Avvia Spotify sul PC" : "PC offline"))
                    .font(.subheadline).foregroundStyle(Theme.secondaryText).lineLimit(1)
            }
            Spacer()
            Button { showEq = true } label: {
                Image(systemName: "slider.vertical.3").font(.title3).foregroundStyle(Theme.primary)
                    .frame(width: 44, height: 44).background(Circle().fill(.white.opacity(0.08)))
            }
            .buttonStyle(.pressable)
        }
    }

    private var progress: some View {
        let total = max(1, vm.media?.durationMs ?? 1)
        let fraction = Double(vm.displayedPositionMs) / Double(total)
        return VStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.1))
                    Capsule().fill(Theme.gradient).frame(width: geo.size.width * fraction)
                    Circle().fill(Theme.primary).frame(width: 14, height: 14).shadow(color: Theme.primary, radius: 6)
                        .offset(x: max(0, geo.size.width * fraction - 7))
                }
            }
            .frame(height: 14)
            HStack {
                Text(time(vm.displayedPositionMs))
                Spacer()
                Text(time(vm.media?.durationMs ?? 0))
            }
            .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
        }
    }

    private var controls: some View {
        HStack(spacing: 22) {
            round("repeat", small: true, on: vm.media?.repeat != "off") { await vm.command(.repeat, model.client) }
            round("backward.end.fill") { await vm.command(.previous, model.client) }
            Button { Task { await vm.command(.toggle, model.client) } } label: {
                Image(systemName: vm.media?.isPlaying == true ? "pause.fill" : "play.fill")
                    .font(.system(size: 30, weight: .bold)).foregroundStyle(.black)
                    .frame(width: 84, height: 84)
                    .background(Circle().fill(Theme.gradient))
                    .shadow(color: Theme.primary.opacity(0.8), radius: 20)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.pressable)
            round("forward.end.fill") { await vm.command(.next, model.client) }
            round("shuffle", small: true, on: vm.media?.shuffle == true) { await vm.command(.shuffle, model.client) }
        }
    }

    private func round(_ icon: String, small: Bool = false, on: Bool = false, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Image(systemName: icon).font(small ? .body : .title2).foregroundStyle(on ? Theme.primary : Theme.text)
                .frame(width: small ? 44 : 58, height: small ? 44 : 58)
                .background(Circle().fill(.white.opacity(0.08)))
        }
        .buttonStyle(.pressable)
    }

    private var streamRow: some View {
        HStack {
            Image(systemName: "headphones").foregroundStyle(Theme.primary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Ascolta sul telefono").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                Text("Continua anche a schermo bloccato").font(.caption).foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            Toggle("", isOn: Binding(get: { player.isPlaying }, set: { on in
                on ? player.play(url: model.client.streamURL) : player.stop()
            }))
            .labelsHidden().tint(Theme.primary)
        }
        .glassCard(padding: 14, tint: player.isPlaying ? Theme.primary : nil)
    }

    private var volumeRow: some View {
        VStack(spacing: 10) {
            HStack {
                Image(systemName: "speaker.wave.2.fill").foregroundStyle(Theme.secondaryText)
                Slider(value: Binding(get: { Double(vm.volume) }, set: { v in Task { await vm.setVolume(Int(v), model.client) } }), in: 0...100)
                Text("PC \(vm.volume)%").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
            }
            Toggle(isOn: Binding(get: { vm.adMute }, set: { on in Task { await vm.setAdMute(on, model.client) } })) {
                Text("Silenzia le pubblicità di Spotify").font(.footnote).foregroundStyle(Theme.text)
            }
            .tint(Theme.accent)
        }
        .glassCard(padding: 14)
    }

    private func pollLoop() async {
        var counter = 0
        while !Task.isCancelled {
            if counter % 4 == 0 {
                do { try await vm.poll(model.client) } catch { model.report(error) }
            }
            vm.tick()
            counter += 1
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    private func time(_ ms: Int64) -> String {
        let s = Int(ms / 1000)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}
