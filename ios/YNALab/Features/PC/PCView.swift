import SwiftUI

/// "PC" tab: status, live screen (where the Claude desktop app can be used), actions, connection settings.
struct PCView: View {
    @Environment(AppModel.self) private var model
    @Environment(StreamPlayer.self) private var player
    @State private var status: PCStatus?
    @State private var preview = ScreenSocket()
    @State private var screens: [ScreenInfo] = []
    @State private var screen = 0
    @State private var showScreen = false
    @State private var confirmShutdown = false
    @State private var confirmUnpair = false
    @State private var hostDraft = ""
    @State private var toast: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                NeonTitle(title: "PC")
                NeonGroup {
                    NeonRow(title: "", first: true) {
                        HStack {
                            StatusDot(online: model.online)
                            Spacer()
                            Text(model.online ? "\(model.pcName ?? "PC") · \(model.latencyMs ?? 0) ms" : "non raggiungibile")
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    NeonRow(title: "CPU · RAM · GPU") {
                        Text("\(pct(status?.cpu)) · \(pct(status?.ram)) · \(pct(status?.gpu))")
                            .foregroundStyle(Theme.secondaryText).monospacedDigit()
                    }
                    NeonRow(title: "Audio sul telefono") {
                        Toggle("", isOn: Binding(get: { player.isPlaying }, set: { on in
                            on ? player.play(url: model.client.streamURL) : player.stop()
                        })).labelsHidden().tint(Theme.neon)
                    }
                    if let at = status?.shutdownAt {
                        NeonRow(icon: "power", iconColor: Theme.danger, title: "Spegnimento alle \(time(at))") {
                            Button("Annulla") { Task { await run(.cancelShutdown, "Spegnimento annullato") } }
                                .foregroundStyle(Theme.neon)
                        }
                    }
                }
                .padding(.horizontal, 16)

                NeonCaption(text: "Schermo")
                screenCard.padding(.horizontal, 16)

                NeonCaption(text: "Azioni")
                NeonGroup {
                    actionRow("Blocca schermo", icon: "lock.fill", color: Color(hex: 0x3A4A6B), first: true) { await run(.lock, "Schermo bloccato") }
                    actionRow("Sospendi", icon: "moon.fill", color: Theme.accent) { await run(.sleep, "PC in sospensione") }
                    Button { confirmShutdown = true } label: {
                        NeonRow(icon: "power", iconColor: Theme.danger, title: "Spegni…", titleColor: Theme.danger)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)

                NeonCaption(text: "Collegamento")
                NeonGroup {
                    NeonRow(title: "Indirizzo", first: true) {
                        TextField("192.168.1.20", text: $hostDraft)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .foregroundStyle(Theme.secondaryText)
                            .onSubmit {
                                model.host = hostDraft.trimmingCharacters(in: .whitespaces)
                                Task { await model.checkHealth() }
                            }
                    }
                    Button { confirmUnpair = true } label: {
                        NeonRow(title: "Scollega questo telefono", titleColor: Theme.danger)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                Text("Se il PC cambia indirizzo dopo un riavvio, scrivilo qui. Con Tailscale puoi usare il nome del PC.")
                    .font(.footnote).foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 32).padding(.top, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .overlay(alignment: .top) {
            if let toast {
                Text(toast).font(.footnote.weight(.semibold)).foregroundStyle(Theme.text)
                    .glassCard(padding: 10, tint: Theme.neon)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(Theme.spring, value: toast)
        .task {
            hostDraft = model.host
            screens = (try? await model.client.screens()) ?? []
            preview.connect(client: model.client, screen: screen, fps: 3, maxWidth: 640)
            await refreshLoop()
        }
        .onDisappear { preview.disconnect() }
        .fullScreenCover(isPresented: $showScreen, onDismiss: {
            preview.connect(client: model.client, screen: screen, fps: 3, maxWidth: 640)
        }) { ScreenViewer() }
        .confirmationDialog("Spegnere il PC?", isPresented: $confirmShutdown, titleVisibility: .visible) {
            ForEach([0, 5, 15, 30, 60], id: \.self) { m in
                Button(m == 0 ? "Adesso" : "Tra \(m) minuti", role: .destructive) { Task { await shutdown(m) } }
            }
        }
        .confirmationDialog("Scollegare questo telefono dal PC?", isPresented: $confirmUnpair, titleVisibility: .visible) {
            Button("Scollega", role: .destructive) { model.forgetPairing() }
        } message: {
            Text("Per ricollegarlo servirà di nuovo il codice di abbinamento.")
        }
    }

    private var screenCard: some View {
        VStack(spacing: 10) {
            Button { showScreen = true } label: {
                ZStack(alignment: .bottomTrailing) {
                    Group {
                        if let image = preview.image {
                            Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
                        } else {
                            Rectangle().fill(Theme.background).aspectRatio(16 / 9, contentMode: .fit)
                                .overlay(Image(systemName: "display").font(.largeTitle).foregroundStyle(Theme.secondaryText))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.footnote.weight(.bold)).foregroundStyle(Theme.text)
                        .padding(7).background(RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.6)))
                        .padding(8)
                }
            }
            .buttonStyle(.pressable)
            if screens.count > 1 {
                Picker("Schermo", selection: $screen) {
                    ForEach(screens) { Text("Schermo \($0.index + 1)").tag($0.index) }
                }
                .pickerStyle(.segmented)
                .onChange(of: screen) { _, s in preview.connect(client: model.client, screen: s, fps: 3, maxWidth: 640) }
            }
        }
        .glassCard(padding: 10)
    }

    private func actionRow(_ title: String, icon: String, color: Color, first: Bool = false, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            NeonRow(icon: icon, iconColor: color, title: title, first: first) {
                Image(systemName: "chevron.right").foregroundStyle(Theme.secondaryText)
            }
        }
        .buttonStyle(.plain)
    }

    private func pct(_ v: Double?) -> String { v.map { "\(Int($0.rounded()))%" } ?? "–" }

    private func time(_ iso: String) -> String {
        guard let d = ISO8601DateFormatter().date(from: iso) ?? (try? Date(iso, strategy: .iso8601)) else { return iso }
        return d.formatted(date: .omitted, time: .shortened)
    }

    private func refreshLoop() async {
        while !Task.isCancelled {
            do { status = try await model.client.status() } catch { model.report(error) }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private func run(_ action: PCAction, _ done: String) async {
        do { try await model.client.action(action); show(done) }
        catch { model.report(error); show("Non riuscito: PC non raggiungibile") }
    }

    private func shutdown(_ minutes: Int) async {
        await run(.shutdown(minutes: minutes), minutes == 0 ? "Spegnimento in corso" : "Il PC si spegnerà tra \(minutes) minuti")
    }

    private func show(_ text: String) {
        toast = text
        Task { try? await Task.sleep(for: .seconds(2.5)); toast = nil }
    }
}
