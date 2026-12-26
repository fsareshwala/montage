import Photos
import PhotosUI
import SwiftUI

/// Native out-of-process Photos video picker presented inside the Share Sheet
/// when the user adds extra footage to avoid heavy Auto-Trim clipping.
struct VideoLibraryPickerView: UIViewControllerRepresentable {
  let selectionLimit: Int
  let onComplete: ([PHPickerResult]) -> Void

  init(
    selectionLimit: Int,
    onComplete: @escaping ([PHPickerResult]) -> Void
  ) {
    self.selectionLimit = selectionLimit
    self.onComplete = onComplete
  }

  static func makePickerFilter() -> PHPickerFilter {
    return .any(of: [.videos, .livePhotos, .images])
  }

  func makeCoordinator() -> Coordinator {
    Coordinator(onComplete: onComplete)
  }

  func makeUIViewController(context: Context) -> PHPickerViewController {
    var configuration = PHPickerConfiguration(photoLibrary: .shared())
    configuration.filter = Self.makePickerFilter()
    configuration.selectionLimit = max(1, selectionLimit)
    configuration.selection = .ordered
    configuration.preferredAssetRepresentationMode = .current

    let picker = PHPickerViewController(configuration: configuration)
    picker.delegate = context.coordinator
    return picker
  }

  func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

  final class Coordinator: NSObject, PHPickerViewControllerDelegate {
    private let onComplete: ([PHPickerResult]) -> Void

    init(onComplete: @escaping ([PHPickerResult]) -> Void) {
      self.onComplete = onComplete
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
      onComplete(results)
    }
  }
}
