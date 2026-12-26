import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// SwiftUI wrapper around `UIDocumentPickerViewController` for selecting a single audio file
/// from Files to use as a per-merge background music bed.
struct AudioFilePickerView: UIViewControllerRepresentable {
  let onComplete: (URL?) -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(onComplete: onComplete)
  }

  func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.audio], asCopy: true)
    picker.allowsMultipleSelection = false
    picker.delegate = context.coordinator
    return picker
  }

  func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

  final class Coordinator: NSObject, UIDocumentPickerDelegate {
    private let onComplete: (URL?) -> Void
    private var hasCompleted = false

    init(onComplete: @escaping (URL?) -> Void) {
      self.onComplete = onComplete
    }

    func documentPicker(
      _ controller: UIDocumentPickerViewController,
      didPickDocumentsAt urls: [URL]
    ) {
      guard !hasCompleted else {
        return
      }

      hasCompleted = true
      onComplete(urls.first)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
      guard !hasCompleted else {
        return
      }

      hasCompleted = true
      onComplete(nil)
    }
  }
}
