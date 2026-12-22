import SwiftUI

/// The call while the user looks at something else: a strip above the tabs. Touch it to come back.
struct CallBar: View {
    @Environment(CallCenter.self) private var call

    var body: some View {
        let scene = call.scene
        let mood = FaceRing.Mood(scene)
        HStack(spacing: 10) {
            Button { call.isExpanded = true } label: {
                HStack(spacing: 11) {
                    FaceRing(radius: 17, mood: mood, level: mood == .speaking ? call.meter.claude : call.meter.user)
                        .padding(-7)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(CallWords.title(call.kind ?? .pc)).type(.key).foregroundStyle(Theme.text).lineLimit(1)
                        HStack(spacing: 0) {
                            Text(Self.state(scene)).lineLimit(1).truncationMode(.tail)
                            CallClock(start: scene.startedAt, prefix: ", ").fixedSize()
                        }
                        .type(.note).foregroundStyle(Theme.text2)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Torna alla chiamata")
            IconKey(scene.isMuted ? .micOff : .mic, scene.isMuted ? "Riattiva il microfono" : "Spegni il microfono", kind: scene.isMuted ? .lit : .normal) {
                Haptics.selection()
                call.mute(!scene.isMuted)
            }
            IconKey(.hangup, "Riattacca", kind: .red) { call.hangUp() }
        }
        .padding(.leading, 9)
        .padding(.trailing, 8)
        .frame(height: 60)
        .panel(live: true, tone: mood == .problem ? .red : .blue)
        .background { RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous).fill(Theme.bar.opacity(0.94)) }
        .padding(.horizontal, Theme.margin)
        .padding(.bottom, 8)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .environment(\.isInFront, !call.isExpanded)
        .accessibilityHidden(call.isExpanded)
        // The strip lives as long as the call, also under its screen: meanwhile the iPhone does not sleep.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    /// Shorter than on the whole screen: there is no face to touch here.
    static func state(_ scene: CallScene) -> String {
        if scene.approval != nil, scene.approval?.outcome == nil { return "Aspetta la tua risposta" }
        return scene.state == .speaking ? "Parla" : CallWords.state(scene)
    }
}
