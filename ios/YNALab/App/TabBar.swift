import SwiftUI

/// The six sections. The index glides along the ruler to the one in front.
struct TabBar: View {
    @Environment(Router.self) private var router
    @Environment(ClaudeInbox.self) private var inbox

    /// Without the home area; on phones with a home button there is a little more air.
    static let height: CGFloat = 52

    var body: some View {
        let tabs = AppTab.allCases
        let position = (Double(tabs.firstIndex(of: router.tab) ?? 0) + 0.5) / Double(tabs.count)
        HStack(spacing: 0) {
            ForEach(tabs) { item($0) }
        }
        .padding(.top, 17)
        .frame(height: Self.height, alignment: .top)
        .padding(.bottom, hasHomeButton ? 8 : 0)
        .overlay(alignment: .top) {
            ZStack(alignment: .top) {
                Rectangle().fill(Theme.edge).frame(height: 1)
                Ruler(value: position, ticks: 78, major: 1000, minorLength: 3, majorLength: 3, growth: 9, spread: 15,
                      fills: false, reach: 46, edge: .top, indexLength: 12)
                    .frame(height: 14)
                    .animation(Theme.Motion.index, value: router.tab)
            }
            .allowsHitTesting(false)
        }
        .background {
            LinearGradient(colors: [Color(hex: 0x050F2C), Theme.night], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            // Content fades before it goes under the bar.
            LinearGradient(colors: [Color(hex: 0x050F2C, opacity: 0), Color(hex: 0x050F2C)], startPoint: .top, endPoint: .bottom)
                .frame(height: 34)
                .offset(y: -34)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
    }

    private var hasHomeButton: Bool {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return (scene?.keyWindow?.safeAreaInsets.bottom ?? 0) == 0
    }

    private func item(_ tab: AppTab) -> some View {
        let isOn = router.tab == tab
        let badge = tab == .claude ? inbox.unread : 0
        return Button {
            if isOn {
                router.returnToTop()
            } else {
                Haptics.selection()
                router.tab = tab
            }
        } label: {
            VStack(spacing: 1) {
                Icon(tab.glyph, size: 25)
                    .foregroundStyle(isOn ? Theme.light : Color(hex: 0x93A9D6))
                    .shadow(color: isOn ? Color(hex: 0x1882FF) : .clear, radius: 6)
                    .overlay(alignment: .topTrailing) {
                        if badge > 0 { Badge(count: badge).offset(x: 9, y: -5) }
                    }
                Text(tab.title).type(.label).foregroundStyle(isOn ? .white : Color(hex: 0x93A9D6)).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityShowsLargeContentViewer {
            Image("Icons/\(tab.glyph.rawValue)")
            Text(tab.title)
        }
        .accessibilityLabel(tab.title)
        .accessibilityValue(badge > 0 ? "\(badge) da leggere" : "")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// How many new things.
struct Badge: View {
    let count: Int

    var body: some View {
        Text(count > 9 ? "9+" : "\(count)")
            .font(.system(size: 12, weight: .bold)).monospacedDigit()
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 4)
            .frame(minWidth: 17, minHeight: 17)
            .background { RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(Color(hex: 0x43BEFF)) }
            .padding(2)
            .background { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(hex: 0x050F2C)) }
    }
}

extension AppTab {
    var glyph: Glyph {
        switch self {
        case .claude: .claude
        case .pc: .pc
        case .agenda: .agenda
        case .alarms: .alarms
        case .music: .music
        case .photos: .photos
        }
    }
}
