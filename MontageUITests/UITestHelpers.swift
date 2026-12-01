import Foundation
import XCTest

/// Shared UI interaction helpers for navigating host app settings controls across UI test suites.
@MainActor
extension XCTestCase {
  func pickerButton(titled title: String, in app: XCUIApplication) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
  }

  func toggleSwitch(titled title: String, in app: XCUIApplication) -> XCUIElement {
    app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
  }

  func scrollIntoView(_ element: XCUIElement, in app: XCUIApplication) {
    let startDown = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
    let endDown = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
    for _ in 0..<8 where !element.exists || !element.isHittable {
      startDown.press(forDuration: 0.05, thenDragTo: endDown)
    }

    if !element.exists || !element.isHittable {
      let startUp = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
      let endUp = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
      for _ in 0..<8 where !element.exists || !element.isHittable {
        startUp.press(forDuration: 0.05, thenDragTo: endUp)
      }
    }
  }

  func setToggleSwitch(
    titled title: String,
    to isOn: Bool,
    in app: XCUIApplication,
    file: StaticString = #filePath,
    line: UInt = #line
  ) {
    let switchElement = toggleSwitch(titled: title, in: app)
    scrollIntoView(switchElement, in: app)
    XCTAssertTrue(
      switchElement.waitForExistence(timeout: 3),
      "'\(title)' toggle switch should exist.",
      file: file,
      line: line
    )

    let currentValue = (switchElement.value as? String) == "1"
    if currentValue != isOn {
      if switchElement.switches.firstMatch.exists {
        switchElement.switches.firstMatch.tap()
      } else {
        switchElement.tap()
      }
    }
  }

  func selectPickerOption(
    _ option: String,
    from pickerTitle: String,
    in app: XCUIApplication,
    file: StaticString = #filePath,
    line: UInt = #line
  ) {
    let picker = pickerButton(titled: pickerTitle, in: app)
    scrollIntoView(picker, in: app)
    XCTAssertTrue(
      picker.waitForExistence(timeout: 3),
      "\(pickerTitle) picker should exist.",
      file: file,
      line: line
    )

    if picker.label.contains(option) {
      return
    }

    picker.tap()

    let optionButton = app.buttons[option].firstMatch
    XCTAssertTrue(
      optionButton.waitForExistence(timeout: 3),
      "Option '\(option)' should appear in \(pickerTitle) picker.",
      file: file,
      line: line
    )
    optionButton.tap()
  }
}
