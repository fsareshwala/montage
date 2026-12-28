import CoreGraphics
import CoreMedia
import Foundation
import Testing
import UIKit

@testable import Montage

@Suite("MergeConfiguration, ClipItem, and Formatting")
struct MergeConfigurationAndClipTests {

  // MARK: - MergeConfiguration.effectiveTransitionDuration

  @Test("Effective transition duration is zero for instant cut")
  func effectiveTransitionDurationZeroCases() {
    let noneConfig = MergeConfiguration(transitionStyle: .none)
    #expect(noneConfig.effectiveTransitionDuration(between: 5.0, and: 5.0) == 0)
  }

  @Test(
    "Effective transition duration uses 0.5s for normal clips and clamps to 45% for short clips"
  )
  func effectiveTransitionDurationClamping() {
    let config = MergeConfiguration(transitionStyle: .crossDissolve)

    // Both clips plenty long -> fixed 0.5s
    #expect(abs(config.effectiveTransitionDuration(between: 5.0, and: 8.0) - 0.5) < 0.0001)

    // First clip 1.0s -> clamped to 0.45s
    #expect(abs(config.effectiveTransitionDuration(between: 1.0, and: 5.0) - 0.45) < 0.0001)

    // Second clip 0.4s -> clamped to 0.18s
    #expect(abs(config.effectiveTransitionDuration(between: 5.0, and: 0.4) - 0.18) < 0.0001)

    // Zero-length clip -> 0
    #expect(config.effectiveTransitionDuration(between: 0.0, and: 4.0) == 0)
  }

  // MARK: - MergeConfiguration.estimatedOutputDuration

  @Test("Estimated output duration handles empty, single clip, and instant cut")
  func estimatedOutputDurationBasic() {
    let config = MergeConfiguration()

    #expect(config.estimatedOutputDuration(for: []) == 0)
    #expect(config.estimatedOutputDuration(for: [4.5]) == 4.5)
    #expect(config.estimatedOutputDuration(for: [3.0, 4.5, 2.5]) == 10.0)
  }

  @Test("Estimated output duration subtracts transition overlaps across multiple boundaries")
  func estimatedOutputDurationWithTransitions() {
    let config = MergeConfiguration(transitionStyle: .slide)

    // Single clip has no boundary overlap.
    #expect(config.estimatedOutputDuration(for: [3.0]) == 3.0)

    // 2 normal clips: 4 + 6 - 0.5 = 9.5
    #expect(abs(config.estimatedOutputDuration(for: [4.0, 6.0]) - 9.5) < 0.0001)

    // 3 clips where middle clip is 1.0s: each boundary clamps to 0.45s -> (4 + 1 + 5) - 0.45 - 0.45 = 9.1
    #expect(abs(config.estimatedOutputDuration(for: [4.0, 1.0, 5.0]) - 9.1) < 0.0001)
  }

  @Test("Auto-trim floors durations at or above the interval and leaves shorter videos untouched")
  func estimatedOutputDurationAutoTrim() {
    let trim5 = MergeConfiguration(autoTrimEnabled: true, autoTrimInterval: .fiveSeconds)
    #expect(trim5.estimatedOutputDuration(for: [2, 2]) == 4)
    #expect(trim5.estimatedOutputDuration(for: [2, 3]) == 5)
    #expect(trim5.estimatedOutputDuration(for: [4, 4]) == 5)
    #expect(trim5.estimatedOutputDuration(for: [6, 7]) == 10)

    let trim15 = MergeConfiguration(autoTrimEnabled: true, autoTrimInterval: .fifteenSeconds)
    #expect(trim15.estimatedOutputDuration(for: [7, 7]) == 14)
    #expect(trim15.estimatedOutputDuration(for: [7, 8]) == 15)
    #expect(trim15.estimatedOutputDuration(for: [10, 14]) == 15)
    #expect(trim15.estimatedOutputDuration(for: [20, 27]) == 45)

    let trim30 = MergeConfiguration(autoTrimEnabled: true, autoTrimInterval: .thirtySeconds)
    #expect(trim30.estimatedOutputDuration(for: [10, 14]) == 24)
    #expect(trim30.estimatedOutputDuration(for: [15, 15]) == 30)
    #expect(trim30.estimatedOutputDuration(for: [20, 27.5]) == 30)
    #expect(trim30.estimatedOutputDuration(for: [50, 45]) == 90)
  }

  @Test("Auto-trim applies after subtracting transition overlap")
  func estimatedOutputDurationTransitionsThenAutoTrim() throws {
    let config = MergeConfiguration(
      transitionStyle: .crossDissolve,
      autoTrimEnabled: true,
      autoTrimInterval: .thirtySeconds
    )

    // 16 + 15 - 0.5 = 30.5 -> trimmed to 30.0
    #expect(abs(config.estimatedOutputDuration(for: [16.0, 15.0]) - 30.0) < 0.0001)

    // 15 + 15.2 - 0.5 = 29.7 -> under 30s, untouched
    #expect(abs(config.estimatedOutputDuration(for: [15.0, 15.2]) - 29.7) < 0.0001)

    // Sub-10ms 600 Hz quantization just below an interval multiple (165029/30000 + 149999/30000
    // with 0.5s dissolve -> 5999/600 = 9.9983s on a 5s interval) stays at ~10.0s without cliff-
    // dropping 5 seconds, while 20 clips whose cumulative 600 Hz truncation falls below
    // 30.0 - autoTrimTolerance (29.9833s) match VideoMergeEngine's 15s floor and trigger warnings.
    let trim5Dissolve = MergeConfiguration(
      transitionStyle: .crossDissolve,
      autoTrimEnabled: true,
      autoTrimInterval: .fiveSeconds
    )
    let nearTenClipA = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/near_ten_a.mov"),
      duration: 165_029.0 / 30_000.0,
      mediaDuration: CMTime(value: 165_029, timescale: 30_000),
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let nearTenClipB = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/near_ten_b.mov"),
      duration: 149_999.0 / 30_000.0,
      mediaDuration: CMTime(value: 149_999, timescale: 30_000),
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let nearTenEstimate = trim5Dissolve.estimatedOutputDuration(
      forMediaDurations: [nearTenClipA.mediaDuration, nearTenClipB.mediaDuration]
    )
    #expect(abs(nearTenEstimate - (5_999.0 / 600.0)) < 0.0001)
    #expect(ClipTrimImpact.impacts(for: [nearTenClipA, nearTenClipB], configuration: trim5Dissolve).isEmpty)
    #expect(ClipTrimAudit(clips: [nearTenClipA, nearTenClipB], configuration: trim5Dissolve) == nil)

    let trim15Dissolve = MergeConfiguration(
      transitionStyle: .crossDissolve,
      autoTrimEnabled: true,
      autoTrimInterval: .fifteenSeconds
    )
    var cumulativeClips: [ClipItem] = []
    for index in 0..<20 {
      let ticks: CMTimeValue
      if index < 10 {
        ticks = 59_249
      } else {
        ticks = 59_299
      }

      let cmDuration = CMTime(value: ticks, timescale: 30_000)
      cumulativeClips.append(
        ClipItem(
          fileURL: URL(fileURLWithPath: "/tmp/cum_\(index).mov"),
          duration: cmDuration.seconds,
          mediaDuration: cmDuration,
          naturalSize: CGSize(width: 1080, height: 1920)
        )
      )
    }

    // Unquantized seconds sum to 30.016s, whereas 600 Hz .roundTowardZero sums to 29.9833s (< 29.99s).
    let quantizedEstimate = trim15Dissolve.estimatedOutputDuration(
      forMediaDurations: cumulativeClips.map(\.mediaDuration)
    )
    #expect(abs(quantizedEstimate - 15.0) < 0.0001)
    let cumulativeAudit = try #require(
      ClipTrimAudit(clips: cumulativeClips, configuration: trim15Dissolve)
    )
    #expect(cumulativeAudit.targetDuration == 15.0)
    #expect(cumulativeAudit.heavilyTrimmedClips.isEmpty == false)
  }

  @Test("SingleClipTrimPlan and canProcess validate single-clip auto-trim eligibility")
  func singleClipTrimPlanAndCanProcess() throws {
    let disabledConfig = MergeConfiguration(autoTrimEnabled: false, autoTrimInterval: .thirtySeconds)
    #expect(disabledConfig.singleClipTrimPlan(for: 45.0) == nil)
    #expect(disabledConfig.canProcess(clipDurations: []) == false)
    #expect(disabledConfig.canProcess(clipDurations: [45.0]) == false)
    #expect(disabledConfig.canProcess(clipDurations: [10.0, 12.0]) == true)

    let trim30 = MergeConfiguration(autoTrimEnabled: true, autoTrimInterval: .thirtySeconds)
    #expect(trim30.singleClipTrimPlan(for: 18.0) == nil)
    #expect(trim30.canProcess(clipDurations: [18.0]) == false)

    #expect(trim30.singleClipTrimPlan(for: 30.0) == nil)
    #expect(trim30.singleClipTrimPlan(for: 30.005) == nil)
    #expect(trim30.canProcess(clipDurations: [30.0]) == false)

    let subSecondPlan = try #require(trim30.singleClipTrimPlan(for: 30.2))
    #expect(subSecondPlan.targetDuration == 30.0)
    #expect(abs(subSecondPlan.trimmedDuration - 0.2) < 0.0001)
    #expect(subSecondPlan.formattedTrimmedDuration == "< 0:01")
    #expect(subSecondPlan.warningTitle == "Single Clip Trim")
    #expect(
      subSecondPlan.warningMessage
        == "Only 1 clip is selected. Montage will trim off < 0:01 of extra footage past the last 30-second interval to 0:30."
    )
    expectValidUserFacingCopy(subSecondPlan.warningMessage)
    #expect(trim30.canProcess(clipDurations: [30.2]) == true)

    let shortenedPlan = try #require(trim30.singleClipTrimPlan(for: 72.0))
    #expect(shortenedPlan.targetDuration == 60.0)
    #expect(shortenedPlan.trimmedDuration == 12.0)
    #expect(shortenedPlan.formattedTrimmedDuration == "0:12")
    #expect(
      shortenedPlan.warningMessage
        == "Only 1 clip is selected. Montage will trim off 0:12 of extra footage past the last 30-second interval, shortening this clip from 1:12 to 1:00."
    )
    expectValidUserFacingCopy(shortenedPlan.warningMessage)

    let trim5 = MergeConfiguration(autoTrimEnabled: true, autoTrimInterval: .fiveSeconds)
    let fivePlan = try #require(trim5.singleClipTrimPlan(for: 8.0))
    #expect(fivePlan.targetDuration == 5.0)
    #expect(fivePlan.formattedTrimmedDuration == "0:03")
    #expect(fivePlan.warningMessage.contains("0:03"))
    #expect(fivePlan.warningMessage.contains("5-second"))
    #expect(fivePlan.warningMessage.contains("0:08"))
    #expect(fivePlan.warningMessage.contains("0:05"))
    expectValidUserFacingCopy(fivePlan.warningMessage)

    let trim15 = MergeConfiguration(autoTrimEnabled: true, autoTrimInterval: .fifteenSeconds)
    let fifteenPlan = try #require(trim15.singleClipTrimPlan(for: 18.0))
    #expect(fifteenPlan.targetDuration == 15.0)
    #expect(fifteenPlan.formattedTrimmedDuration == "0:03")
    #expect(fifteenPlan.warningMessage.contains("0:03"))
    #expect(fifteenPlan.warningMessage.contains("15-second"))
    #expect(fifteenPlan.warningMessage.contains("0:18"))
    #expect(fifteenPlan.warningMessage.contains("0:15"))
  }

  // MARK: - DurationFormatter

  @Test(
    "DurationFormatter formats seconds, minutes, hours, and edge cases consistently",
    arguments: [
      (0.0, "0:00"),
      (5.0, "0:05"),
      (59.4, "0:59"),
      (59.6, "1:00"),
      (65.0, "1:05"),
      (3600.0, "1:00:00"),
      (3735.0, "1:02:15"),
      (-3.0, "0:00"),
      (Double.nan, "0:00"),
      (Double.infinity, "0:00"),
    ]
  )
  func durationFormatter(seconds: TimeInterval, expected: String) {
    #expect(DurationFormatter.format(seconds) == expected)
  }

  @Test(
    "DurationFormatter.formatTrimmed renders sub-half-second cuts as < 0:01 instead of 0:00",
    arguments: [
      (0.0, "0:00"),
      (-2.0, "0:00"),
      (Double.nan, "0:00"),
      (Double.infinity, "0:00"),
      (0.2, "< 0:01"),
      (0.49, "< 0:01"),
      (0.5, "0:01"),
      (4.0, "0:04"),
      (65.0, "1:05"),
      (3735.0, "1:02:15"),
    ]
  )
  func durationFormatterTrimmed(seconds: TimeInterval, expected: String) {
    #expect(DurationFormatter.formatTrimmed(seconds) == expected)
  }

  // MARK: - ClipItem

  @Test("ClipItem.orientedSize accounts for 90, -90, and 180 degree preferred transforms")
  func clipItemOrientedSize() {
    let baseURL = URL(fileURLWithPath: "/tmp/sample.mov")

    let landscape = ClipItem(
      fileURL: baseURL,
      duration: 5.0,
      naturalSize: CGSize(width: 1920, height: 1080),
      preferredTransform: .identity
    )
    #expect(abs(landscape.orientedSize.width - 1920) < 0.5)
    #expect(abs(landscape.orientedSize.height - 1080) < 0.5)

    let portraitCW = ClipItem(
      fileURL: baseURL,
      duration: 5.0,
      naturalSize: CGSize(width: 1920, height: 1080),
      preferredTransform: CGAffineTransform(rotationAngle: .pi / 2)
    )
    #expect(abs(portraitCW.orientedSize.width - 1080) < 0.5)
    #expect(abs(portraitCW.orientedSize.height - 1920) < 0.5)

    let portraitCCW = ClipItem(
      fileURL: baseURL,
      duration: 5.0,
      naturalSize: CGSize(width: 1920, height: 1080),
      preferredTransform: CGAffineTransform(rotationAngle: -.pi / 2)
    )
    #expect(abs(portraitCCW.orientedSize.width - 1080) < 0.5)
    #expect(abs(portraitCCW.orientedSize.height - 1920) < 0.5)

    let rotated180 = ClipItem(
      fileURL: baseURL,
      duration: 5.0,
      naturalSize: CGSize(width: 1920, height: 1080),
      preferredTransform: CGAffineTransform(rotationAngle: .pi)
    )
    #expect(abs(rotated180.orientedSize.width - 1920) < 0.5)
    #expect(abs(rotated180.orientedSize.height - 1080) < 0.5)
  }

  @Test("ClipItem.orientation resolves portrait, landscape, square, and zero-size clips")
  func clipItemOrientation() {
    let baseURL = URL(fileURLWithPath: "/tmp/sample.mov")

    let landscape = ClipItem(
      fileURL: baseURL,
      duration: 5.0,
      naturalSize: CGSize(width: 1920, height: 1080),
      preferredTransform: .identity
    )
    #expect(landscape.orientation == .landscape)

    let rotatedLandscape = ClipItem(
      fileURL: baseURL,
      duration: 5.0,
      naturalSize: CGSize(width: 1920, height: 1080),
      preferredTransform: CGAffineTransform(rotationAngle: .pi)
    )
    #expect(rotatedLandscape.orientation == .landscape)

    let portraitCW = ClipItem(
      fileURL: baseURL,
      duration: 5.0,
      naturalSize: CGSize(width: 1920, height: 1080),
      preferredTransform: CGAffineTransform(rotationAngle: .pi / 2)
    )
    #expect(portraitCW.orientation == .portrait)

    let portraitCCW = ClipItem(
      fileURL: baseURL,
      duration: 5.0,
      naturalSize: CGSize(width: 1920, height: 1080),
      preferredTransform: CGAffineTransform(rotationAngle: -.pi / 2)
    )
    #expect(portraitCCW.orientation == .portrait)

    let nativePortrait = ClipItem(
      fileURL: baseURL,
      duration: 5.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      preferredTransform: .identity
    )
    #expect(nativePortrait.orientation == .portrait)

    let square = ClipItem(
      fileURL: baseURL,
      duration: 5.0,
      naturalSize: CGSize(width: 1080, height: 1080),
      preferredTransform: .identity
    )
    #expect(square.orientation == .square)

    let nearSquare = ClipItem(
      fileURL: baseURL,
      duration: 5.0,
      naturalSize: CGSize(width: 1080.4, height: 1080.0),
      preferredTransform: .identity
    )
    #expect(nearSquare.orientation == .square)

    let zeroSize = ClipItem(
      fileURL: baseURL,
      duration: 5.0,
      naturalSize: .zero,
      preferredTransform: .identity
    )
    #expect(zeroSize.orientation == nil)

    let zeroHeight = ClipItem(
      fileURL: baseURL,
      duration: 5.0,
      naturalSize: CGSize(width: 1920, height: 0),
      preferredTransform: .identity
    )
    #expect(zeroHeight.orientation == nil)

    for orientation in ClipOrientation.allCases {
      expectValidUserFacingCopy(orientation.displayName)
      expectValidUserFacingCopy(orientation.proseName)
      #expect(UIImage(systemName: orientation.symbolName) != nil)
    }
  }

  @Test("ClipOrientationAudit uses the first clip as reference and tracks reordered mismatches")
  func clipOrientationAudit() throws {
    let baseURL = URL(fileURLWithPath: "/tmp/sample.mov")

    let portrait1 = ClipItem(
      fileURL: baseURL,
      duration: 4.0,
      naturalSize: CGSize(width: 1920, height: 1080),
      preferredTransform: CGAffineTransform(rotationAngle: .pi / 2)
    )
    let portrait2 = ClipItem(
      fileURL: baseURL,
      duration: 5.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      preferredTransform: .identity
    )
    let landscape1 = ClipItem(
      fileURL: baseURL,
      duration: 6.0,
      naturalSize: CGSize(width: 1920, height: 1080),
      preferredTransform: .identity
    )
    let square1 = ClipItem(
      fileURL: baseURL,
      duration: 3.0,
      naturalSize: CGSize(width: 1080, height: 1080),
      preferredTransform: .identity
    )
    let zeroClip = ClipItem(
      fileURL: baseURL,
      duration: 2.0,
      naturalSize: .zero,
      preferredTransform: .identity
    )

    // Fewer than 2 clips or unknown first orientation returns nil.
    #expect(ClipOrientationAudit(clips: []) == nil)
    #expect(ClipOrientationAudit(clips: [portrait1]) == nil)
    #expect(ClipOrientationAudit(clips: [zeroClip, portrait1]) == nil)

    // All matching orientations report no mismatches and no warning message.
    let allPortrait = try #require(ClipOrientationAudit(clips: [portrait1, portrait2]))
    #expect(allPortrait.referenceOrientation == .portrait)
    #expect(allPortrait.hasMismatches == false)
    #expect(allPortrait.mismatchCount == 0)
    #expect(allPortrait.warningMessage == nil)
    #expect(allPortrait.isMismatched(portrait1) == false)
    #expect(allPortrait.isMismatched(portrait2) == false)

    // Subsequent clip with unknown dimensions is ignored safely.
    let trailingZero = try #require(ClipOrientationAudit(clips: [portrait1, zeroClip]))
    #expect(trailingZero.hasMismatches == false)
    #expect(trailingZero.isMismatched(zeroClip) == false)
    #expect(trailingZero.warningMessage == nil)

    // Portrait first flags only the landscape clip with singular warning copy.
    let portraitFirst = try #require(
      ClipOrientationAudit(clips: [portrait1, landscape1, portrait2])
    )
    #expect(portraitFirst.referenceOrientation == .portrait)
    #expect(portraitFirst.hasMismatches == true)
    #expect(portraitFirst.mismatchCount == 1)
    #expect(portraitFirst.isMismatched(portrait1) == false)
    #expect(portraitFirst.isMismatched(landscape1) == true)
    #expect(portraitFirst.isMismatched(portrait2) == false)
    let singularWarning = try #require(portraitFirst.warningMessage)
    #expect(
      singularWarning
        == "The first clip sets the output to portrait. 1 clip has a different orientation and will appear with a blurred background."
    )
    expectValidUserFacingCopy(singularWarning)

    let singularBlackBarsWarning = try #require(
      portraitFirst.warningMessage(blurredBackgroundFillEnabled: false)
    )
    #expect(
      singularBlackBarsWarning
        == "The first clip sets the output to portrait. 1 clip has a different orientation and will appear with black bars."
    )
    expectValidUserFacingCopy(singularBlackBarsWarning)

    // Reordering so landscape is first flags both portrait clips with plural warning copy.
    let landscapeFirst = try #require(
      ClipOrientationAudit(clips: [landscape1, portrait1, portrait2])
    )
    #expect(landscapeFirst.referenceOrientation == .landscape)
    #expect(landscapeFirst.hasMismatches == true)
    #expect(landscapeFirst.mismatchCount == 2)
    #expect(landscapeFirst.isMismatched(landscape1) == false)
    #expect(landscapeFirst.isMismatched(portrait1) == true)
    #expect(landscapeFirst.isMismatched(portrait2) == true)
    let pluralWarning = try #require(landscapeFirst.warningMessage)
    #expect(
      pluralWarning
        == "The first clip sets the output to landscape. 2 clips have a different orientation and will appear with a blurred background."
    )
    expectValidUserFacingCopy(pluralWarning)

    let pluralBlackBarsWarning = try #require(
      landscapeFirst.warningMessage(blurredBackgroundFillEnabled: false)
    )
    #expect(
      pluralBlackBarsWarning
        == "The first clip sets the output to landscape. 2 clips have a different orientation and will appear with black bars."
    )
    expectValidUserFacingCopy(pluralBlackBarsWarning)

    // Square clips also mismatch against landscape/portrait and vice versa.
    let squareFirst = try #require(ClipOrientationAudit(clips: [square1, landscape1]))
    #expect(squareFirst.referenceOrientation == .square)
    #expect(squareFirst.hasMismatches == true)
    #expect(squareFirst.mismatchCount == 1)
    #expect(squareFirst.isMismatched(square1) == false)
    #expect(squareFirst.isMismatched(landscape1) == true)
    #expect(
      squareFirst.warningMessage
        == "The first clip sets the output to square. 1 clip has a different orientation and will appear with a blurred background."
    )
    #expect(
      squareFirst.warningMessage(blurredBackgroundFillEnabled: false)
        == "The first clip sets the output to square. 1 clip has a different orientation and will appear with black bars."
    )
  }

  @Test("ClipItem formatting and identity-based equality")
  func clipItemFormattingAndEquality() {
    let sharedID = UUID()
    let date = Date(timeIntervalSince1970: 1_700_000_000)

    let first = ClipItem(
      id: sharedID,
      fileURL: URL(fileURLWithPath: "/tmp/a.mov"),
      duration: 65,
      naturalSize: CGSize(width: 1920, height: 1080),
      creationDate: date
    )
    let secondSameID = ClipItem(
      id: sharedID,
      fileURL: URL(fileURLWithPath: "/tmp/b.mov"),
      duration: 12,
      naturalSize: CGSize(width: 1280, height: 720),
      creationDate: nil
    )
    let thirdDifferentID = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/a.mov"),
      duration: 65,
      naturalSize: CGSize(width: 1920, height: 1080)
    )

    #expect(first == secondSameID)
    #expect(first != thirdDifferentID)
    #expect(first.formattedDuration == "1:05")
    #expect(first.formattedCaptureTime != nil)
    #expect(!(first.formattedCaptureTime ?? "").isEmpty)
    #expect(secondSameID.formattedCaptureTime == nil)
  }

  // MARK: - ShareClipListState

  @Test("ShareClipListState handles reordering, removal, validation, and orientation updates")
  func shareClipListStateReorderingAndRemoval() throws {
    let baseURL = URL(fileURLWithPath: "/tmp/sample.mov")
    let defaultConfig = MergeConfiguration()

    let portrait1 = ClipItem(
      fileURL: baseURL,
      duration: 5.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let landscape1 = ClipItem(
      fileURL: baseURL,
      duration: 6.0,
      naturalSize: CGSize(width: 1920, height: 1080)
    )
    let portrait2 = ClipItem(
      fileURL: baseURL,
      duration: 4.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )

    var state = ShareClipListState()
    #expect(state.clips.isEmpty)
    #expect(state.canSave(with: defaultConfig) == false)
    #expect(state.emptyStateTitle == "No Videos Found")
    expectValidUserFacingCopy(state.emptyStateDescription)

    state.load([portrait1, landscape1, portrait2])
    #expect(state.clips.count == 3)
    #expect(state.allLoadedClips.count == 3)
    #expect(state.canSave(with: defaultConfig) == true)
    #expect(state.clipCountLabel == "3 clips")
    #expect(state.sectionHeaderTitle == "Video Clips")
    #expect(state.noticeMessage(for: defaultConfig) == nil)
    #expect(state.orientationAudit?.hasMismatches == true)
    #expect(state.orientationAudit?.isMismatched(landscape1) == true)
    let blurredBanner = try #require(
      state.warningBanners(for: defaultConfig).first(where: { $0.kind == .orientation })
    )
    #expect(blurredBanner.title == "Incompatible Orientations")
    #expect(blurredBanner.message.contains("a blurred background"))
    let blackBarsBanner = try #require(
      state.warningBanners(for: MergeConfiguration(blurredBackgroundFillEnabled: false))
        .first(where: { $0.kind == .orientation })
    )
    #expect(blackBarsBanner.title == "Incompatible Orientations")
    #expect(blackBarsBanner.message.contains("black bars"))

    // Reordering updates clip order and recalculates mismatches relative to the new first clip.
    state.reorder(to: [landscape1.id, portrait1.id, portrait2.id])
    #expect(state.clips.map(\.id) == [landscape1.id, portrait1.id, portrait2.id])
    #expect(state.orientationAudit?.referenceOrientation == .landscape)
    #expect(state.orientationAudit?.isMismatched(portrait1) == true)
    #expect(state.orientationAudit?.isMismatched(portrait2) == true)

    // Removing the landscape clip leaves two matching portrait clips and clears mismatches.
    let removedLandscapeResult = state.removeClip(withID: landscape1.id)
    let removedLandscape = try #require(removedLandscapeResult)
    #expect(removedLandscape.id == landscape1.id)
    #expect(state.clips.map(\.id) == [portrait1.id, portrait2.id])
    #expect(state.allLoadedClips.count == 3)
    #expect(state.canSave(with: defaultConfig) == true)
    #expect(state.clipCountLabel == "2 clips")
    #expect(state.noticeMessage(for: defaultConfig) == nil)
    #expect(state.orientationAudit?.hasMismatches == false)

    // Removing an unknown ID is a safe no-op.
    let unknownRemoval = state.removeClip(withID: UUID())
    #expect(unknownRemoval == nil)
    #expect(state.clips.count == 2)

    // Removing down to 1 clip disables saving and shows the guidance notice.
    let removedPortrait2Result = state.removeClip(withID: portrait2.id)
    let removedPortrait2 = try #require(removedPortrait2Result)
    #expect(removedPortrait2.id == portrait2.id)
    #expect(state.clips.count == 1)
    #expect(state.canSave(with: defaultConfig) == false)
    #expect(state.clipCountLabel == "1 clip")
    #expect(state.sectionHeaderTitle == "Selected Clip")
    let insufficientMessage = try #require(state.noticeMessage(for: defaultConfig))
    #expect(insufficientMessage.contains("Select at least 2 videos to merge"))
    expectValidUserFacingCopy(insufficientMessage)

    // Removing the final clip transitions to the "No Clips Remaining" empty state while
    // retaining allLoadedClips so session temp files can still be cleaned up.
    let removedPortrait1Result = state.removeClip(withID: portrait1.id)
    let removedPortrait1 = try #require(removedPortrait1Result)
    #expect(removedPortrait1.id == portrait1.id)
    #expect(state.clips.isEmpty)
    #expect(state.allLoadedClips.count == 3)
    #expect(state.canSave(with: defaultConfig) == false)
    #expect(state.noticeMessage(for: defaultConfig) == nil)
    #expect(state.emptyStateTitle == "No Clips Remaining")
    expectValidUserFacingCopy(state.emptyStateDescription)
  }

  @Test("ShareClipListState derives single-clip trim warnings, notices, and button labels")
  func shareClipListStateSingleClipTrimStates() throws {
    let baseURL = URL(fileURLWithPath: "/tmp/sample.mov")
    let longClip = ClipItem(
      fileURL: baseURL,
      duration: 37.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let shortClip = ClipItem(
      fileURL: baseURL,
      duration: 12.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let exactClip = ClipItem(
      fileURL: baseURL,
      duration: 30.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )

    let autoTrimOff = MergeConfiguration(autoTrimEnabled: false, autoTrimInterval: .thirtySeconds)
    let autoTrimOn = MergeConfiguration(autoTrimEnabled: true, autoTrimInterval: .thirtySeconds)

    // 1. Single clip with Auto-Trim OFF cannot save and shows guidance notice.
    let offState = ShareClipListState(clips: [longClip])
    #expect(offState.canSave(with: autoTrimOff) == false)
    #expect(offState.warningBanners(for: autoTrimOff).isEmpty)
    #expect(offState.trimImpacts(for: autoTrimOff).isEmpty)
    #expect(offState.actionButtonTitle(for: autoTrimOff) == "Merge and Save")
    #expect(
      offState.actionButtonSymbol(for: autoTrimOff) == SystemSymbolCompatibility.shared.videoStackFill
    )
    let offNotice = try #require(offState.noticeMessage(for: autoTrimOff))
    #expect(offNotice.contains("Select at least 2 videos"))
    #expect(offNotice.contains("turn on Auto-Trim in Options below"))
    expectValidUserFacingCopy(offNotice)

    // 2. Single trimmable clip with Auto-Trim ON enables "Trim and Save" with amber warning and row badge.
    #expect(offState.canSave(with: autoTrimOn) == true)
    #expect(offState.noticeMessage(for: autoTrimOn) == nil)
    #expect(offState.actionButtonTitle(for: autoTrimOn) == "Trim and Save")
    #expect(offState.actionButtonSymbol(for: autoTrimOn) == "scissors")
    #expect(UIImage(systemName: offState.actionButtonSymbol(for: autoTrimOn)) != nil)
    let singleImpact = try #require(offState.trimImpact(for: longClip, configuration: autoTrimOn))
    #expect(singleImpact.trimmedDuration == 7.0)
    #expect(singleImpact.rowBadgeText == "0:07 trimmed")
    #expect(singleImpact.showsWarningHighlight == true)
    expectValidUserFacingCopy(singleImpact.rowBadgeText)
    let trimBanner = try #require(offState.warningBanners(for: autoTrimOn).first)
    #expect(trimBanner.kind == .singleClipTrim)
    #expect(trimBanner.title == "Single Clip Trim")
    #expect(trimBanner.message.contains("0:07"))
    #expect(trimBanner.message.contains("0:37"))
    #expect(trimBanner.message.contains("0:30"))
    expectValidUserFacingCopy(trimBanner.message)

    // 3. Single clip shorter than configured interval shows explanatory notice and stays disabled.
    let shortState = ShareClipListState(clips: [shortClip])
    #expect(shortState.canSave(with: autoTrimOn) == false)
    #expect(shortState.warningBanners(for: autoTrimOn).isEmpty)
    #expect(shortState.trimImpacts(for: autoTrimOn).isEmpty)
    #expect(shortState.actionButtonTitle(for: autoTrimOn) == "Merge and Save")
    let shortNotice = try #require(shortState.noticeMessage(for: autoTrimOn))
    #expect(shortNotice.contains("shorter than the 30 seconds trim interval"))
    expectValidUserFacingCopy(shortNotice)

    // 4. Single clip already matching interval shows no-extra-footage notice and stays disabled.
    let exactState = ShareClipListState(clips: [exactClip])
    #expect(exactState.canSave(with: autoTrimOn) == false)
    #expect(exactState.warningBanners(for: autoTrimOn).isEmpty)
    #expect(exactState.trimImpacts(for: autoTrimOn).isEmpty)
    let exactNotice = try #require(exactState.noticeMessage(for: autoTrimOn))
    #expect(exactNotice.contains("already matches the 30-second interval"))
    expectValidUserFacingCopy(exactNotice)

    // 5. Removing one clip from a 2-clip list transitions cleanly to single-clip trim state.
    var twoClipState = ShareClipListState(clips: [longClip, shortClip])
    #expect(twoClipState.sectionHeaderTitle == "Video Clips")
    #expect(twoClipState.actionButtonTitle(for: autoTrimOn) == "Merge and Save")
    #expect(twoClipState.warningBanners(for: autoTrimOn).map(\.kind) == [.heavyTrim])
    let preRemovalLongImpact = try #require(
      twoClipState.trimImpact(for: longClip, configuration: autoTrimOn)
    )
    #expect(preRemovalLongImpact.rowBadgeText == "0:07 trimmed")
    #expect(preRemovalLongImpact.showsWarningHighlight == false)
    let preRemovalShortImpact = try #require(
      twoClipState.trimImpact(for: shortClip, configuration: autoTrimOn)
    )
    #expect(preRemovalShortImpact.rowBadgeText == "Removed by Auto-Trim")
    #expect(preRemovalShortImpact.showsWarningHighlight == true)

    _ = twoClipState.removeClip(withID: shortClip.id)
    #expect(twoClipState.sectionHeaderTitle == "Selected Clip")
    #expect(twoClipState.canSave(with: autoTrimOn) == true)
    #expect(twoClipState.actionButtonTitle(for: autoTrimOn) == "Trim and Save")
    #expect(twoClipState.warningBanners(for: autoTrimOn).map(\.kind) == [.singleClipTrim])
    #expect(twoClipState.warningBanners(for: autoTrimOn).first?.title == "Single Clip Trim")
    let postRemovalImpact = try #require(
      twoClipState.trimImpact(for: longClip, configuration: autoTrimOn)
    )
    #expect(postRemovalImpact.rowBadgeText == "0:07 trimmed")
    #expect(postRemovalImpact.showsWarningHighlight == true)
  }

  @Test("ClipTrimImpact and ClipTrimAudit report trimmed durations for light, heavy, and removed clips")
  func clipTrimAuditThresholdsAndRemoval() throws {
    let url = URL(fileURLWithPath: "/tmp/sample.mov")
    let portraitSize = CGSize(width: 1080, height: 1920)
    let trim30 = MergeConfiguration(autoTrimEnabled: true, autoTrimInterval: .thirtySeconds)
    let trimOff = MergeConfiguration(autoTrimEnabled: false, autoTrimInterval: .thirtySeconds)

    // Exact 50% trim (25s + 10s = 35s -> 30s cuts 5s of 10s = 50%) should NOT show a warning
    // banner, while still surfacing a neutral "0:05 trimmed" row badge on the last clip.
    let exactHalfFirst = ClipItem(fileURL: url, duration: 25.0, naturalSize: portraitSize)
    let exactHalfSecond = ClipItem(fileURL: url, duration: 10.0, naturalSize: portraitSize)
    let exactHalfClips = [exactHalfFirst, exactHalfSecond]
    #expect(ClipTrimAudit(clips: exactHalfClips, configuration: trim30) == nil)
    #expect(ClipTrimAudit(clips: exactHalfClips, configuration: trimOff) == nil)
    #expect(ClipTrimImpact.impacts(for: exactHalfClips, configuration: trimOff).isEmpty)
    #expect(ClipTrimImpact.impacts(for: [], configuration: trim30).isEmpty)

    let lightImpacts = ClipTrimImpact.impacts(for: exactHalfClips, configuration: trim30)
    #expect(lightImpacts.count == 1)
    let lightSecondImpact = try #require(lightImpacts.first)
    #expect(lightSecondImpact.clipID == exactHalfSecond.id)
    #expect(lightSecondImpact.trimmedDuration == 5.0)
    #expect(lightSecondImpact.rowBadgeText == "0:05 trimmed")
    #expect(lightSecondImpact.isHeavyTrim == false)
    #expect(lightSecondImpact.showsWarningHighlight == false)
    expectValidUserFacingCopy(lightSecondImpact.rowBadgeText)

    // >50% partial trim (25s + 12s = 37s -> 30s cuts 7s of 12s = 58%) SHOULD warn with duration.
    let partialFirst = ClipItem(fileURL: url, duration: 25.0, naturalSize: portraitSize)
    let partialSecond = ClipItem(fileURL: url, duration: 12.0, naturalSize: portraitSize)
    let partialAudit = try #require(
      ClipTrimAudit(clips: [partialFirst, partialSecond], configuration: trim30)
    )
    #expect(partialAudit.hasHeavyTrim)
    #expect(partialAudit.completelyRemovedCount == 0)
    #expect(partialAudit.fullDuration == 37.0)
    #expect(partialAudit.targetDuration == 30.0)
    #expect(partialAudit.totalTrimmedDuration == 7.0)
    #expect(partialAudit.nextIntervalDuration == 60.0)
    #expect(partialAudit.additionalDurationNeeded == 23.0)
    #expect(partialAudit.warningTitle == "Heavy Auto-Trim")
    #expect(partialAudit.warningMessage.contains("trim 0:07 off Clip 2"))
    #expect(!partialAudit.warningMessage.contains("58%"))
    #expect(partialAudit.warningMessage.contains("0:37"))
    #expect(partialAudit.warningMessage.contains("0:30"))
    #expect(partialAudit.warningMessage.contains("0:23"))
    #expect(partialAudit.warningMessage.contains("1:00"))
    #expect(partialAudit.warningMessage.contains("turn off Auto-Trim in Options below"))
    expectValidUserFacingCopy(partialAudit.warningTitle)
    expectValidUserFacingCopy(partialAudit.warningMessage)

    #expect(partialAudit.impact(for: partialFirst) == nil)
    let partialImpact = try #require(partialAudit.impact(for: partialSecond))
    #expect(!partialImpact.isCompletelyRemoved)
    #expect(partialImpact.isHeavyTrim == true)
    #expect(partialImpact.showsWarningHighlight == true)
    #expect(partialImpact.rowBadgeText == "0:07 trimmed")
    expectValidUserFacingCopy(partialImpact.rowBadgeText)

    // Reordering [28s, 8s] -> [8s, 28s] drops trim fraction from 75% to 21%, clearing the
    // heavy-trim banner while keeping a neutral "0:06 trimmed" badge on the new last clip.
    let longClip = ClipItem(fileURL: url, duration: 28.0, naturalSize: portraitSize)
    let shortClip = ClipItem(fileURL: url, duration: 8.0, naturalSize: portraitSize)
    #expect(ClipTrimAudit(clips: [longClip, shortClip], configuration: trim30) != nil)
    #expect(ClipTrimAudit(clips: [shortClip, longClip], configuration: trim30) == nil)
    let reorderedImpacts = ClipTrimImpact.impacts(for: [shortClip, longClip], configuration: trim30)
    #expect(reorderedImpacts.count == 1)
    #expect(reorderedImpacts.first?.clipID == longClip.id)
    #expect(reorderedImpacts.first?.rowBadgeText == "0:06 trimmed")
    #expect(reorderedImpacts.first?.showsWarningHighlight == false)

    // 100% single-clip removal with no partial trim on Clip 1 (30s + 8s = 38s -> 30s).
    let exactThirtyClip = ClipItem(fileURL: url, duration: 30.0, naturalSize: portraitSize)
    let cleanRemovedOneAudit = try #require(
      ClipTrimAudit(clips: [exactThirtyClip, shortClip], configuration: trim30)
    )
    #expect(cleanRemovedOneAudit.warningTitle == "Clip Will Be Cut Out")
    #expect(cleanRemovedOneAudit.warningMessage.contains("cut out Clip 2 (0:08) completely"))
    #expect(cleanRemovedOneAudit.impact(for: exactThirtyClip) == nil)
    expectValidUserFacingCopy(cleanRemovedOneAudit.warningMessage)

    // 100% single-clip removal + partial trim on Clip 1 (32s + 8s = 40s -> 30s).
    let clipA = ClipItem(fileURL: url, duration: 32.0, naturalSize: portraitSize)
    let clipB = ClipItem(fileURL: url, duration: 8.0, naturalSize: portraitSize)
    let removedOneAudit = try #require(
      ClipTrimAudit(clips: [clipA, clipB], configuration: trim30)
    )
    #expect(removedOneAudit.completelyRemovedCount == 1)
    #expect(removedOneAudit.warningTitle == "Clip Will Be Cut Out")
    #expect(
      removedOneAudit.warningMessage.contains("cut out Clip 2 completely and trim 0:02 off Clip 1")
    )
    expectValidUserFacingCopy(removedOneAudit.warningTitle)
    expectValidUserFacingCopy(removedOneAudit.warningMessage)
    let clipAImpact = try #require(removedOneAudit.impact(for: clipA))
    #expect(clipAImpact.rowBadgeText == "0:02 trimmed")
    #expect(clipAImpact.showsWarningHighlight == false)
    let removedOneImpact = try #require(removedOneAudit.impact(for: clipB))
    #expect(removedOneImpact.isCompletelyRemoved)
    #expect(removedOneImpact.trimmedFraction == 1.0)
    #expect(removedOneImpact.showsWarningHighlight == true)
    #expect(removedOneImpact.rowBadgeText == "Removed by Auto-Trim")

    // 100% multi-clip removal with no partial trim on Clip 1 (30s + 8s + 10s = 48s -> 30s)
    // and with partial trim on Clip 1 (32s + 8s + 10s = 50s -> 30s).
    let clipC = ClipItem(fileURL: url, duration: 10.0, naturalSize: portraitSize)
    let cleanRemovedTwoAudit = try #require(
      ClipTrimAudit(clips: [exactThirtyClip, clipB, clipC], configuration: trim30)
    )
    #expect(cleanRemovedTwoAudit.warningTitle == "Clips Will Be Cut Out")
    #expect(cleanRemovedTwoAudit.warningMessage.contains("cut out 2 clips (0:18) completely"))
    expectValidUserFacingCopy(cleanRemovedTwoAudit.warningMessage)

    let removedTwoAudit = try #require(
      ClipTrimAudit(clips: [clipA, clipB, clipC], configuration: trim30)
    )
    #expect(removedTwoAudit.completelyRemovedCount == 2)
    #expect(removedTwoAudit.warningTitle == "Clips Will Be Cut Out")
    #expect(
      removedTwoAudit.warningMessage.contains("cut out 2 clips completely and trim 0:02 off Clip 1")
    )
    expectValidUserFacingCopy(removedTwoAudit.warningTitle)
    expectValidUserFacingCopy(removedTwoAudit.warningMessage)

    // Mixed: 1 clip completely removed + 1 clip >50% trimmed
    // (28s + 5s + 8s = 41s -> 30s cuts 3s/5s = 60% of Clip 2 AND removes Clip 3 completely).
    let mixedA = ClipItem(fileURL: url, duration: 28.0, naturalSize: portraitSize)
    let mixedB = ClipItem(fileURL: url, duration: 5.0, naturalSize: portraitSize)
    let mixedC = ClipItem(fileURL: url, duration: 8.0, naturalSize: portraitSize)
    let mixedAudit = try #require(
      ClipTrimAudit(clips: [mixedA, mixedB, mixedC], configuration: trim30)
    )
    #expect(mixedAudit.completelyRemovedCount == 1)
    #expect(mixedAudit.heavilyTrimmedClips.count == 2)
    #expect(mixedAudit.warningTitle == "Clip Will Be Cut Out")
    #expect(
      mixedAudit.warningMessage.contains("cut out Clip 3 completely and trim 0:03 off Clip 2")
    )
    expectValidUserFacingCopy(mixedAudit.warningMessage)

    // Overlap edge cases: two short overlapping clips both partially trimmed across the 5s cut.
    let crossDissolve5 = MergeConfiguration(
      transitionStyle: .crossDissolve,
      autoTrimEnabled: true,
      autoTrimInterval: .fiveSeconds
    )
    let baseClip = ClipItem(fileURL: url, duration: 4.8, naturalSize: portraitSize)
    let overlapA = ClipItem(fileURL: url, duration: 1.0, naturalSize: portraitSize)
    let overlapB = ClipItem(fileURL: url, duration: 0.9, naturalSize: portraitSize)
    let multiPartialAudit = try #require(
      ClipTrimAudit(clips: [baseClip, overlapA, overlapB], configuration: crossDissolve5)
    )
    #expect(multiPartialAudit.completelyRemovedCount == 0)
    #expect(multiPartialAudit.trimmedClips.count == 2)
    #expect(multiPartialAudit.heavilyTrimmedClips.count == 1)
    #expect(multiPartialAudit.warningMessage.contains("across 2 clips"))
    expectValidUserFacingCopy(multiPartialAudit.warningMessage)

    // Adding trailing removed clips after two overlapping partial trims covers multi-partial + removal.
    let trailingRemoved1 = ClipItem(fileURL: url, duration: 2.0, naturalSize: portraitSize)
    let trailingRemoved2 = ClipItem(fileURL: url, duration: 2.0, naturalSize: portraitSize)
    let oneRemovedMultiPartial = try #require(
      ClipTrimAudit(
        clips: [baseClip, overlapA, overlapB, trailingRemoved1],
        configuration: crossDissolve5
      )
    )
    #expect(oneRemovedMultiPartial.completelyRemovedCount == 1)
    #expect(
      oneRemovedMultiPartial.warningMessage.contains("cut out Clip 4 completely and trim")
    )
    expectValidUserFacingCopy(oneRemovedMultiPartial.warningMessage)

    let twoRemovedMultiPartial = try #require(
      ClipTrimAudit(
        clips: [baseClip, overlapA, overlapB, trailingRemoved1, trailingRemoved2],
        configuration: crossDissolve5
      )
    )
    #expect(twoRemovedMultiPartial.completelyRemovedCount == 2)
    #expect(
      twoRemovedMultiPartial.warningMessage.contains("cut out 2 clips completely and trim")
    )
    expectValidUserFacingCopy(twoRemovedMultiPartial.warningMessage)
  }

  @Test("ClipTrimAudit accounts for transition overlap and stacks alongside orientation warnings")
  func clipTrimAuditTransitionsStackingAndAppend() throws {
    let url = URL(fileURLWithPath: "/tmp/sample.mov")
    let portraitClip = ClipItem(
      fileURL: url,
      duration: 25.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let landscapeClip = ClipItem(
      fileURL: url,
      duration: 12.5,
      naturalSize: CGSize(width: 1920, height: 1080)
    )

    // With 0.5s cross dissolve: fullDuration = 25 + 12.5 - 0.5 = 37.0 -> trimmed to 30.0.
    // Landscape clip spans [24.5, 37.0], keeps 5.5s, loses 7.0s (56% > 50%).
    // Additional duration needed includes 0.5s transition allowance: 23.0 + 0.5 = 23.5s.
    let crossDissolveTrim = MergeConfiguration(
      transitionStyle: .crossDissolve,
      autoTrimEnabled: true,
      autoTrimInterval: .thirtySeconds
    )

    var state = ShareClipListState(clips: [portraitClip, landscapeClip])
    let banners = state.warningBanners(for: crossDissolveTrim)
    #expect(banners.map(\.kind) == [.orientation, .heavyTrim])

    let audit = try #require(state.trimAudit(for: crossDissolveTrim))
    #expect(audit.fullDuration == 37.0)
    #expect(audit.targetDuration == 30.0)
    #expect(audit.additionalDurationNeeded == 23.5)
    #expect(audit.warningMessage.contains("0:24"))

    // Appending a 24s portrait clip pushes total to 60.5s -> trimmed to 60.0s (only 0.5s = 2% cut),
    // clearing the heavy-trim warning while preserving allLoadedClips for cleanup.
    let fillerClip = ClipItem(
      fileURL: url,
      duration: 24.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    state.append([fillerClip])
    #expect(state.clips.count == 3)
    #expect(state.allLoadedClips.count == 3)
    #expect(state.trimAudit(for: crossDissolveTrim) == nil)
    #expect(state.warningBanners(for: crossDissolveTrim).map(\.kind) == [.orientation])
  }

  // MARK: - MergePhase and VideoMergeError

  @Test("MergePhase progress is monotonic and clamps export fractions to [0, 1]")
  func mergePhaseProgressAndLabels() {
    let phases: [MergePhase] = [
      .preparing,
      .merging(0.0),
      .merging(0.5),
      .merging(1.0),
      .saving,
      .cleaningUp,
      .completed,
    ]

    for phase in phases {
      expectValidUserFacingCopy(phase.statusText)

      let singleStatus = phase.statusText(forClipCount: 1)
      expectValidUserFacingCopy(singleStatus)
      #expect(phase.statusText(forClipCount: 2) == phase.statusText)
    }

    #expect(MergePhase.preparing.statusText(forClipCount: 1) == "Preparing clip…")
    #expect(MergePhase.merging(0.5).statusText(forClipCount: 1) == "Trimming clip…")
    #expect(MergePhase.cleaningUp.statusText(forClipCount: 1) == "Cleaning up source clip…")

    #expect(MergePhase.preparing.overallProgress == 0.05)
    #expect(MergePhase.merging(-1.0).overallProgress == 0.05)
    #expect(abs(MergePhase.merging(0.5).overallProgress - 0.475) < 0.0001)
    #expect(abs(MergePhase.merging(1.0).overallProgress - 0.90) < 0.0001)
    #expect(abs(MergePhase.merging(2.0).overallProgress - 0.90) < 0.0001)
    #expect(MergePhase.saving.overallProgress == 0.94)
    #expect(MergePhase.cleaningUp.overallProgress == 0.98)
    #expect(MergePhase.completed.overallProgress == 1.0)
  }

  @Test("All VideoMergeError cases provide non-empty user-facing descriptions")
  func videoMergeErrorDescriptions() {
    let errors: [VideoMergeError] = [
      .insufficientClips,
      .photoLibraryAccessDenied,
      .unreadableVideo,
      .compositionFailed("track error"),
      .exportFailed("disk full"),
      .cancelled,
    ]

    for error in errors {
      expectValidUserFacingCopy(error.errorDescription ?? "")
    }
  }

  @Test("timelineSpans and withAutoTrimEnabled preserve all settings and overlap timing")
  func timelineSpansAndWithAutoTrimEnabled() {
    let config = MergeConfiguration(
      transitionStyle: .crossDissolve,
      deleteSourceClipsAfterMerge: true,
      autoTrimEnabled: true,
      autoTrimInterval: .fifteenSeconds
    )

    let overridden = config.withAutoTrimEnabled(false)
    #expect(overridden.transitionStyle == .crossDissolve)
    #expect(overridden.deleteSourceClipsAfterMerge == true)
    #expect(overridden.autoTrimEnabled == false)
    #expect(overridden.autoTrimInterval == .fifteenSeconds)

    let stampsOverridden = config.withDateAndLocationStampsEnabled(true)
    #expect(stampsOverridden.dateAndLocationStampsEnabled == true)
    #expect(stampsOverridden.transitionStyle == .crossDissolve)
    #expect(stampsOverridden.deleteSourceClipsAfterMerge == true)
    #expect(stampsOverridden.autoTrimEnabled == true)
    #expect(stampsOverridden.autoTrimInterval == .fifteenSeconds)
    #expect(stampsOverridden.withDateAndLocationStampsEnabled(false).dateAndLocationStampsEnabled == false)

    let (spans, fullDuration) = config.timelineSpans(for: [4.0, 1.0, 5.0])
    #expect(spans.count == 3)
    #expect(abs(spans[0].start - 0.0) < 0.0001)
    #expect(abs(spans[0].end - 4.0) < 0.0001)
    #expect(abs(spans[1].start - 3.55) < 0.0001)
    #expect(abs(spans[1].end - 4.55) < 0.0001)
    #expect(abs(spans[2].start - 4.10) < 0.0001)
    #expect(abs(spans[2].end - 9.10) < 0.0001)
    #expect(abs(fullDuration - 9.10) < 0.0001)

    let emptyResult = config.timelineSpans(for: [])
    #expect(emptyResult.spans.isEmpty)
    #expect(emptyResult.fullDuration == 0)
  }

  @Test("ClipItem.updatingPhotoAsset enriches asset ID and falls back to existing metadata")
  func clipItemUpdatingPhotoAsset() {
    let existingDate = Date(timeIntervalSince1970: 1_700_000_000)
    let resolvedDate = Date(timeIntervalSince1970: 1_710_000_000)
    let original = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/clip.mov"),
      duration: 5.0,
      naturalSize: CGSize(width: 1920, height: 1080),
      creationDate: existingDate,
      filename: "IMG_0001.MOV"
    )

    let updated = original.updatingPhotoAsset(
      localIdentifier: "ASSET-1",
      creationDate: resolvedDate,
      location: nil
    )
    #expect(updated.id == original.id)
    #expect(updated.assetLocalIdentifier == "ASSET-1")
    #expect(updated.creationDate == resolvedDate)
    #expect(updated.filename == "IMG_0001.MOV")

    let fallback = original.updatingPhotoAsset(
      localIdentifier: "ASSET-2",
      creationDate: nil,
      location: nil
    )
    #expect(fallback.assetLocalIdentifier == "ASSET-2")
    #expect(fallback.creationDate == existingDate)
  }

  @Test("ClipTrimRange enforces 1s minimum kept duration, collapses full range, and formats badges")
  func clipTrimRangeNormalizationAndFormatting() throws {
    #expect(ClipTrimRange.minimumDuration == 1.0)
    #expect(ClipTrimRange.normalized(start: 0, end: 1.0, untrimmedDuration: 1.0) == nil)
    #expect(ClipTrimRange.normalized(start: 0, end: 0.8, untrimmedDuration: 0.8) == nil)
    #expect(ClipTrimRange.normalized(start: 0, end: 10.0, untrimmedDuration: 10.0) == nil)
    #expect(ClipTrimRange.normalized(start: 0.005, end: 9.995, untrimmedDuration: 10.0) == nil)

    let clamped = try #require(
      ClipTrimRange.normalized(start: 9.5, end: 9.8, untrimmedDuration: 10.0)
    )
    #expect(abs(clamped.start - 9.0) < 0.0001)
    #expect(abs(clamped.end - 10.0) < 0.0001)
    #expect(abs(clamped.duration - 1.0) < 0.0001)

    let standard = try #require(
      ClipTrimRange.normalized(start: 2.0, end: 14.0, untrimmedDuration: 20.0)
    )
    #expect(standard.formattedBadge(untrimmedDuration: 20.0) == "0:02–0:14")
    expectValidUserFacingCopy(standard.formattedBadge(untrimmedDuration: 20.0))

    let subHalfSecond = try #require(
      ClipTrimRange.normalized(start: 0.3, end: 9.7, untrimmedDuration: 10.0)
    )
    #expect(subHalfSecond.formattedBadge(untrimmedDuration: 10.0) == "0:00.3–0:09.7")
    #expect(
      ClipTrimRange(start: 3.0, end: 3.3).formattedBadge(untrimmedDuration: 10.0) == "0:03.0–0:03.3"
    )
    #expect(DurationFormatter.formatTenths(2.4) == "0:02.4")
    #expect(DurationFormatter.formatTenths(3735.4) == "1:02:15.4")
    #expect(DurationFormatter.formatTenths(-1.0) == "0:00.0")
  }

  @Test("ClipItem.withManualTrim updates kept duration, preserves metadata across copies, and maps onto Slo-Mo")
  func clipItemManualTrimAndSloMoMapping() throws {
    let url = URL(fileURLWithPath: "/tmp/manual_trim.mov")
    let trim = ClipTrimRange(start: 1.0, end: 3.0)
    let raw = ClipItem(
      fileURL: url,
      duration: 5.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      nominalFrameRate: 120,
      isMuted: false
    )
    #expect(raw.canManualTrim == true)
    #expect(raw.isManuallyTrimmed == false)

    let trimmed = raw.withManualTrim(trim)
    #expect(trimmed.isManuallyTrimmed == true)
    #expect(abs(trimmed.untrimmedDuration - 5.0) < 0.001)
    #expect(abs(trimmed.duration - 2.0) < 0.001)
    #expect(abs(trimmed.manuallyTrimmedDuration - 3.0) < 0.001)
    #expect(trimmed.formattedManualTrimBadge == "0:01–0:03")

    let muted = trimmed.withMuted(true)
    #expect(muted.manualTrimRange == trim)
    #expect(abs(muted.untrimmedDuration - 5.0) < 0.001)
    #expect(abs(muted.duration - 2.0) < 0.001)

    let photoEnriched = muted.updatingPhotoAsset(
      localIdentifier: "PH-1",
      creationDate: Date(timeIntervalSince1970: 1_750_000_000),
      location: nil
    )
    #expect(photoEnriched.manualTrimRange == trim)
    #expect(photoEnriched.isMuted == true)

    // Mapping raw 1x trim [1.0, 3.0] onto a 0.25x Slo-Mo segment spanning source [0..5] -> target [0..20]
    let slowSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(start: .zero, duration: CMTime(seconds: 5.0, preferredTimescale: 600)),
        targetDuration: CMTime(seconds: 20.0, preferredTimescale: 600)
      ),
    ]
    let slowTrimmed = photoEnriched.updatingScaledSegments(slowSegments)
    #expect(slowTrimmed.hasTimeScaling == true)
    #expect(abs(slowTrimmed.untrimmedDuration - 20.0) < 0.01)
    #expect(abs((slowTrimmed.manualTrimRange?.start ?? 0) - 4.0) < 0.02)
    #expect(abs((slowTrimmed.manualTrimRange?.end ?? 0) - 12.0) < 0.02)
    #expect(abs(slowTrimmed.duration - 8.0) < 0.02)

    let reset = slowTrimmed.withManualTrim(nil)
    #expect(reset.isManuallyTrimmed == false)
    #expect(abs(reset.duration - 20.0) < 0.01)
  }

  @Test("Single manually trimmed clip enables Trim and Save even with Auto-Trim OFF")
  func singleManuallyTrimmedClipEnablesSaveWithoutAutoTrim() throws {
    let baseURL = URL(fileURLWithPath: "/tmp/single_manual.mov")
    let clip = ClipItem(
      fileURL: baseURL,
      duration: 6.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let autoTrimOff = MergeConfiguration(autoTrimEnabled: false, autoTrimInterval: .thirtySeconds)
    var state = ShareClipListState(clips: [clip])

    #expect(state.canSave(with: autoTrimOff) == false)
    #expect(state.actionButtonTitle(for: autoTrimOff) == "Merge and Save")
    let offNotice = try #require(state.noticeMessage(for: autoTrimOff))
    #expect(offNotice.contains("press and hold"))
    expectValidUserFacingCopy(offNotice)

    _ = state.setManualTrim(ClipTrimRange(start: 1.0, end: 4.0), forClipWithID: clip.id)
    #expect(state.canSave(with: autoTrimOff) == true)
    #expect(state.noticeMessage(for: autoTrimOff) == nil)
    #expect(state.actionButtonTitle(for: autoTrimOff) == "Trim and Save")
    #expect(state.actionButtonSymbol(for: autoTrimOff) == "scissors")

    _ = state.setManualTrim(nil, forClipWithID: clip.id)
    #expect(state.canSave(with: autoTrimOff) == false)
    #expect(state.noticeMessage(for: autoTrimOff) != nil)
    #expect(state.actionButtonTitle(for: autoTrimOff) == "Merge and Save")
  }

  @Test("ClipSpeed scales output durations without drifting trims and enables single-clip save")
  func clipSpeedScalingAndSingleClipSave() throws {
    for speed in ClipSpeed.allCases {
      expectValidUserFacingCopy(speed.displayName)
    }

    #expect(ClipSpeed.normal.multiplier == 1.0)
    #expect(ClipSpeed.normal.isSpedUp == false)
    #expect(ClipSpeed.onePointFive.multiplier == 1.5)
    #expect(ClipSpeed.onePointFive.isSpedUp == true)
    #expect(ClipSpeed.double.multiplier == 2.0)
    #expect(ClipSpeed.double.isSpedUp == true)

    let baseClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/speed.mov"),
      duration: 12.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let sped15 = baseClip.withPlaybackSpeed(.onePointFive)
    #expect(abs(sped15.duration - 8.0) < 0.001)
    #expect(abs(sped15.mediaDuration.seconds - 8.0) < 0.001)
    #expect(abs(sped15.untrimmedDuration - 12.0) < 0.001)
    #expect(sped15.subClipTrimmedDuration == 0)
    #expect(sped15.manuallyTrimmedDuration == 0)
    #expect(sped15.hasTimeScaling == false)

    let sped2x = baseClip.withPlaybackSpeed(.double)
    #expect(abs(sped2x.duration - 6.0) < 0.001)
    #expect(abs(sped2x.mediaDuration.seconds - 6.0) < 0.001)

    // Trims stay in natural 1x clip coordinates while output duration scales by speed.
    let trimmed2x = sped2x.withManualTrim(ClipTrimRange(start: 2.0, end: 10.0))
    #expect(trimmed2x.manualTrimRange == ClipTrimRange(start: 2.0, end: 10.0))
    #expect(abs(trimmed2x.duration - 4.0) < 0.001)
    #expect(abs(trimmed2x.manuallyTrimmedDuration - 4.0) < 0.001)

    // Switching back to 1x restores natural duration and keeps the exact manual trim.
    let restored = trimmed2x.withPlaybackSpeed(.normal)
    #expect(restored.manualTrimRange == ClipTrimRange(start: 2.0, end: 10.0))
    #expect(abs(restored.duration - 8.0) < 0.001)

    // PhotoKit Slo-Mo segments compose multiplicatively with playback speed.
    let sloMoClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/slomo_speed.mov"),
      duration: 10.0,
      sourceVideoTimeRange: CMTimeRange(
        start: .zero,
        duration: CMTime(seconds: 10.0, preferredTimescale: 600)
      ),
      naturalSize: CGSize(width: 1080, height: 1920),
      playbackSpeed: .double,
      scaledSegments: [
        TimeScaledSegment(
          sourceRange: CMTimeRange(
            start: .zero,
            duration: CMTime(seconds: 10.0, preferredTimescale: 600)
          ),
          targetDuration: CMTime(seconds: 20.0, preferredTimescale: 600)
        ),
      ]
    )
    #expect(sloMoClip.hasTimeScaling == true)
    #expect(abs(sloMoClip.untrimmedDuration - 20.0) < 0.01)
    #expect(abs(sloMoClip.duration - 10.0) < 0.01)

    // Static photos remain clamped to 1x.
    let photo = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/static.mov"),
      duration: ClipItem.defaultStaticPhotoDuration,
      naturalSize: CGSize(width: 1080, height: 1440),
      playbackSpeed: .double,
      isStaticPhoto: true
    )
    #expect(photo.playbackSpeed == .normal)
    #expect(photo.withPlaybackSpeed(.onePointFive).playbackSpeed == .normal)

    // Single sped-up clip enables Save Video with no warning notice and Exporting clip… status.
    let autoTrimOff = MergeConfiguration(autoTrimEnabled: false, autoTrimInterval: .thirtySeconds)
    var state = ShareClipListState(clips: [baseClip])
    #expect(state.canSave(with: autoTrimOff) == false)
    let offNotice = try #require(state.noticeMessage(for: autoTrimOff))
    #expect(offNotice.contains("speed it up"))
    expectValidUserFacingCopy(offNotice)

    _ = state.setPlaybackSpeed(.double, forClipWithID: baseClip.id)
    #expect(state.canSave(with: autoTrimOff) == true)
    #expect(state.noticeMessage(for: autoTrimOff) == nil)
    #expect(state.isSpeedOnlySingleClip(for: autoTrimOff) == true)
    #expect(state.actionButtonTitle(for: autoTrimOff) == "Save Video")
    #expect(state.actionButtonSymbol(for: autoTrimOff) == SystemSymbolCompatibility.shared.playbackSpeed)
    #expect(
      MergePhase.merging(0.5).statusText(forClipCount: 1, isSpeedOnlySingleClip: true)
        == "Exporting clip…"
    )
    expectValidUserFacingCopy(
      MergePhase.merging(0.5).statusText(forClipCount: 1, isSpeedOnlySingleClip: true)
    )

    // PhotoKit metadata refresh preserves user-selected playbackSpeed.
    let refreshed = baseClip.updatingPhotoAsset(
      localIdentifier: "PH-SPEED-1",
      creationDate: Date(timeIntervalSince1970: 1_750_000_000),
      location: nil
    )
    state.updateResolvedClips([refreshed])
    #expect(state.clips[0].playbackSpeed == .double)
    #expect(abs(state.clips[0].duration - 6.0) < 0.001)

    // HighlightMode sourceTargetDuration scales target window by clip speed.
    #expect(HighlightMode.off.sourceTargetDuration(for: .double) == nil)
    #expect(HighlightMode.fiveSeconds.sourceTargetDuration(for: .normal) == 5.0)
    #expect(HighlightMode.fiveSeconds.sourceTargetDuration(for: .onePointFive) == 7.5)
    #expect(HighlightMode.fiveSeconds.sourceTargetDuration(for: .double) == 10.0)
  }
}
