import SwiftUI

/// What Claude can see of the iPhone, and how to show it: the screen, recorded by iOS, or the camera.
struct PhoneCard: View {
    let scene: CallScene
    let look: (CallScene.Sight) -> Void
    /// "Va bene, dimmi tu cosa vedi."
    @Binding var isDeclined: Bool

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .panel(live: isLive)
    }

    private var isLive: Bool { !isDeclined || scene.isPhoneSeen || scene.sight == .camera }

    @ViewBuilder private var content: some View {
        if scene.sight == .camera {
            line(.camera, "Claude vede la fotocamera", tint: Theme.light) { stop { look(.none) } }
        } else if scene.isPhoneSeen {
            line(.iphone, "Claude vede il tuo iPhone", tint: Theme.light) {
                stop {}
                    .accessibilityHidden(true)
                    .overlay { BroadcastPicker(name: "Ferma la registrazione") { look(.none) } }
            }
        } else if isDeclined {
            line(.iphone, "Va bene, dimmi tu cosa vedi.", tint: Theme.text2) {
                Button { isDeclined = false } label: { Text("Mostra").type(.key).padding(.horizontal, 14) }.buttonStyle(.key(.normal, height: 44))
            }
        } else {
            offer
        }
    }

    private var offer: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 13) {
                Icon(.iphone, size: 28).foregroundStyle(Theme.light)
                    .frame(width: 52, height: 52)
                    .background { tile.fill(LinearGradient(colors: [Theme.keyTop, Theme.keyBottom], startPoint: .top, endPoint: .bottom)) }
                    .overlay { tile.strokeBorder(Theme.keyEdge, lineWidth: 1) }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Fai vedere l’iPhone a Claude").type(.strong).foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(explanation).type(.secondary).foregroundStyle(Theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
            }
            .overlay(alignment: .topTrailing) {
                Button { isDeclined = true } label: {
                    Icon(.close, size: 17).foregroundStyle(Theme.text2).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .offset(x: 12, y: -13)
                .accessibilityLabel("Non ora")
            }
            HStack(spacing: 10) {
                if BroadcastPicker.recorder != nil {
                    Button {} label: { KeyLabel("Mostra lo schermo", .record) }
                        .buttonStyle(.key(.lit))
                        .accessibilityHidden(true)
                        .overlay {
                            BroadcastPicker(name: "Mostra lo schermo") { look(.phone) }
                        }
                    Button { look(.camera) } label: { Icon(.camera, size: 23).frame(width: 50, height: 50) }
                        .buttonStyle(KeyStyle(ink: Theme.light))
                        .accessibilityLabel("Fai vedere con la fotocamera")
                } else {
                    Button { look(.camera) } label: { KeyLabel("Usa la fotocamera", .camera) }.buttonStyle(.key(.lit))
                }
            }
        }
        .padding(14)
    }

    private var tile: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous) }

    private var explanation: String {
        if BroadcastPicker.recorder == nil {
            return "Manca la parte che registra lo schermo: reinstalla l’app da AltStore lasciando le estensioni."
        }
        return scene.sight == .phone ? "Non mi arriva ancora niente: scegli «YNA Lab Schermo» e avvia la registrazione."
            : "Scegli «YNA Lab Schermo» e avvia la registrazione."
    }

    private func line<Key: View>(_ glyph: Glyph, _ text: String, tint: Color, @ViewBuilder key: () -> Key) -> some View {
        HStack(spacing: 11) {
            Icon(glyph, size: 23).foregroundStyle(tint)
            Text(text).type(.key).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            key()
        }
        .padding(.leading, 14)
        .padding([.vertical, .trailing], 8)
        .frame(minHeight: 60)
    }

    private func stop(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text("Ferma").type(.key).padding(.horizontal, 14) }.buttonStyle(.key(.normal, height: 44))
    }
}
