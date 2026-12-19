import SwiftData
import SwiftUI

/// "PC" tab: PC status, live screen (where the Claude app on the PC can be used), quick actions, calls.
struct PCView: View {
    @Environment(AppModel.self) private var model
    @Environment(StreamPlayer.self) private var player
    @Query private var agenda: [AgendaItem]
    @State private var status: PCStatus?
    @State private var preview = ScreenSocket()
    @State private var showScreen = false
    @State private var confirmShutdown = false
    @State private var shutdownMinutes = 5
    @State private var toast: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ScreenHeader(title: "YNA Lab", subtitle: model.pcName.map { "Connesso a \($0)" })
                connectionRow
                screenCard
                callButtons
                quickActions
                statsRow
            }
            .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
        .overlay(alignment: .top) {
            if let toast {
                Text(toast).font(.footnote.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8)
                    .glassCard(padding: 0, tint: Theme.primary).transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .task { await refreshLoop() }
        .onAppear { if model.online { preview.connect(client: model.client, screen: 0, fps: 3, maxWidth: 640) } }
        .onDisappear { preview.disconnect() }
        .fullScreenCover(isPresented: $showScreen, onDismiss: {
            preview.connect(client: model.client, screen: 0, fps: 3, maxWidth: 640)
        }) { ScreenViewer() }
        .confirmationDialog("Spegnere il PC?", isPresented: $confirmShutdown, titleVisibility: .visible) {
            ForEach([0, 5, 15, 30, 60], id: \.self) { m in
                Button(m == 0 ? "Adesso" : "Tra \(m) minuti", role: .destructive) { Task { await shutdown(m) } }
            }
            if status?.shutdownAt != nil {
                Button("Annulla spegnimento programmato") { Task { await run(.cancelShutdown, "Spegnimento annullato") } }
            }
        }
        .animation(Theme.spring, value: toast)
    }

    private var connectionRow: some View {
        HStack {
            Image(systemName: model.online ? "dot.radiowaves.left.and.right" : "wifi.slash")
            Text(model.online ? "Connesso a \(model.pcName ?? "PC") · Latenza \(model.latencyMs ?? 0) ms"
                              : "PC non raggiungibile: è acceso? Sei sulla stessa rete o su Tailscale?")
                .font(.footnote)
            Spacer()
        }
        .foregroundStyle(model.online ? Theme.secondaryText : Theme.danger)
        .glassCard(padding: 12)
        .padding(.horizontal, 16)
    }

    private var screenCard: some View {
        Button { showScreen = true } label: {
            ZStack(alignment: .bottomLeading) {
                Group {
                    if let image = preview.image {
                        Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
                    } else {
                        Rectangle().fill(.white.opacity(0.04)).aspectRatio(16 / 9, contentMode: .fit)
                            .overlay(Image(systemName: "display").font(.largeTitle).foregroundStyle(Theme.secondaryText))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                Label("Apri schermo del PC · chat di Claude", systemImage: "rectangle.on.rectangle")
                    .font(.caption.weight(.bold)).padding(8)
                    .background(Capsule().fill(.black.opacity(0.6)))
                    .padding(10)
            }
        }
        .buttonStyle(.pressable)
        .glassCard(padding: 10)
        .padding(.horizontal, 16)
    }

    private var callButtons: some View {
        HStack(spacing: 12) {
            callButton("Chiama Claude\nsul PC", icon: "desktopcomputer", color: Theme.primary) { model.overlay = .claudeCall(pc: true) }
            callButton("Chiama Claude\ndal telefono", icon: "iphone", color: Theme.accent) { model.overlay = .claudeCall(pc: false) }
        }
        .padding(.horizontal, 16)
    }

    private func callButton(_ title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "phone.fill").font(.headline).foregroundStyle(.black)
                    .frame(width: 38, height: 38).background(Circle().fill(color)).shadow(color: color, radius: 10)
                Text(title).font(.footnote.weight(.bold)).multilineTextAlignment(.leading).foregroundStyle(Theme.text)
                Spacer(minLength: 0)
                Image(systemName: icon).foregroundStyle(color)
            }
            .frame(maxWidth: .infinity)
            .glassCard(padding: 12, tint: color)
        }
        .buttonStyle(.pressable)
        .disabled(!model.online)
        .opacity(model.online ? 1 : 0.5)
    }

    private var quickActions: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                actionTile("Spegni\nil PC", icon: "power", color: Theme.danger) { confirmShutdown = true }
                actionTile("Blocca\nschermo", icon: "lock.fill") { Task { await run(.lock, "Schermo bloccato") } }
                actionTile("Stato\nsistema", icon: "gauge.with.dots.needle.67percent") { Task { await refresh(); show("Stato aggiornato") } }
                actionTile("Sospendi\nil PC", icon: "moon.fill") { Task { await run(.sleep, "PC in sospensione") } }
                actionTile("Briefing\noggi", icon: "text.bubble.fill", color: Theme.accent) { speakBriefing() }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
    }

    private func actionTile(_ title: String, icon: String, color: Color = Theme.primary, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.title2).foregroundStyle(color).shadow(color: color, radius: 8)
                Text(title).font(.caption.weight(.semibold)).multilineTextAlignment(.center).foregroundStyle(Theme.text)
            }
            .frame(width: 86, height: 96)
            .glassCard(padding: 6)
        }
        .buttonStyle(.pressable)
    }

    private var statsRow: some View {
        @Bindable var player = player
        return HStack(spacing: 14) {
            stat("CPU", status?.cpu)
            stat("RAM", status?.ram)
            stat("GPU", status?.gpu)
            Divider().frame(height: 30)
            Toggle(isOn: Binding(get: { player.isPlaying }, set: { on in
                on ? player.play(url: model.client.streamURL) : player.stop()
            })) {
                Text("Audio\nPC").font(.caption2.weight(.semibold)).foregroundStyle(Theme.secondaryText)
            }
            .toggleStyle(.switch)
            .fixedSize()
        }
        .glassCard(padding: 12)
        .padding(.horizontal, 16)
    }

    private func stat(_ name: String, _ value: Double?) -> some View {
        VStack(spacing: 2) {
            Text(name).font(.caption2.weight(.semibold)).foregroundStyle(Theme.secondaryText)
            Text(value.map { "\(Int($0.rounded()))%" } ?? "–").font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(Theme.text).contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Actions

    private func refreshLoop() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private func refresh() async {
        do { let s = try await model.client.status(); withAnimation(Theme.spring) { status = s } }
        catch { model.report(error) }
    }

    private func run(_ action: PCAction, _ done: String) async {
        do { try await model.client.action(action); show(done) }
        catch { model.report(error); show("Non riuscito: PC non raggiungibile") }
    }

    private func shutdown(_ minutes: Int) async {
        await run(.shutdown(minutes: minutes), minutes == 0 ? "Spegnimento in corso" : "Il PC si spegnerà tra \(minutes) minuti")
        await refresh()
    }

    private func show(_ text: String) {
        toast = text
        Task { try? await Task.sleep(for: .seconds(2.5)); toast = nil }
    }

    @State private var briefingSpeaker = Speaker()

    private func speakBriefing() {
        let text = AgendaQueries.briefingText(for: .now, from: agenda.map(\.entry))
        briefingSpeaker.speak(text) {}
        show("Leggo il briefing di oggi")
    }
}
