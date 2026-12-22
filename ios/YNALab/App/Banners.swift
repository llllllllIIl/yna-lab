import Observation
import SwiftUI

/// Short messages at the top of the screen: something was done, something went wrong, take it back.
@MainActor
@Observable
final class Banners {
    struct Banner: Identifiable {
        let id = UUID()
        let text: String
        let glyph: Glyph
        let isProblem: Bool
        let actionTitle: String?
        let action: () -> Void
    }

    private(set) var current: Banner?
    @ObservationIgnored private var timer: Task<Void, Never>?

    func show(_ text: String, glyph: Glyph = .check, action title: String? = nil, perform action: @escaping () -> Void = {}) {
        put(Banner(text: text, glyph: glyph, isProblem: false, actionTitle: title, action: action), seconds: title == nil ? 2.5 : 5)
    }

    func problem(_ text: String) {
        Haptics.warning()
        put(Banner(text: text, glyph: .warning, isProblem: true, actionTitle: nil, action: {}), seconds: 4)
    }

    /// The error of a request, in the user's words. Cancelled requests say nothing.
    func problem(_ error: Error) {
        switch error {
        case is CancellationError: break
        case let error as BridgeError: problem(error.message)
        default: problem("Qualcosa non ha funzionato.")
        }
    }

    func dismiss() {
        timer?.cancel()
        current = nil
    }

    private func put(_ banner: Banner, seconds: Double) {
        current = banner
        UIAccessibility.post(notification: .announcement, argument: banner.text)
        timer?.cancel()
        timer = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { current = nil }
        }
    }
}

struct BannerView: View {
    @Environment(Banners.self) private var banners

    var body: some View {
        VStack {
            if let banner = banners.current {
                HStack(spacing: 11) {
                    Icon(banner.glyph, size: 21).foregroundStyle(banner.isProblem ? Theme.redText : Theme.light)
                    Text(banner.text).type(.secondary).foregroundStyle(Theme.text)
                    Spacer(minLength: 4)
                    if let title = banner.actionTitle {
                        Button(title) {
                            banner.action()
                            banners.dismiss()
                        }
                        .type(.secondary).fontWeight(.semibold)
                        .tint(Theme.light)
                    }
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 50)
                .background { RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous).fill(Color(hex: 0x0A1A44)) }
                .overlay {
                    RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                        .strokeBorder(banner.isProblem ? Theme.red.opacity(0.7) : Theme.liveEdge, lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.5), radius: 14, y: 6)
                .padding(.horizontal, 14)
                .gesture(DragGesture(minimumDistance: 8).onEnded { if $0.translation.height < 0 { banners.dismiss() } })
                .onTapGesture { banners.dismiss() }
                .transition(.move(edge: .top).combined(with: .opacity))
                .id(banner.id)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 4)
        .animation(Theme.Motion.panel, value: banners.current?.id)
    }
}
