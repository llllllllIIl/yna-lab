import SwiftUI

/// The page of iOS to send something to another app.
struct SharePage: UIViewControllerRepresentable {
    let file: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [file], applicationActivities: nil) }
    func updateUIViewController(_ page: UIActivityViewController, context: Context) {}
}
