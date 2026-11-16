import SwiftUI
import UIKit

/// The iOS share sheet for an export file (Req 9.6). `UIActivityViewController`
/// rather than `ShareLink`, because only it says when the sheet is done, and
/// the temporary file must be deleted then, whether it was shared or not.
struct SettingsShareSheet: UIViewControllerRepresentable {
    let url: URL
    /// Called once, when the user has shared the file or cancelled.
    let onComplete: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            onComplete()
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
