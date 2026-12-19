import SwiftUI

/// "Musica": the PC's Spotify (app or browser), streamed to the phone.
struct MusicView: View {
    @Environment(AppModel.self) private var model
    @Environment(StreamPlayer.self) private var player
    @State private var vm = MusicViewModel()
    @State private var showEq = false

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button("EQ") { showEq = true }.font(.body.weight(.semibold)).foregroundStyle(Theme.neon)
                }
                .padding(.horizontal, 20)
                .frame(height: 34)
                artwork.padding(.top, 8)
                titleRow.padding(.top, 22)
                progress.padding(.top, 16)
                controls.padding(.top, 14)
                volume.padding(.top, 10)
                NeonGroup {
                    NeonRow(title: "Ascolta sul telefono", first: true) {
                        Toggle("", isOn: Binding(get: { player.isPlaying }, set: { on in
                            on ? player.play(url: model.client.streamURL) : player.stop()
                        })).labelsHidden().tint(Theme.neon)
                    }
                    NeonRow(title: "Silenzia pubblicità") {
                        Toggle("", isOn: Binding(get: { vm.adMute }, set: { on in Task { await vm.setAdMute(on, model.client) } }))
                            .labelsHidden().tint(Theme.neon)
                    }
                }
                .padding(.top, 18)
                if vm.media?.isAd == true && vm.adMute {
                    Text("Pubblicità in corso: volume di Spotify a zero").font(.footnote).foregroundStyle(Theme.neon).padding(.top, 8)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .task { await vm.load(model.client) }
        .task { await pollLoop() }
        .task { NowPlaying.connect { c in Task { await vm.command(c, model.client) } } }
        .sheet(isPresented: $showEq) { EqualizerView(vm: vm).presentationDetents([.medium]) }
    }

    private var artwork: some View {
        Group {
            if let art = vm.artwork {
                Image(uiImage: art).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(colors: [Color(hex: 0x0B3A52), Color(hex: 0x16204A), Theme.background], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").font(.system(size: 64, weight: .light)).foregroundStyle(Theme.neon).neonGlow()
                }
            }
        }
        .frame(width: 300, height: 300)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.neon.opacity(0.5), lineWidth: 1))
        .shadow(color: Theme.primary.opacity(0.35), radius: 30)
        .scaleEffect(vm.media?.isPlaying == true ? 1 : 0.93)
        .animation(Theme.spring, value: vm.media?.isPlaying)
    }

    private var titleRow: some View {
        HStack(alignment: .lastTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(vm.media?.title ?? "Niente in riproduzione").font(.title2.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(vm.media?.artist ?? (model.online ? "Avvia Spotify sul PC" : "PC offline"))
                    .font(.body).foregroundStyle(Theme.secondaryText).lineLimit(1)
            }
            Spacer()
            Text("Spotify · PC").font(.footnote).foregroundStyle(Theme.neon)
        }
    }

    private var progress: some View {
        let total = max(1, vm.media?.durationMs ?? 1)
        let fraction = min(1, Double(vm.displayedPositionMs) / Double(total))
        return VStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.separator)
                    Capsule().fill(Theme.neon).frame(width: geo.size.width * fraction).shadow(color: Theme.neon, radius: 6)
                }
            }
            .frame(height: 4)
            HStack {
                Text(time(vm.displayedPositionMs))
                Spacer()
                Text("−" + time(max(0, (vm.media?.durationMs ?? 0) - vm.displayedPositionMs)))
            }
            .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
        }
    }

    private var controls: some View {
        HStack {
            small("shuffle", on: vm.media?.shuffle == true) { await vm.command(.shuffle, model.client) }
            Spacer()
            big("backward.fill") { await vm.command(.previous, model.client) }
            Spacer()
            Button { Task { await vm.command(.toggle, model.client) } } label: {
                Image(systemName: vm.media?.isPlaying == true ? "pause.fill" : "play.fill")
                    .font(.system(size: 44)).foregroundStyle(Theme.neon).neonGlow(radius: 12)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 70, height: 70)
            }
            .buttonStyle(.pressable)
            Spacer()
            big("forward.fill") { await vm.command(.next, model.client) }
            Spacer()
            small("repeat", on: vm.media?.repeat != "off") { await vm.command(.repeat, model.client) }
        }
    }

    private var volume: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill").font(.caption).foregroundStyle(Theme.secondaryText)
            Slider(value: Binding(get: { Double(vm.volume) }, set: { v in Task { await vm.setVolume(Int(v), model.client) } }), in: 0...100)
                .tint(Theme.neon)
            Image(systemName: "speaker.wave.3.fill").font(.caption).foregroundStyle(Theme.secondaryText)
        }
    }

    private func big(_ icon: String, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Image(systemName: icon).font(.system(size: 30)).foregroundStyle(Theme.text).frame(width: 54, height: 54)
        }
        .buttonStyle(.pressable)
    }

    private func small(_ icon: String, on: Bool, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Image(systemName: icon).font(.body.weight(.semibold))
                .foregroundStyle(on ? Theme.neon : Theme.secondaryText)
                .frame(width: 40, height: 40)
        }
        .buttonStyle(.pressable)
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
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
