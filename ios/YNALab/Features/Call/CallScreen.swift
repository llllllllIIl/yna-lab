import SwiftUI

/// The call on the whole screen.
struct CallScreen: View {
    @Environment(CallCenter.self) private var call

    var body: some View {
        VStack {
            Spacer()
            HStack {
                Button { call.isExpanded = false } label: { KeyLabel("Riduci", .down) }.buttonStyle(.key)
                Button { call.hangUp() } label: { KeyLabel("Chiudi", .hangup) }.buttonStyle(.key(.red))
            }
            .padding(Theme.margin)
        }
        .background { Backdrop() }
    }
}

/// The call while the user looks at something else: a strip above the tabs.
struct CallBar: View {
    @Environment(CallCenter.self) private var call

    var body: some View {
        Button { call.isExpanded = true } label: { KeyLabel("Chiamata con Claude", .phone) }
            .buttonStyle(.key(.lit, height: 44))
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
    }
}
