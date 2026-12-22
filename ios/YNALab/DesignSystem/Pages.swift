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

/// Top of a section: its name and up to two keys.
struct SectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: Trailing

    init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 9) {
            Text(title).type(.title).foregroundStyle(Theme.text)
                .lineLimit(1).minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing
        }
        .frame(minHeight: 46)
        .padding(.horizontal, Theme.margin)
        .padding(.top, 6)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: String) { self.init(title) { EmptyView() } }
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
                if let subtitle { Text(subtitle).type(.note).foregroundStyle(subtitleColor).lineLimit(1) }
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

/// Nothing here yet: what this place is for and the key to begin.
struct EmptyNote: View {
    let glyph: Glyph
    let title: String
    let text: String
    var key: String?
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: 10) {
            Icon(glyph, size: 34).foregroundStyle(Theme.tick)
            Text(title).type(.subheading).foregroundStyle(Theme.text)
            Text(text).type(.secondary).foregroundStyle(Theme.text2)
            if let key {
                Button(action: action) { KeyLabel(key) }
                    .buttonStyle(.key)
                    .padding(.top, 8)
                    .frame(maxWidth: 260)
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}
