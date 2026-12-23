import SwiftUI

/// What there is to tidy: the month in progress, screenshots, heavy videos, then every month.
struct PhotosView: View {
    @Environment(Router.self) private var router

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.photos) {
            PhotosHome()
                .navigationDestination(for: Router.PhotosPage.self) { page in
                    switch page {
                    case .bin: BinView { router.photos = [] }.page()
                    }
                }
        }
    }
}

private struct PhotosHome: View {
    @Environment(PhotosModel.self) private var photos
    @Environment(Router.self) private var router
    @Environment(\.isInFront) private var isInFront
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            SectionHeader("Foto", status: status) {
                if photos.binCount > 0 { BinKey(count: photos.binCount) { router.photos = [.bin] } }
            }
            if !photos.access.canRead {
                Spacer(minLength: 0)
                AccessNote()
                Spacer(minLength: 0)
                Spacer(minLength: 0)
            } else if photos.phase == .ready, photos.index.items.isEmpty {
                if photos.access == .limited { LimitedPanel().padding(.horizontal, Theme.margin) }
                Spacer(minLength: 0)
                EmptyNote(glyph: .photos, title: "Non ci sono foto", text: "Quando ne scatti una la trovi qui.")
                Spacer(minLength: 0)
                Spacer(minLength: 0)
            } else {
                list
            }
        }
        .page()
        // The frame hides what is covered, but not through a navigation stack.
        .accessibilityHidden(!isInFront)
        .task(id: isInFront) { if isInFront { photos.open() } }
        .onChange(of: router.cover) { _, cover in if cover == nil { photos.refreshOverview() } }
    }

    private var status: String? {
        guard photos.access.canRead else { return nil }
        guard photos.phase == .ready else { return photos.countingText ?? "Conto le foto" }
        let count = photos.overview.count
        guard count > 0 else { return nil }
        let size = photos.overview.bytes.map { ", \(PhotoText.size($0))" } ?? ""
        return "\(PhotoText.count(count)) \(count == 1 ? "elemento" : "foto e video")\(size)"
    }

    private var list: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 0) {
                    top.id("top")
                    if !photos.overview.months.isEmpty { months }
                }
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .onChange(of: router.topRequests) {
                if isInFront { withAnimation(Theme.Motion.panel) { reader.scrollTo("top", anchor: .top) } }
            }
        }
    }

    private var top: some View {
        VStack(spacing: 14) {
            if photos.access == .limited { LimitedPanel() }
            if photos.overview.count == 0 {
                LoadingHome()
            } else {
                if let hero = photos.overview.hero { HeroMonth(group: hero) { tidy(hero.scope) } } else { AllDone() }
                collections
            }
        }
        .padding(.horizontal, Theme.margin)
    }

    private var collections: some View {
        let groups = [photos.overview.screenshots, photos.overview.videos, photos.overview.undated].compactMap(\.self).filter { $0.present > 0 }
        let stack = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return stack {
            ForEach(groups) { group in CollectionTile(group: group) { tidy(group.scope) } }
        }
    }

    @ViewBuilder
    private var months: some View {
        HStack {
            Text("Per mese").type(.strong).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            OrderMenu()
        }
        .frame(minHeight: 44)
        .padding(.horizontal, Theme.margin)
        .padding(.top, 9)
        ForEach(photos.overview.months) { group in
            MonthRow(group: group) { tidy(group.scope) }
        }
    }

    private func tidy(_ scope: TidyScope) {
        photos.tidy(scope)
        router.cover = .tidy
    }
}

private struct OrderMenu: View {
    @Environment(PhotosModel.self) private var photos

    var body: some View {
        @Bindable var photos = photos
        Menu {
            Picker("Ordine dei mesi", selection: $photos.order) {
                ForEach(MonthOrder.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(photos.order.title).type(.key)
                Icon(.down, size: 16)
            }
            .foregroundStyle(Theme.light)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Ordine dei mesi: \(photos.order.title)")
    }
}

/// Every photo was decided.
private struct AllDone: View {
    var body: some View {
        VStack(spacing: 6) {
            Icon(.check, size: 40).foregroundStyle(Theme.light)
            Text("È tutto a posto").type(.subheading).foregroundStyle(Theme.text)
            Text("Hai deciso per ogni foto. Le nuove le trovi qui.").type(.secondary).foregroundStyle(Theme.text2)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, minHeight: 160)
        .panel(padding: 14)
    }
}

/// The shape of the page while the photos are being counted.
private struct LoadingHome: View {
    @State private var isShown = false

    var body: some View {
        VStack(spacing: 14) {
            RoundedRectangle(cornerRadius: Theme.Radius.panel).fill(Color(hex: 0x12295C)).frame(height: 196)
            HStack(spacing: 10) {
                ForEach(0..<2, id: \.self) { _ in RoundedRectangle(cornerRadius: Theme.Radius.panel).fill(Color(hex: 0x0D1F48)).frame(height: 78) }
            }
            LoadingRows(rows: 3)
        }
        .modifier(CrossingLight())
        .opacity(isShown ? 1 : 0)
        .task {
            try? await Task.sleep(for: .milliseconds(300))
            withAnimation(.easeOut(duration: 0.2)) { isShown = true }
        }
        .accessibilityElement()
        .accessibilityLabel("Conto le foto")
    }
}
