import SwiftUI

@main struct MontageApp: App {
  var body: some Scene {
    WindowGroup {
      ContentView()
        .task {
          guard !AppSettings.isRunningInPreviews else {
            return
          }

          await Task.detached(priority: .utility) {
            VideoMergeEngine.cleanupStaleTemporaryFiles()
          }.value
        }
    }
  }
}
