import Foundation
import XCTest

@MainActor
final class HostAppUITests: XCTestCase {
  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  func testHostAppLaunchesAndNavigatesToPrivacyPolicy() {
    let app = XCUIApplication()
    app.launch()

    XCTAssertTrue(
      app.navigationBars["Montage"].waitForExistence(timeout: 5),
      "Host app should display the 'Montage' navigation bar."
    )

    let selectVideosButton = app.buttons["Select Videos to Merge"].firstMatch
    XCTAssertTrue(
      selectVideosButton.waitForExistence(timeout: 3),
      "Host app should display the primary 'Select Videos to Merge' button."
    )

    let privacyRow = app.buttons["Privacy Policy"].firstMatch
    scrollIntoView(privacyRow, in: app)
    XCTAssertTrue(
      privacyRow.waitForExistence(timeout: 3),
      "'Privacy Policy' row should be visible in About section."
    )

    let rateAppRow = app.buttons["Rate on the App Store"].firstMatch
    scrollIntoView(rateAppRow, in: app)
    XCTAssertTrue(
      rateAppRow.waitForExistence(timeout: 3),
      "'Rate on the App Store' row should be visible in About section."
    )

    privacyRow.tap()
    XCTAssertTrue(
      app.navigationBars["Privacy Policy"].waitForExistence(timeout: 5),
      "Tapping Privacy Policy should navigate to the Privacy Policy screen."
    )

    app.navigationBars.buttons.firstMatch.tap()
    XCTAssertTrue(
      app.navigationBars["Montage"].waitForExistence(timeout: 5),
      "Tapping back should return to the 'Montage' navigation bar."
    )
  }

  func testTransitionAndAutoTrimControlsToggleAndPersistAcrossRelaunch() {
    let app = XCUIApplication()
    app.launch()
    XCTAssertTrue(app.navigationBars["Montage"].waitForExistence(timeout: 5))

    // Open Default Clip Order picker and select Chronological
    selectPickerOption("Chronological", from: "Default Clip Order", in: app)

    // Open Transition Style picker and select Cross Dissolve
    selectPickerOption("Cross Dissolve", from: "Transition Style", in: app)
    XCTAssertFalse(
      pickerButton(titled: "Transition Duration", in: app).exists,
      "Transition Duration picker should not exist; transitions are always 0.5 seconds."
    )

    // Scroll to Auto-Trim toggle and turn it ON
    setToggleSwitch(titled: "Auto-Trim to Fixed Intervals", to: true, in: app)

    let trimIntervalPicker = pickerButton(titled: "Trim Interval", in: app)
    scrollIntoView(trimIntervalPicker, in: app)
    XCTAssertTrue(
      trimIntervalPicker.waitForExistence(timeout: 3),
      "Trim Interval picker should appear when Auto-Trim is enabled."
    )

    // Relaunch app and verify settings persisted via shared App Group UserDefaults
    app.terminate()
    app.launch()
    XCTAssertTrue(app.navigationBars["Montage"].waitForExistence(timeout: 5))

    let persistedClipOrderPicker = pickerButton(titled: "Default Clip Order", in: app)
    scrollIntoView(persistedClipOrderPicker, in: app)
    XCTAssertTrue(persistedClipOrderPicker.waitForExistence(timeout: 3))
    XCTAssertTrue(
      persistedClipOrderPicker.label.contains("Chronological"),
      "Default Clip Order should persist as Chronological after relaunch, got: \(persistedClipOrderPicker.label)"
    )

    let persistedTransitionPicker = pickerButton(titled: "Transition Style", in: app)
    scrollIntoView(persistedTransitionPicker, in: app)
    XCTAssertTrue(persistedTransitionPicker.waitForExistence(timeout: 3))
    XCTAssertTrue(
      persistedTransitionPicker.label.contains("Cross Dissolve"),
      "Transition Style should persist as Cross Dissolve after relaunch, got: \(persistedTransitionPicker.label)"
    )

    // Restore clean defaults (Selection Order + None + Auto-Trim OFF)
    selectPickerOption("Selection Order", from: "Default Clip Order", in: app)
    selectPickerOption("None", from: "Transition Style", in: app)
    setToggleSwitch(titled: "Auto-Trim to Fixed Intervals", to: false, in: app)
  }
}
