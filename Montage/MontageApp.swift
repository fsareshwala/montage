import SwiftUI

@main struct MontageApp: App {
  var body: some Scene {
    WindowGroup {
      ContentView()
        .task {
          guard !AppSettings.isRunningInPreviews, !AppSettings.isRunningInTests else {
            return
          }

          await Task.detached(priority: .utility) {
            VideoMergeEngine.cleanupStaleTemporaryFiles()
            if !PresetEditorViewModel.hasActiveDraftSession {
              AppSettings.pruneUnreferencedSharedPresetAudio()
            }
          }.value
        }
    }
  }
}
