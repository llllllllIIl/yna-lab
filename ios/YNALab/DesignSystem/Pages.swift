import SwiftUI

/// The night behind every page.
struct Backdrop: View {
    var body: some View {
        LinearGradient(stops: [
            .init(color: Color(hex: 0x071A49), location: 0),
            .init(color: Color(hex: 0x04102F), location: 0.26),
            .init(color: Color(hex: 0x030A20), location: 0.58),
            .init(color: Theme.night, location: 1),
        ], startPoint: .top, endPoint: .bottom)
        .ignoresSafeArea()
    }
}

extension View {
    /// Page of a NavigationStack or of a sheet: its own background, no system bar.
    func page() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { Backdrop() }
            .toolbar(.hidden, for: .navigationBar)
    }
}

extension EnvironmentValues {
    /// False while the section is alive behind another one: stop timers, animations and live pictures.
    @Entry var isInFront = true
}

/// Top of a section: its name, one line that says how things are, and its keys.
struct SectionHeader<Trailing: View>: View {
    /// The little light before the status line.
    enum Light { case none, on, problem }

    let title: String
    var status: String?
    var light = Light.none
    @ViewBuilder let trailing: Trailing

    init(_ title: String, status: String? = nil, light: Light = .none, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.status = status
        self.light = light
        self.trailing = trailing()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 8) {
                Text(title).type(.title).foregroundStyle(Theme.text)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                trailing
            }
            .frame(minHeight: 44)
            if let status {
                HStack(spacing: 9) {
                    switch light {
                    case .none: EmptyView()
                    case .on: Lamp()
                    case .problem: Lamp(tone: .red)
                    }
                    Text(status).type(.secondary).foregroundStyle(Theme.text2).lineLimit(1).minimumScaleFactor(0.85)
                        .contentTransition(.numericText())
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, Theme.margin)
        .padding(.top, 1)
        .padding(.bottom, 14)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: String, status: String? = nil, light: Light = .none) {
        self.init(title, status: status, light: light) { EmptyView() }
    }
}

/// Top of a page inside a section: the way back, its title, and keys.
struct PageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    var subtitleColor = Theme.text2
    let back: () -> Void
    @ViewBuilder let trailing: Trailing

    init(_ title: String, subtitle: String? = nil, subtitleColor: Color = Theme.text2,
         back: @escaping () -> Void, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.subtitleColor = subtitleColor
        self.back = back
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            IconKey(.back, "Indietro", action: back)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).type(.subheading).foregroundStyle(Theme.text).lineLimit(1)
                if let subtitle { Text(subtitle).type(.note).foregroundStyle(subtitleColor).lineLimit(1).minimumScaleFactor(0.8) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing
        }
        .frame(minHeight: 44)
        .padding(.horizontal, Theme.margin)
        .padding(.vertical, 4)
    }
}

extension PageHeader where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil, subtitleColor: Color = Theme.text2, back: @escaping () -> Void) {
        self.init(title, subtitle: subtitle, subtitleColor: subtitleColor, back: back) { EmptyView() }
    }
}

/// Nothing here, or something is missing: what happened, what it means, and one key.
struct EmptyNote: View {
    let glyph: Glyph
    let title: String
    let text: String
    var key: String?
    /// The key is the thing to do now, not just a possibility.
    var isMain = true
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: 10) {
            Icon(glyph, size: 52).foregroundStyle(Theme.light).padding(.bottom, 8)
            Text(title).type(.subheading).foregroundStyle(Theme.text)
            Text(text).type(.secondary).foregroundStyle(Theme.text2)
            if let key {
                Button(action: action) { KeyLabel(key) }
                    .buttonStyle(.key(isMain ? .lit : .normal))
                    .padding(.top, 14)
                    .frame(maxWidth: 300)
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}
