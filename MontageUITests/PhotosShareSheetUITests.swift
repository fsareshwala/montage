import Foundation
import Photos
import UICompatibility
import XCTest

/// End-to-end UI tests exercising the real iOS Photos Share Sheet to ensure Montage's
/// Share Extension remains visible for multi-video and single-video selections, loads clips
/// cleanly, supports swipe-left removal and drag reordering, and surfaces the single-clip
/// auto-trim warning when enabled.
///
/// Regression guard: iOS `sharingd` hides Share Extensions whose `NSExtensionActivationRule`
/// includes `NSExtensionActivationSupportsAttachmentsWithMinCount` or unsupported `SUBQUERY`
/// predicates when sharing multiple videos from Photos.
@MainActor
final class PhotosShareSheetUITests: XCTestCase {
  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  func testMontageAppearsInPhotosShareSheetAndLoadsSelectedVideos() async throws {
    let photos = try await launchMontageShareSheetWithTwoVideos()

    let mergeTitle = photos.navigationBars["Montage"].firstMatch
    let videoClipsHeader = photos.staticTexts["Video Clips"].firstMatch
    XCTAssertTrue(
      videoClipsHeader.waitForExistence(timeout: 12),
      "Share Extension should finish loading both videos and show the 'Video Clips' list."
    )
    XCTAssertGreaterThanOrEqual(
      videoClipsHeader.frame.minY,
      mergeTitle.frame.maxY - 1,
      "'Video Clips' section header should sit below the navigation bar."
    )

    let swipeFooter = photos.staticTexts["Swipe left on a clip to remove it."].firstMatch
    XCTAssertFalse(
      swipeFooter.exists,
      "Share Extension should not display the swipe-left removal footer."
    )

    let twoClipsSummaryButton = photos.buttons.matching(
      NSPredicate(format: "label CONTAINS '2 clips'")
    ).firstMatch
    let twoClipsSummaryText = photos.staticTexts.matching(
      NSPredicate(format: "label CONTAINS '2 clips'")
    ).firstMatch
    XCTAssertTrue(
      twoClipsSummaryButton.waitForExistence(timeout: 5) || twoClipsSummaryText.exists,
      "Header summary pill button should report '2 clips'."
    )

    let addClipsButton = photos.buttons["Add Clips"].firstMatch
    XCTAssertTrue(
      addClipsButton.waitForExistence(timeout: 3),
      "Section header should expose an always-available 'Add Clips' button."
    )

    let mergeButton = photos.buttons["Merge and Save"].firstMatch
    XCTAssertTrue(
      mergeButton.waitForExistence(timeout: 5),
      "'Merge and Save' button should appear."
    )
    XCTAssertTrue(mergeButton.isEnabled, "'Merge and Save' should be enabled for 2 loaded clips.")

    let mergeOptionsByID = photos.buttons["footer.mergeOptionsButton"].firstMatch
    let mergeOptionsByLabel = photos.buttons.matching(
      NSPredicate(format: "label BEGINSWITH 'Merge Options'")
    ).firstMatch
    let mergeOptionsButton: XCUIElement
    if mergeOptionsByID.waitForExistence(timeout: 5) {
      mergeOptionsButton = mergeOptionsByID
    } else {
      XCTAssertTrue(
        mergeOptionsByLabel.waitForExistence(timeout: 5),
        "Docked 'Merge Options' button should appear beside 'Merge and Save'."
      )
      mergeOptionsButton = mergeOptionsByLabel
    }

    XCTAssertTrue(mergeOptionsButton.isEnabled, "'Merge Options' button should be enabled.")
    XCTAssertLessThanOrEqual(
      abs(mergeOptionsButton.frame.midY - mergeButton.frame.midY),
      12,
      "'Merge Options' button should sit inline beside 'Merge and Save'."
    )
    XCTAssertLessThanOrEqual(
      mergeOptionsButton.frame.maxX,
      mergeButton.frame.minX + 4,
      "'Merge Options' button should sit to the left of 'Merge and Save'."
    )

    let cancelButton = mergeTitle.buttons["Cancel"].firstMatch
    XCTAssertTrue(
      cancelButton.waitForExistence(timeout: 3),
      "'Montage' navigation bar should contain a 'Cancel' button."
    )
    cancelButton.tap()

    XCTAssertTrue(
      mergeTitle.waitForNonExistence(timeout: 8),
      "Tapping Cancel should dismiss the Montage Share Extension."
    )
  }

  func testSwipingLeftRemovesClipsFromShareSheet() async throws {
    configureHostAppAutoTrim(enabled: false, intervalTitle: nil)
    let photos = try await launchMontageShareSheetWithTwoVideos()

    let mergeTitle = photos.navigationBars["Montage"].firstMatch
    let firstClip = photos.otherElements.matching(
      NSPredicate(format: "label BEGINSWITH 'Clip 1,'")
    ).firstMatch
    let firstClipCell = photos.cells.matching(
      NSPredicate(format: "label BEGINSWITH 'Clip 1,'")
    ).firstMatch

    let swipeTarget: XCUIElement
    if firstClip.waitForExistence(timeout: 12) {
      swipeTarget = firstClip
    } else {
      XCTAssertTrue(
        firstClipCell.waitForExistence(timeout: 5),
        "Expected first clip row to appear in the Share Extension list."
      )
      swipeTarget = firstClipCell
    }

    // Swipe left on the first clip to remove it (supporting both full-swipe and button tap).
    swipeLeftToRemove(element: swipeTarget, in: photos)

    let oneClipSummaryButton = photos.buttons.matching(
      NSPredicate(format: "label CONTAINS '1 clip'")
    ).firstMatch
    let oneClipSummaryText = photos.staticTexts.matching(
      NSPredicate(format: "label CONTAINS '1 clip'")
    ).firstMatch
    XCTAssertTrue(
      oneClipSummaryButton.waitForExistence(timeout: 6) || oneClipSummaryText.exists,
      "Swiping left should remove a clip and update the summary pill to '1 clip'."
    )

    let insufficientNotice = photos.otherElements.matching(
      NSPredicate(format: "label CONTAINS 'Select at least 2 videos'")
    ).firstMatch
    let insufficientText = photos.staticTexts.matching(
      NSPredicate(format: "label CONTAINS 'Select at least 2 videos'")
    ).firstMatch
    XCTAssertTrue(
      insufficientNotice.waitForExistence(timeout: 5) || insufficientText.exists,
      "Removing clips below 2 should display the minimum clip count notice."
    )

    let mergeButton = photos.buttons["Merge and Save"].firstMatch
    XCTAssertTrue(mergeButton.waitForExistence(timeout: 3))
    XCTAssertFalse(
      mergeButton.isEnabled,
      "'Merge and Save' should be disabled when only 1 clip remains and Auto-Trim is off."
    )

    // Swipe left on the remaining clip to verify empty state and Close dismissal.
    let remainingTarget: XCUIElement
    if firstClip.waitForExistence(timeout: 3) {
      remainingTarget = firstClip
    } else {
      remainingTarget = firstClipCell
    }

    swipeLeftToRemove(element: remainingTarget, in: photos)

    let emptyTitle = photos.staticTexts["No Clips Remaining"].firstMatch
    XCTAssertTrue(
      emptyTitle.waitForExistence(timeout: 6),
      "Removing the final clip should show the 'No Clips Remaining' empty state."
    )

    let closeButton = photos.buttons.matching(
      NSPredicate(format: "label == 'Close' AND identifier != 'header.closeButton'")
    ).firstMatch
    XCTAssertTrue(
      closeButton.waitForExistence(timeout: 3),
      "Empty state should provide a 'Close' button."
    )
    closeButton.tap()

    XCTAssertTrue(
      mergeTitle.waitForNonExistence(timeout: 8),
      "Tapping Close should dismiss the Montage Share Extension."
    )
  }

  func testDraggingReorderHandleReordersClipsWithoutCrashing() async throws {
    let photos = try await launchMontageShareSheetWithTwoVideos()

    let mergeTitle = photos.navigationBars["Montage"].firstMatch
    let clip1 = photos.otherElements.matching(
      NSPredicate(format: "label BEGINSWITH 'Clip 1,'")
    ).firstMatch
    let clip2 = photos.otherElements.matching(
      NSPredicate(format: "label BEGINSWITH 'Clip 2,'")
    ).firstMatch

    XCTAssertTrue(clip1.waitForExistence(timeout: 12), "Clip 1 should appear.")
    XCTAssertTrue(clip2.waitForExistence(timeout: 5), "Clip 2 should appear.")

    let initialClip1Label = clip1.label
    let initialClip2Label = clip2.label

    // Drag the trailing reorder handle of Clip 1 down past Clip 2.
    let reorderButtons = photos.buttons.matching(
      NSPredicate(format: "label CONTAINS[c] 'Reorder'")
    )
    let startCoordinate: XCUICoordinate
    let endCoordinate: XCUICoordinate
    if reorderButtons.count >= 2 {
      startCoordinate = reorderButtons.element(boundBy: 0).coordinate(
        withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)
      )
      endCoordinate = reorderButtons.element(boundBy: 1).coordinate(
        withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)
      )
    } else {
      // Fall back to the trailing edge of the clip row (where the reorder accessory sits).
      let rowStartX = clip1.frame.maxX + 18
      let row1Y = clip1.frame.midY
      let row2Y = clip2.frame.maxY - 4
      let appOrigin = photos.coordinate(withNormalizedOffset: .zero)
      startCoordinate = appOrigin.withOffset(CGVector(dx: rowStartX, dy: row1Y))
      endCoordinate = appOrigin.withOffset(CGVector(dx: rowStartX, dy: row2Y))
    }

    startCoordinate.press(forDuration: 0.15, thenDragTo: endCoordinate)

    // Verify the Share Extension stays open (does not crash or dismiss).
    XCTAssertTrue(
      mergeTitle.waitForExistence(timeout: 3),
      "Montage Share Extension must remain open after dragging a clip to reorder."
    )
    XCTAssertTrue(clip1.waitForExistence(timeout: 3), "Clip 1 should still exist after reorder.")
    XCTAssertTrue(clip2.waitForExistence(timeout: 3), "Clip 2 should still exist after reorder.")

    // If the two clips had different durations/times, confirm their positions swapped.
    if initialClip1Label.dropFirst(7) != initialClip2Label.dropFirst(7) {
      XCTAssertEqual(
        String(clip1.label.dropFirst(7)),
        String(initialClip2Label.dropFirst(7)),
        "Dragging Clip 1 below Clip 2 should swap their order."
      )
    }

    let cancelButton = mergeTitle.buttons["Cancel"].firstMatch
    XCTAssertTrue(cancelButton.waitForExistence(timeout: 3))
    cancelButton.tap()
    XCTAssertTrue(mergeTitle.waitForNonExistence(timeout: 8))
  }

  func testSharingSingleClipWithAutoTrimShowsWarningAndTrimButton() async throws {
    configureHostAppAutoTrim(enabled: true, intervalTitle: "15 seconds")
    defer {
      configureHostAppAutoTrim(enabled: false, intervalTitle: "30 seconds")
    }

    try await ensureNewestVideoInPhotosLibraryIsTrimmableAtFifteenSeconds()

    let photos = try await launchMontageShareSheet(selectingCount: 1, launchHostAppFirst: false)
    let mergeTitle = photos.navigationBars["Montage"].firstMatch

    let selectedClipHeader = photos.staticTexts["Selected Clip"].firstMatch
    XCTAssertTrue(
      selectedClipHeader.waitForExistence(timeout: 12),
      "Sharing 1 clip should display the 'Selected Clip' section header."
    )

    let oneClipSummaryButton = photos.buttons.matching(
      NSPredicate(format: "label CONTAINS '1 clip' AND label CONTAINS '0:15'")
    ).firstMatch
    let oneClipSummaryText = photos.staticTexts.matching(
      NSPredicate(format: "label CONTAINS '1 clip' AND label CONTAINS '0:15'")
    ).firstMatch
    XCTAssertTrue(
      oneClipSummaryButton.waitForExistence(timeout: 5) || oneClipSummaryText.exists,
      "Summary pill should display '1 clip' and the trimmed 0:15 output duration."
    )

    let trimWarningElement = photos.otherElements.matching(
      NSPredicate(
        format: "label CONTAINS 'Single Clip Trim' AND label CONTAINS 'of extra footage'"
      )
    ).firstMatch
    let trimWarningText = photos.staticTexts.matching(
      NSPredicate(format: "label CONTAINS 'Single Clip Trim'")
    ).firstMatch
    XCTAssertTrue(
      trimWarningElement.waitForExistence(timeout: 5) || trimWarningText.exists,
      "Share Extension should display the 'Single Clip Trim' warning explaining how much extra footage will be trimmed."
    )

    let trimmedClipRow = photos.otherElements.matching(
      NSPredicate(format: "label BEGINSWITH 'Clip 1,' AND label CONTAINS 'trimmed'")
    ).firstMatch
    let trimmedClipCell = photos.cells.matching(
      NSPredicate(format: "label BEGINSWITH 'Clip 1,' AND label CONTAINS 'trimmed'")
    ).firstMatch
    XCTAssertTrue(
      trimmedClipRow.waitForExistence(timeout: 3) || trimmedClipCell.exists,
      "Clip row should display the trimmed duration badge."
    )

    let trimButton = photos.buttons["Trim and Save"].firstMatch
    XCTAssertTrue(
      trimButton.waitForExistence(timeout: 5),
      "'Trim and Save' button should appear for an eligible single clip."
    )
    XCTAssertTrue(
      trimButton.isEnabled,
      "'Trim and Save' should be enabled when 1 clip has extra footage past the trim interval."
    )

    let cancelButton = mergeTitle.buttons["Cancel"].firstMatch
    XCTAssertTrue(cancelButton.waitForExistence(timeout: 3))
    cancelButton.tap()
    XCTAssertTrue(mergeTitle.waitForNonExistence(timeout: 8))
  }

  // MARK: - Share Sheet Helpers

  private func swipeLeftToRemove(element: XCUIElement, in app: XCUIApplication) {
    let start = element.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.5))
    let end = element.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5))
    start.press(forDuration: 0.05, thenDragTo: end)

    let removeButton = app.buttons["Remove"].firstMatch
    if removeButton.waitForExistence(timeout: 1.5) {
      removeButton.tap()
    }
  }

  private func launchMontageShareSheetWithTwoVideos() async throws -> XCUIApplication {
    return try await launchMontageShareSheet(selectingCount: 2, launchHostAppFirst: true)
  }

  private func launchMontageShareSheet(
    selectingCount: Int,
    launchHostAppFirst: Bool
  ) async throws -> XCUIApplication {
    // 1. Launch Montage first when requested so iOS installs and registers the host app and extension.
    if launchHostAppFirst {
      let hostApp = XCUIApplication()
      hostApp.launch()
      XCTAssertTrue(
        hostApp.navigationBars["Montage"].waitForExistence(timeout: 5),
        "Montage host app should launch before opening Photos."
      )
    }

    // 2. Ensure the simulator's Photos library contains enough videos.
    try await ensureAtLeastTwoVideosInPhotosLibrary()

    // 3. Open the system Photos app.
    let photos = XCUIApplication(bundleIdentifier: "com.apple.mobileslideshow")
    photos.terminate()
    photos.launch()

    dismissPhotosOnboardingIfNeeded(in: photos)

    // Ensure we can see the Select button in the Library view.
    let selectButton = photos.buttons["Select"].firstMatch
    if !selectButton.waitForExistence(timeout: 5) {
      let libraryTab = photos.buttons["Library"].firstMatch
      if libraryTab.exists {
        libraryTab.tap()
      }
    }

    XCTAssertTrue(
      selectButton.waitForExistence(timeout: 8),
      "Photos 'Select' button should be visible."
    )
    selectButton.tap()

    // 4. Select the requested number of videos from the Photos grid.
    let videoCells = photos.images.matching(NSPredicate(format: "label BEGINSWITH 'Video,'"))
    let altVideoCells = photos.cells.matching(NSPredicate(format: "label BEGINSWITH 'Video,'"))

    var selectedCount = 0
    let targetQuery: XCUIElementQuery
    if videoCells.firstMatch.waitForExistence(timeout: 4), videoCells.count >= selectingCount {
      targetQuery = videoCells
    } else {
      XCTAssertTrue(
        altVideoCells.firstMatch.waitForExistence(timeout: 5),
        "Expected at least \(selectingCount) video(s) in Photos library."
      )
      targetQuery = altVideoCells
    }

    let totalVideos = targetQuery.count
    XCTAssertGreaterThanOrEqual(
      totalVideos,
      selectingCount,
      "Need at least \(selectingCount) video(s) in Photos to test Share Sheet."
    )

    // Pick the newest videos (at the bottom of the grid, immediately visible).
    let startIndex = totalVideos - selectingCount
    for index in startIndex..<totalVideos {
      let cell = targetQuery.element(boundBy: index)
      if cell.exists {
        cell.tap()
        selectedCount += 1
      }
    }

    XCTAssertEqual(selectedCount, selectingCount, "Should select \(selectingCount) video(s) in Photos.")

    // 5. Open the Share Sheet.
    let shareButton = photos.buttons["Share"].firstMatch
    XCTAssertTrue(shareButton.waitForExistence(timeout: 5), "Photos Share button should exist.")
    shareButton.tap()

    // 6. Verify 'Montage' appears in the Share Sheet (either directly or under 'More').
    let montageInShareSheet = findMontageInShareSheet(in: photos)
    XCTAssertNotNil(
      montageInShareSheet,
      "Montage must appear in the iOS Photos Share Sheet when \(selectingCount) video(s) are selected."
    )

    // 7. Tap 'Montage' and verify the Share Extension UI presents.
    montageInShareSheet?.tap()

    let mergeTitle = photos.navigationBars["Montage"].firstMatch
    XCTAssertTrue(
      mergeTitle.waitForExistence(timeout: 12),
      "Montage Share Extension should present the 'Montage' view."
    )

    return photos
  }

  // MARK: - Host App Settings Helpers

  private func configureHostAppAutoTrim(enabled: Bool, intervalTitle: String?) {
    let hostApp = XCUIApplication()
    hostApp.launch()
    XCTAssertTrue(
      hostApp.navigationBars["Montage"].waitForExistence(timeout: 5),
      "Montage host app should launch to configure Auto-Trim."
    )

    setToggleSwitch(titled: "Auto-Trim to Fixed Intervals", to: enabled, in: hostApp)

    if enabled, let intervalTitle {
      selectPickerOption(intervalTitle, from: "Trim Interval", in: hostApp)
    }
  }

  // MARK: - Share Sheet Lookup Helpers

  private func dismissPhotosOnboardingIfNeeded(in photos: XCUIApplication) {
    let continueButton = photos.buttons["Continue"].firstMatch
    if continueButton.waitForExistence(timeout: 2) {
      continueButton.tap()
    }

    let notNowButton = photos.buttons["Not Now"].firstMatch
    if notNowButton.waitForExistence(timeout: 1) {
      notNowButton.tap()
    }
  }

  /// Searches the iOS Share Sheet apps row (and the 'More' apps list if needed) for 'Montage'.
  private func findMontageInShareSheet(in photos: XCUIApplication) -> XCUIElement? {
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let candidates: [XCUIElement] = [
      photos.cells["Montage"].firstMatch,
      photos.buttons["Montage"].firstMatch,
      photos.staticTexts["Montage"].firstMatch,
      springboard.cells["Montage"].firstMatch,
      springboard.buttons["Montage"].firstMatch,
    ]

    // Wait briefly for the Share Sheet apps row to populate.
    let deadline = Date().addingTimeInterval(6)
    while Date() < deadline {
      for element in candidates where element.exists {
        return element
      }

      RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    }

    // If Montage is further right in the apps row, open 'More' to inspect all Share Extensions.
    let moreCandidates: [XCUIElement] = [
      photos.cells["More"].firstMatch,
      photos.buttons["More"].firstMatch,
      springboard.cells["More"].firstMatch,
      springboard.buttons["More"].firstMatch,
    ]
    if let moreButton = moreCandidates.first(where: { $0.exists }) {
      moreButton.tap()
      let moreDeadline = Date().addingTimeInterval(5)
      while Date() < moreDeadline {
        for element in candidates where element.exists {
          return element
        }

        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
      }
    }

    return nil
  }

  // MARK: - Self-Contained Sample Video Seeding

  /// Ensures the Simulator's Photos library has at least 2 videos so this UI test passes
  /// even on a freshly reset Simulator without manual setup.
  private func ensureAtLeastTwoVideosInPhotosLibrary() async throws {
    let status = await requestPhotoAuthorizationHandlingSystemAlert()
    guard status == .authorized || status == .limited else {
      return
    }

    let existingVideos = PHAsset.fetchAssets(with: .video, options: nil)
    if existingVideos.count >= 2 {
      return
    }

    let needed = 2 - existingVideos.count
    let tempDir = try TestVideoFixtureFactory.makeTempDirectory(named: "MontageUITestFixtures")
    defer { try? FileManager.default.removeItem(at: tempDir) }

    for index in 0..<needed {
      let color: TestVideoFixtureFactory.RGBAColor
      if index % 2 == 0 {
        color = .red
      } else {
        color = .blue
      }

      let videoURL = try await TestVideoFixtureFactory.makeVideo(
        in: tempDir,
        filename: "ui_test_video_\(index)_\(UUID().uuidString).mov",
        color: color
      )
      try await PHPhotoLibrary.shared().performChanges {
        PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: videoURL)
      }
    }
  }

  /// Ensures the newest video in the Simulator's Photos library is ~18s long so selecting the
  /// single newest clip with 15-second Auto-Trim enabled triggers the single-clip trim flow.
  private func ensureNewestVideoInPhotosLibraryIsTrimmableAtFifteenSeconds() async throws {
    let status = await requestPhotoAuthorizationHandlingSystemAlert()
    XCTAssertTrue(
      status == .authorized || status == .limited,
      "UI test runner needs Photo Library access to seed an 18-second video (status: \(status.rawValue))."
    )

    let options = PHFetchOptions()
    options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
    options.fetchLimit = 1
    if let newest = PHAsset.fetchAssets(with: .video, options: options).firstObject,
      newest.duration >= 17.5,
      newest.duration < 29.5
    {
      return
    }

    let tempDir = try TestVideoFixtureFactory.makeTempDirectory(named: "MontageUITestFixtures")
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let now = Date()
    let videoURL = try await TestVideoFixtureFactory.makeVideo(
      in: tempDir,
      filename: "ui_test_single_trim_\(UUID().uuidString).mov",
      size: CGSize(width: 96, height: 64),
      duration: 18.0,
      fps: 10,
      color: .green,
      includeAudio: true,
      creationDate: now
    )
    try await PHPhotoLibrary.shared().performChanges {
      let request = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: videoURL)
      request?.creationDate = now
    }
  }

  private func requestPhotoAuthorizationHandlingSystemAlert() async -> PHAuthorizationStatus {
    let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    if current != .notDetermined {
      return current
    }

    let authTask = Task.detached {
      await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let deadline = Date().addingTimeInterval(6)
    while Date() < deadline {
      if PHPhotoLibrary.authorizationStatus(for: .readWrite) != .notDetermined {
        break
      }

      let allowFull = springboard.buttons["Allow Full Access"].firstMatch
      if allowFull.exists {
        allowFull.tap()
        break
      }

      let allowAll = springboard.buttons["Allow Access to All Photos"].firstMatch
      if allowAll.exists {
        allowAll.tap()
        break
      }

      try? await TaskSleepCompatibility.shared.sleep(milliseconds: 200)
    }

    return await authTask.value
  }
}
