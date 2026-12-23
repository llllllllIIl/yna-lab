import SwiftUI

/// What was thrown to the left. Everything here is still in the library: a touch keeps a photo, the red key asks iOS to delete the others.
struct BinView: View {
    let back: () -> Void
    @Environment(PhotosModel.self) private var photos
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Touched to be kept. They leave the bin when the page is closed, so that a wrong touch can be taken back.
    @State private var kept: Set<String> = []

    init(back: @escaping () -> Void) { self.back = back }

    var body: some View {
        let all = photos.bin
        let going = all.filter { !kept.contains($0.id) }
        VStack(spacing: 0) {
            header(all, going)
            if all.isEmpty {
                Spacer(minLength: 0)
                if photos.phase == .ready {
                    EmptyNote(glyph: .trash, title: "Il cestino è vuoto", text: "Quello che scorri a sinistra finisce qui.", key: "Torna alle foto", isMain: false, action: leave)
                } else {
                    LoadingRows(rows: 4).padding(.horizontal, Theme.margin)
                }
                Spacer(minLength: 0)
                Spacer(minLength: 0)
            } else {
                content(all, going)
            }
        }
        .onDisappear(perform: letGo)
        .task {
            photos.open()
            guard LaunchOptions.step == "kept" || LaunchOptions.step == "empty" else { return }
            await photos.opened()
            try? await Task.sleep(for: .milliseconds(600))
            if LaunchOptions.step == "kept" { kept = Set(photos.bin.filter { !$0.isVideo }.dropFirst(3).prefix(1).map(\.id)) }
            if LaunchOptions.step == "empty" { _ = await photos.empty(photos.bin) }
        }
    }

    private func header(_ all: [PhotoItem], _ going: [PhotoItem]) -> some View {
        PageHeader("Cestino", subtitle: all.isEmpty || typeSize.isAccessibilitySize ? nil : "Tocca quello che vuoi tenere", back: leave) {
            if !all.isEmpty {
                Button {
                    Haptics.selection()
                    withAnimation(.easeOut(duration: 0.2)) { kept = going.isEmpty ? [] : Set(all.map(\.id)) }
                } label: {
                    Text(going.isEmpty ? "Ripensaci" : "Tieni tutto").type(.key).lineLimit(1).padding(.horizontal, 12)
                }
                .buttonStyle(KeyStyle(height: 44, radius: Theme.Radius.icon))
                .disabled(photos.isEmptying)
            }
        }
    }

    private func content(_ all: [PhotoItem], _ going: [PhotoItem]) -> some View {
        let everything = BinSummary(all, sizes: photos.sizes)
        let summary = BinSummary(going, sizes: photos.sizes)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // With large letters it does not fit beside the key.
                if typeSize.isAccessibilitySize { Text("Tocca quello che vuoi tenere").type(.secondary).foregroundStyle(Theme.text2) }
                BinTotal(summary: summary, sizes: photos.sizes)
                if !everything.videos.isEmpty {
                    title("Video", everything.videoBytes).padding(.top, 24)
                    grid(everything.videos, columns: typeSize.isAccessibilitySize ? 2 : 3, height: 92)
                }
                if !everything.photos.isEmpty {
                    title("Foto", everything.photoBytes).padding(.top, everything.videos.isEmpty ? 24 : 18)
                    grid(everything.photos, columns: typeSize.isAccessibilitySize ? 3 : 4, height: nil)
                }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.top, 10)
            .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) { foot(going) }
    }

    private func title(_ name: String, _ bytes: Int64) -> some View {
        Text(bytes > 0 ? "\(name), \(PhotoText.size(bytes, fine: true))" : name).type(.strong).foregroundStyle(Theme.text)
            .padding(.bottom, 10)
            .accessibilityAddTraits(.isHeader)
    }

    private func grid(_ items: [PhotoItem], columns: Int, height: CGFloat?) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
            ForEach(items) { item in
                BinTile(item: item, bytes: photos.sizes[item.id], isKept: kept.contains(item.id), height: height) { toggle(item.id) }
                    .disabled(photos.isEmptying)
            }
        }
    }

    private func foot(_ going: [PhotoItem]) -> some View {
        VStack(spacing: 10) {
            Text(going.isEmpty ? "Tornano tutte tra le foto tenute" : "Restano 30 giorni in «Eliminati di recente»")
                .type(.secondary).foregroundStyle(Theme.text2)
                .multilineTextAlignment(.center)
            if going.isEmpty {
                Button(action: leave) { KeyLabel("Fatto", .check) }.buttonStyle(.key(.lit, height: 54))
            } else {
                Button { empty(going) } label: { KeyLabel("Elimina \(PhotoText.items(going.count))", .trash).contentTransition(.numericText()) }
                    .buttonStyle(.key(.red, height: 54, busy: photos.isEmptying))
                    .accessibilityIdentifier("empty-bin")
            }
        }
        .padding(.horizontal, Theme.margin)
        .padding(.top, 44)
        .modifier(BottomRoom())
        .frame(maxWidth: .infinity)
        .background {
            VStack(spacing: 0) {
                LinearGradient(colors: [Color(hex: 0x020614, opacity: 0), Color(hex: 0x020614)], startPoint: .top, endPoint: .bottom).frame(height: 40)
                Color(hex: 0x020614)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    private func toggle(_ id: String) {
        Haptics.selection()
        withAnimation(.easeOut(duration: 0.2)) {
            if kept.remove(id) == nil { kept.insert(id) }
        }
    }

    private func empty(_ items: [PhotoItem]) {
        Task {
            guard await photos.empty(items) else { return }
            letGo()
        }
    }

    private func leave() {
        letGo()
        back()
    }

    /// The ones to keep go back among the kept ones.
    private func letGo() {
        guard !kept.isEmpty else { return }
        let ids = photos.bin.map(\.id).filter(kept.contains)
        kept = []
        photos.keep(ids)
    }
}

/// On the iPhones without a free area at the bottom the last key does not touch the edge.
private struct BottomRoom: ViewModifier {
    @State private var needsRoom = false

    func body(content: Content) -> some View {
        content
            .padding(.bottom, needsRoom ? 16 : 0)
            .onGeometryChange(for: Bool.self) { $0.safeAreaInsets.bottom < 1 } action: { needsRoom = $0 }
    }
}

/// How much space would be freed, and what takes it.
private struct BinTotal: View {
    let summary: BinSummary
    let sizes: [String: Int64]

    var body: some View {
        let parts = PhotoText.sizeParts(summary.bytes, fine: true)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text(parts.number).type(.numeral(64)).foregroundStyle(Theme.text).contentTransition(.numericText())
                Text("\(parts.unit) da liberare").fontWeight(.medium).type(.numeral(24)).foregroundStyle(Theme.text2)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            bar.padding(.top, 10)
            Text(note).type(.secondary).foregroundStyle(Theme.text2).padding(.top, 8).contentTransition(.numericText())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(PhotoText.spoken(summary.bytes)) da liberare. \(note)")
    }

    private var note: String {
        if summary.count == 0 { return "Non elimino nulla" }
        if summary.isPartial { return "Sto ancora misurando, potrebbe essere di più" }
        return summary.share ?? PhotoText.items(summary.count)
    }

    private var bar: some View {
        GeometryReader { space in
            let pieces = summary.videos.map { sizes[$0.id] ?? 0 } + (summary.photos.isEmpty ? [] : [summary.photoBytes])
            let widths = BinSummary.widths(pieces, in: space.size.width)
            ZStack(alignment: .leading) {
                if summary.bytes == 0 { RoundedRectangle(cornerRadius: 3).fill(Theme.hairline) }
                HStack(spacing: 3) {
                    ForEach(Array(widths.enumerated()), id: \.offset) { place, width in
                        RoundedRectangle(cornerRadius: 3).fill(color(place)).frame(width: width)
                    }
                }
            }
        }
        .frame(height: 12)
        .clipped()
    }

    private func color(_ place: Int) -> Color {
        guard place < summary.videos.count else { return Color(hex: 0x5C7CC0) }
        return [Theme.red, Color(hex: 0xE02C5B), Color(hex: 0xB9234C)][place % 3]
    }
}

/// One photo of the bin. A touch keeps it, another one throws it away again; held, it is seen larger.
private struct BinTile: View {
    let item: PhotoItem
    let bytes: Int64?
    let isKept: Bool
    /// nil: as high as it is wide.
    let height: CGFloat?
    let touched: () -> Void
    @Environment(PhotosModel.self) private var photos

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Button(action: touched) {
            room
                .overlay { GeometryReader { space in PhotoThumb(id: item.id, size: space.size) } }
                .overlay(alignment: .bottomLeading) {
                    if isKept { Tag("Tieni", .check, isLit: true).padding(5) } else if let bytes { Tag(PhotoText.size(bytes)).padding(5) }
                }
                .overlay(alignment: .topTrailing) { if item.isVideo { Tag(PhotoText.length(item.duration)).padding(5) } }
                .clipShape(shape)
                .overlay {
                    if isKept { shape.inset(by: -1).stroke(Color(hex: 0x8FD8FF), lineWidth: 2) } else { shape.strokeBorder(Color(hex: 0x96BEFF, opacity: 0.18), lineWidth: 1) }
                }
                .glow(opacity: isKept ? 0.5 : 0)
                .contentShape(shape)
        }
        .buttonStyle(PressedPicture())
        .contextMenu {
            Button(isKept ? "Rimettila nel cestino" : "Tienila", action: touched)
        } preview: {
            BinPreview(item: item).environment(photos)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([item.isVideo ? "Video di \(PhotoText.length(item.duration))" : "Foto", PhotoText.day(item.date), bytes.map { PhotoText.spoken($0) }].compactMap(\.self).joined(separator: ", "))
        .accessibilityValue(isKept ? "Da tenere" : "Da eliminare")
        .accessibilityAddTraits(isKept ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("bin-tile")
    }

    @ViewBuilder
    private var room: some View {
        if let height { Color.clear.frame(height: height) } else { Color.clear.aspectRatio(1, contentMode: .fit) }
    }
}

/// The whole photo, as large as the preview of iOS allows.
private struct BinPreview: View {
    let item: PhotoItem
    @Environment(PhotosModel.self) private var photos

    var body: some View {
        let size = CardLayout.whole(item.pixels, in: CGSize(width: 340, height: 520))
        PhotoThumb(id: item.id, size: size)
    }
}
