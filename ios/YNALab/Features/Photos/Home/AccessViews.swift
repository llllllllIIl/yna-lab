import PhotosUI
import SwiftUI

/// The app cannot see the photos yet, or was told not to.
struct AccessNote: View {
    @Environment(PhotosModel.self) private var photos
    @Environment(\.openURL) private var openURL

    var body: some View {
        if photos.access == .notAsked {
            EmptyNote(glyph: .photos, title: "Riordina le tue foto",
                      text: "Scorri a sinistra quelle da eliminare, a destra quelle da tenere. Nessuna foto lascia il telefono.",
                      key: "Fammi vedere le foto") { Task { await photos.askAccess() } }
        } else {
            EmptyNote(glyph: .lock, title: "Non posso vedere le foto",
                      text: "Dai il permesso nelle Impostazioni, nessuna foto lascia il telefono.",
                      key: "Apri Impostazioni", action: openSettings)
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }
}

/// The user chose only some photos: said plainly, with the two ways to change it.
struct LimitedPanel: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Vedi solo le foto che hai scelto").type(.key).foregroundStyle(Theme.text)
            HStack(spacing: 8) {
                Button(action: chooseMore) { small("Scegli altre") }.buttonStyle(.key(.normal, height: 44))
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: { small("Consenti tutte") }
                    .buttonStyle(.key(.normal, height: 44))
            }
        }
        .panel(padding: 12)
    }

    private func small(_ title: String) -> some View {
        Text(title).type(.key).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 8).frame(maxWidth: .infinity)
    }

    private func chooseMore() {
        let scene = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        guard var page = scene?.keyWindow?.rootViewController else { return }
        while let next = page.presentedViewController { page = next }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: page)
    }
}
