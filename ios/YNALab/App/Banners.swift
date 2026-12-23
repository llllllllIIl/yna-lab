import Observation
import SwiftUI

/// Short messages at the top of the screen, one at a time: something was done, something went wrong,
/// a chat has something to show.
@MainActor
@Observable
final class Banners {
    struct Banner: Identifiable {
        let id = UUID()
        let title: String
        var detail: String?
        var glyph: Glyph = .check
        /// A key at the end: "Apri", "Annulla", "Riprova".
        var key: String?
        /// It asks for something: lit border.
        var isLive = false
        var isProblem = false
        var action: () -> Void = {}
    }

    private(set) var current: Banner?
    @ObservationIgnored private var timer: Task<Void, Never>?

    func show(_ banner: Banner) {
        current = banner
        UIAccessibility.post(notification: .announcement, argument: [banner.title, banner.detail].compactMap(\.self).joined(separator: ". "))
        timer?.cancel()
        timer = Task {
            try? await Task.sleep(for: .seconds(banner.key == nil ? 4 : 8))
            if !Task.isCancelled { current = nil }
        }
    }

    func show(_ title: String, _ detail: String? = nil, glyph: Glyph = .check) {
        show(Banner(title: title, detail: detail, glyph: glyph))
    }

    func problem(_ title: String, _ detail: String? = nil) {
        Haptics.warning()
        show(Banner(title: title, detail: detail, glyph: .warning, isProblem: true))
    }

    /// The error of a request, in the user's words. Cancelled requests say nothing.
    func problem(_ error: Error) {
        switch error {
        case is CancellationError: break
        case let error as BridgeError: problem(error.message)
        default: problem("Qualcosa non ha funzionato")
        }
    }

    func dismiss() {
        timer?.cancel()
        current = nil
    }
}

struct BannerView: View {
    @Environment(Banners.self) private var banners

    var body: some View {
        VStack {
            if let banner = banners.current {
                HStack(spacing: 12) {
                    Icon(banner.glyph, size: 23).foregroundStyle(banner.isProblem ? Theme.redText : Theme.light)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(banner.title).type(.key).foregroundStyle(Theme.text)
                        if let detail = banner.detail { Text(detail).type(.note).foregroundStyle(Theme.text2).lineLimit(2) }
                    }
                    Spacer(minLength: 4)
                    if let key = banner.key {
                        Button {
                            banners.dismiss()
                            banner.action()
                        } label: {
                            Text(key).type(.key).padding(.horizontal, 14)
                        }
                        .buttonStyle(.key(.normal, height: 44))
                    }
                }
                .padding(.leading, 14)
                .padding(.trailing, 9)
                .padding(.vertical, 8)
                .frame(minHeight: 62)
                .panel(live: banner.isLive || banner.isProblem, tone: banner.isProblem ? .red : .blue)
                // What is behind must not be read through.
                .background { RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous).fill(Color(hex: 0x050F2C, opacity: 0.94)) }
                .shadow(color: .black.opacity(0.5), radius: 14, y: 6)
                .padding(.horizontal, Theme.margin)
                .gesture(DragGesture(minimumDistance: 8).onEnded { if $0.translation.height < 0 { banners.dismiss() } })
                .transition(.offset(y: -12).combined(with: .opacity))
                .id(banner.id)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .animation(Theme.Motion.panel, value: banners.current?.id)
    }
}
