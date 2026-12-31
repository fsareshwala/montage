import AVFoundation
import AVKit
import Combine
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
import Photos
import SwiftUI
import Testing
import UICompatibility
import UIKit
import UniformTypeIdentifiers

@testable import Montage

extension MediaPipelineTests.CompatibilityLayerTests {

  @Test("Host app and ShareExtension target iOS 15.0 minimum deployment")
  func minimumOSVersionIsIOS15() throws {
    let appMinOS = try #require(
      Bundle.main.object(forInfoDictionaryKey: "MinimumOSVersion") as? String
    )
    #expect(appMinOS == "15.0")

    let extensionBundle = try Bundle.embeddedShareExtension()
    let extMinOS = try #require(
      extensionBundle.object(forInfoDictionaryKey: "MinimumOSVersion") as? String
    )
    #expect(extMinOS == "15.0")
  }

  @Test("SystemSymbolCompatibility returns valid non-empty SF Symbols")
  func systemSymbolsResolveToValidImages() {
    let symbols = SystemSymbolCompatibility.shared
    let names = [
      symbols.photoStack,
      symbols.videoStack,
      symbols.videoStackFill,
      symbols.privacyPolicy,
    ]
    for name in names {
      #expect(!name.isEmpty)
      #expect(UIImage(systemName: name) != nil)
    }
  }

  @Test("TaskSleepCompatibility completes short delays without throwing")
  func taskSleepCompletes() async throws {
    try await TaskSleepCompatibility.shared.sleep(milliseconds: 10)
    try await TaskSleepCompatibility.shared.sleep(milliseconds: 10, toleranceMilliseconds: 2)
  }

  @Test("UncheckedSendableBox and LockedValue safely store and mutate values concurrently")
  func concurrencyWrappersStoreAndMutateSafely() async {
    let boxedObject = UncheckedSendableBox(NSObject())
    let transferred = await Task.detached {
      ObjectIdentifier(boxedObject.value)
    }.value
    #expect(transferred == ObjectIdentifier(boxedObject.value))

    let lockedString = LockedValue<String?>("initial")
    #expect(lockedString.value == "initial")
    lockedString.value = "updated"
    #expect(lockedString.value == "updated")

    let counter = LockedValue<Int>(0)
    await withTaskGroup(of: Void.self) { group in
      for value in 1...50 {
        group.addTask {
          counter.value = value
          _ = counter.value
        }
      }
    }
    #expect(counter.value >= 1 && counter.value <= 50)
  }

  @Test("VideoCompositionBuilder creates valid instructions and video composition")
  func videoCompositionBuilderCreatesValidComposition() async throws {
    let dir = try TestVideoFixtureFactory.makeTempDirectory(named: "CompatibilityLayerTests")
    defer { try? FileManager.default.removeItem(at: dir) }

    let videoURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "sample.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.0,
      color: .blue
    )

    let asset = AVURLAsset(url: videoURL)
    let videoTrack = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let range = CMTimeRange(start: .zero, duration: CMTime(seconds: 1.0, preferredTimescale: 600))
    let builder = VideoCompositionBuilder.shared

    let layer = builder.makeLayerInstruction(
      track: videoTrack,
      transform: .identity,
      at: .zero,
      opacity: 1.0
    )
    let instruction = builder.makeVideoInstruction(
      timeRange: range,
      backgroundColor: CGColor(red: 0, green: 0, blue: 0, alpha: 1),
      layerInstructions: [layer]
    )
    let composition = builder.makeVideoComposition(
      renderSize: CGSize(width: 160, height: 90),
      frameDuration: CMTime(value: 1, timescale: 30),
      instructions: [instruction]
    )

    #expect(composition.renderSize == CGSize(width: 160, height: 90))
    #expect(composition.instructions.count == 1)
  }

  @Test("VideoThumbnailGenerator generates a non-nil thumbnail within requested bounds")
  func thumbnailGeneratorProducesImage() async throws {
    let dir = try TestVideoFixtureFactory.makeTempDirectory(named: "CompatibilityLayerTests")
    defer { try? FileManager.default.removeItem(at: dir) }

    let videoURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "thumb.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.0,
      color: .green
    )

    let asset = AVURLAsset(url: videoURL)
    let image = await VideoThumbnailGenerator.shared.generateThumbnail(
      for: asset,
      at: .zero,
      maximumSize: CGSize(width: 120, height: 120)
    )

    let thumbnail = try #require(image)
    #expect(thumbnail.size.width > 0)
    #expect(thumbnail.size.height > 0)
  }

  @Test("VideoThumbnailGenerator streams multi-frame batches, survives per-frame decode gaps, and cancels immediately")
  func batchThumbnailGeneratorStreamingResilienceAndCancellation() async throws {
    let dir = try TestVideoFixtureFactory.makeTempDirectory(named: "BatchThumbnailTests")
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let redURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "red.mov",
      size: CGSize(width: 320, height: 180),
      duration: 1.0,
      color: .red
    )
    let blueURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "blue.mov",
      size: CGSize(width: 320, height: 180),
      duration: 1.0,
      color: .blue
    )

    let redAsset = AVURLAsset(url: redURL)
    let blueAsset = AVURLAsset(url: blueURL)
    let redTrack = try #require(try await redAsset.loadTracks(withMediaType: .video).first)
    let blueTrack = try #require(try await blueAsset.loadTracks(withMediaType: .video).first)

    // Build a 2.0s composition with red at 0...1s and blue at 1...2s, and include an invalid
    // middle timestamp so index 1 triggers a per-frame failure while indices 0 and 2 still decode.
    let twoClipComposition = AVMutableComposition()
    let compTrack = try #require(
      twoClipComposition.addMutableTrack(
        withMediaType: .video,
        preferredTrackID: kCMPersistentTrackID_Invalid
      )
    )
    let oneSecond = CMTime(seconds: 1.0, preferredTimescale: 600)
    try compTrack.insertTimeRange(
      CMTimeRange(start: .zero, duration: oneSecond),
      of: redTrack,
      at: .zero
    )
    try compTrack.insertTimeRange(
      CMTimeRange(start: .zero, duration: oneSecond),
      of: blueTrack,
      at: oneSecond
    )

    let sampleTimes: [CMTime] = [
      CMTime(seconds: 0.5, preferredTimescale: 600),
      .invalid,
      CMTime(seconds: 1.5, preferredTimescale: 600),
    ]
    let maxSize = CGSize(width: 120, height: 120)

    // 1. Modern streaming path (`generateCGImages`): index 0 red, index 1 nil, index 2 blue.
    let modernResults = LockedValue<[(index: Int, width: Int?, red: Double, blue: Double)]>([])
    try await VideoThumbnailGenerator.shared.generateCGImages(
      for: twoClipComposition,
      at: sampleTimes,
      maximumSize: maxSize,
      appliesPreferredTrackTransform: true,
      requestedTimeToleranceBefore: .zero,
      requestedTimeToleranceAfter: .zero
    ) { index, cgImage in
      if let cgImage {
        let color = sampleNormalizedRGB(in: cgImage, normalizedX: 0.5, normalizedY: 0.5)
        modernResults.withLock { items in
          items.append((index: index, width: cgImage.width, red: color.red, blue: color.blue))
        }
      } else {
        modernResults.withLock { items in
          items.append((index: index, width: nil, red: 0, blue: 0))
        }
      }
    }

    let modernSnapshot = modernResults.value.sorted { lhs, rhs in
      return lhs.index < rhs.index
    }
    #expect(modernSnapshot.count == 3)
    #expect(modernSnapshot[0].index == 0)
    #expect((modernSnapshot[0].width ?? 0) > 0 && (modernSnapshot[0].width ?? 0) <= 120)
    #expect(modernSnapshot[0].red > 0.6 && modernSnapshot[0].blue < 0.3)
    #expect(modernSnapshot[1].index == 1)
    #expect(modernSnapshot[1].width == nil)
    #expect(modernSnapshot[2].index == 2)
    #expect((modernSnapshot[2].width ?? 0) > 0 && (modernSnapshot[2].width ?? 0) <= 120)
    #expect(modernSnapshot[2].blue > 0.6 && modernSnapshot[2].red < 0.3)

    // 2. Legacy iOS 15 callback path (`generateCGImagesAsynchronouslyLegacy`): identical resilience.
    let legacyGenerator = VideoThumbnailGenerator.shared.makeConfiguredGenerator(
      for: twoClipComposition,
      maximumSize: maxSize,
      appliesPreferredTrackTransform: true,
      requestedTimeToleranceBefore: .zero,
      requestedTimeToleranceAfter: .zero
    )
    let legacyResults = LockedValue<[(index: Int, hasImage: Bool)]>([])
    try await VideoThumbnailGenerator.shared.generateCGImagesAsynchronouslyLegacy(
      using: legacyGenerator,
      times: sampleTimes
    ) { index, cgImage in
      legacyResults.withLock { items in
        items.append((index: index, hasImage: cgImage != nil))
      }
    }

    let legacySnapshot = legacyResults.value.sorted { lhs, rhs in
      return lhs.index < rhs.index
    }
    #expect(legacySnapshot.count == 3)
    #expect(legacySnapshot[0].hasImage == true)
    #expect(legacySnapshot[1].hasImage == false)
    #expect(legacySnapshot[2].hasImage == true)

    // 3. Immediate cancellation stops remaining decodes and throws CancellationError.
    let denseTimes = (0..<24).map { step in
      return CMTime(seconds: Double(step) * 0.04, preferredTimescale: 600)
    }
    let firstFrameContinuation = LockedValue<OnceContinuation<Void>?>(nil)
    let didDeliverFirstFrame = LockedValue<Bool>(false)
    let releaseFirstFrameGate = DispatchSemaphore(value: 0)
    let deliveredBeforeCancel = LockedValue<Int>(0)
    let redAssetBox = UncheckedSendableBox(redAsset)

    let firstFrameReadyTask = Task {
      await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        let once = OnceContinuation(continuation)
        firstFrameContinuation.value = once
        if didDeliverFirstFrame.value {
          once.resume(returning: ())
        }
      }
    }

    let cancellableTask = Task.detached {
      try await VideoThumbnailGenerator.shared.generateCGImages(
        for: redAssetBox.value,
        at: denseTimes,
        maximumSize: maxSize,
        appliesPreferredTrackTransform: true,
        requestedTimeToleranceBefore: .zero,
        requestedTimeToleranceAfter: .zero
      ) { _, _ in
        let count = deliveredBeforeCancel.withLock { current -> Int in
          current += 1
          return current
        }
        if count == 1 {
          didDeliverFirstFrame.value = true
          firstFrameContinuation.value?.resume(returning: ())
          _ = releaseFirstFrameGate.wait(timeout: .now() + 2.0)
        }
      }
    }

    await firstFrameReadyTask.value
    cancellableTask.cancel()
    releaseFirstFrameGate.signal()

    var caughtCancellation = false
    do {
      try await cancellableTask.value
    } catch is CancellationError {
      caughtCancellation = true
    }

    #expect(caughtCancellation == true)
    #expect(deliveredBeforeCancel.value < denseTimes.count)
  }

  @Test("HapticFeedbackController triggers feedback styles safely on MainActor")
  @MainActor
  func hapticFeedbackControllerTriggersSafely() {
    let controller = HapticFeedbackController()
    controller.trigger(.selection)
    controller.trigger(.success)
  }

  @Test("compatibleButtonStyle hosts standard and prominent buttons safely on MainActor")
  @MainActor
  func compatibleButtonStyleHostsSafely() {
    let view = VStack {
      Button("Standard") {}
        .compatibleButtonStyle(.standard)
      Button("Prominent") {}
        .compatibleButtonStyle(.prominent)
    }
    expectRendersSafely(view, in: CGSize(width: 320, height: 200))
  }

  @Test("compatibleToolbarPill hosts cleanly on MainActor")
  @MainActor
  func compatibleToolbarPillHostsSafely() {
    let view = HStack(spacing: 5) {
      Text("3 clips")
      Text("·")
      Text("0:29")
    }
    .font(.footnote.weight(.semibold))
    .compatibleToolbarPill()

    expectRendersSafely(view, in: CGSize(width: 320, height: 100))
  }

  @Test("CompatibleShareLink hosts cleanly on MainActor")
  @MainActor
  func compatibleShareLinkHostsSafely() throws {
    let url = try #require(URL(string: "https://github.com/fsareshwala/montage"))
    let view = CompatibleShareLink(item: url, message: "Check out Montage!") {
      Label("Share Montage", systemImage: "square.and.arrow.up")
    }
    expectRendersSafely(view, in: CGSize(width: 320, height: 100))
  }

  @Test("ListCellBackgroundCompatibility returns a valid grouped cell background on MainActor")
  @MainActor
  func listCellBackgroundCompatibilityProducesBackground() {
    let cell = UICollectionViewListCell()
    let background = ListCellBackgroundCompatibility.shared.groupedCellBackground(for: cell)
    cell.backgroundConfiguration = background
    #expect(cell.backgroundConfiguration != nil)
  }

  @Test("Real ClipRowContentView grows when reconfigure unhides an orientation warning badge")
  @MainActor
  func realClipRowCellGrowsWhenReconfigureUnhidesOrientationBadge() async {
    await TestWindowSceneCoordinator.withExclusiveAccess {
      let layout = UICollectionViewCompositionalLayout { _, layoutEnvironment in
        let config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        return NSCollectionLayoutSection.list(using: config, layoutEnvironment: layoutEnvironment)
      }

      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
      let collectionView = UICollectionView(frame: window.bounds, collectionViewLayout: layout)
      ListCellBackgroundCompatibility.shared.enableSelfSizingInvalidation(on: collectionView)
      window.addSubview(collectionView)
      window.makeKeyAndVisible()
      defer {
        collectionView.removeFromSuperview()
        window.isHidden = true
      }

      let clip = ClipItem(
        fileURL: URL(fileURLWithPath: "/tmp/reconfigure_test.mov"),
        duration: 6.0,
        naturalSize: CGSize(width: 1080, height: 1920),
        preferredTransform: .identity,
        creationDate: Date(timeIntervalSince1970: 1_735_689_600)
      )
      let trimImpact = ClipTrimImpact(
        clipID: clip.id,
        clipPosition: 1,
        originalDuration: 6.0,
        trimmedDuration: 5.2,
        trimmedFraction: 0.87,
        isCompletelyRemoved: false
      )

      var isOrientationMismatched = false

      let registration = UICollectionView.CellRegistration<UICollectionViewListCell, UUID> {
        cell, _, _ in
        cell.contentConfiguration = ClipRowContentConfiguration(
          orderIndex: 1,
          clip: clip,
          isOrientationMismatched: isOrientationMismatched,
          showsReferenceOrientation: false,
          trimImpact: trimImpact
        )
        cell.invalidateIntrinsicContentSize()
      }

      let dataSource = UICollectionViewDiffableDataSource<Int, UUID>(
        collectionView: collectionView
      ) { collectionView, indexPath, item in
        return collectionView.dequeueConfiguredReusableCell(
          using: registration,
          for: indexPath,
          item: item
        )
      }

      var initialSnapshot = NSDiffableDataSourceSnapshot<Int, UUID>()
      initialSnapshot.appendSections([0])
      initialSnapshot.appendItems([clip.id], toSection: 0)
      await dataSource.apply(initialSnapshot, animatingDifferences: false)
      collectionView.layoutIfNeeded()

      let indexPath = IndexPath(item: 0, section: 0)
      let initialCell = collectionView.cellForItem(at: indexPath)
      let initialHeight = initialCell?.bounds.height ?? 0
      #expect(initialHeight > 0)

      isOrientationMismatched = true
      var updatedSnapshot = dataSource.snapshot()
      updatedSnapshot.reconfigureItems([clip.id])
      await dataSource.apply(updatedSnapshot, animatingDifferences: true)
      ListCellBackgroundCompatibility.shared.invalidateLayoutIfNeededAfterReconfigure(
        on: collectionView
      )
      collectionView.layoutIfNeeded()

      let updatedCell = collectionView.cellForItem(at: indexPath)
      let updatedHeight = updatedCell?.bounds.height ?? 0
      let rowView = updatedCell?.contentView as? ClipRowContentView
      #expect(updatedHeight > initialHeight)
      #expect(rowView != nil)
      #expect(rowView?.orientationStack.isHidden == false)
      #expect((rowView?.orientationStack.frame.height ?? 0) > 0)
      #expect(rowView?.trimStack.isHidden == false)
      #expect((rowView?.trimStack.frame.height ?? 0) > 0)
    }
  }

  @Test("ClipRowContentConfiguration equality and ClipRowContentView cover thumbnail and reference badges")
  @MainActor
  func clipRowConfigurationAndViewBranches() throws {
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20))
    let thumbnail = renderer.image { context in
      UIColor.systemBlue.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
    }

    let clipWithThumbnail = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/thumb_clip.mov"),
      duration: 8.0,
      thumbnail: thumbnail,
      naturalSize: CGSize(width: 1920, height: 1080),
      preferredTransform: .identity,
      creationDate: nil
    )
    let baselineConfig = ClipRowContentConfiguration(
      orderIndex: 1,
      clip: clipWithThumbnail,
      isOrientationMismatched: false,
      showsReferenceOrientation: true,
      trimImpact: nil
    )
    let identicalConfig = ClipRowContentConfiguration(
      orderIndex: 1,
      clip: clipWithThumbnail,
      isOrientationMismatched: false,
      showsReferenceOrientation: true,
      trimImpact: nil
    )
    let reindexedConfig = ClipRowContentConfiguration(
      orderIndex: 2,
      clip: clipWithThumbnail,
      isOrientationMismatched: false,
      showsReferenceOrientation: false,
      trimImpact: nil
    )

    #expect(baselineConfig == identicalConfig)
    #expect(baselineConfig != reindexedConfig)
    #expect(baselineConfig.hasWarningHighlight == false)

    let contentView = baselineConfig.makeContentView() as? ClipRowContentView
    #expect(contentView != nil)
    contentView?.layoutIfNeeded()
    #expect(contentView?.thumbnailImageView.isHidden == false)
    #expect(contentView?.placeholderIconView.isHidden == true)
    #expect(contentView?.captureTimeLabel.isHidden == true)
    #expect(contentView?.orientationStack.isHidden == false)
    #expect(contentView?.trimStack.isHidden == true)
    #expect(contentView?.accessibilityLabel?.contains("sets output orientation") == true)

    // Reconfigure without thumbnail or orientation badge and verify state updates cleanly.
    let plainClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/plain.mov"),
      duration: 14.0,
      thumbnail: nil,
      naturalSize: CGSize(width: 1920, height: 1080),
      manualTrimRange: ClipTrimRange(start: 2.0, end: 12.0)
    )
    let neutralTrimImpact = ClipTrimImpact(
      clipID: plainClip.id,
      clipPosition: 2,
      originalDuration: 14.0,
      trimmedDuration: 4.0,
      trimmedFraction: 4.0 / 14.0,
      isCompletelyRemoved: false
    )
    let neutralTrimConfig = ClipRowContentConfiguration(
      orderIndex: 2,
      clip: plainClip,
      isOrientationMismatched: false,
      showsReferenceOrientation: false,
      trimImpact: neutralTrimImpact
    )
    #expect(neutralTrimConfig.hasWarningHighlight == false)

    contentView?.configuration = neutralTrimConfig
    contentView?.layoutIfNeeded()
    #expect(contentView?.thumbnailImageView.isHidden == true)
    #expect(contentView?.placeholderIconView.isHidden == false)
    #expect(contentView?.orientationStack.isHidden == true)
    #expect(contentView?.manualTrimStack.isHidden == false)
    #expect(contentView?.manualTrimLabel.text == "0:02–0:12")
    #expect(contentView?.accessibilityLabel?.contains("trimmed to 0:02–0:12") == true)
    #expect(contentView?.trimStack.isHidden == false)
    #expect(contentView?.trimLabel.text == "0:04 trimmed")
    #expect(contentView?.trimLabel.textColor == .secondaryLabel)
    #expect(contentView?.trimIconView.tintColor == .secondaryLabel)
    #expect(contentView?.accessibilityLabel?.contains("0:04 trimmed") == true)

    // Verify shifting a fixed-length trim window triggers snapshot diff reconfiguration.
    let shiftedPlainClip = plainClip.withManualTrim(ClipTrimRange(start: 4.0, end: 14.0))
    let beforeShiftState = ClipListSnapshotState(
      clipState: ShareClipListState(clips: [plainClip]),
      configuration: MergeConfiguration(),
      errorMessage: nil,
      isInteractionDisabled: false,
      isAddingClips: false,
      canAddMoreClips: true
    )
    let afterShiftState = ClipListSnapshotState(
      clipState: ShareClipListState(clips: [shiftedPlainClip]),
      configuration: MergeConfiguration(),
      errorMessage: nil,
      isInteractionDisabled: false,
      isAddingClips: false,
      canAddMoreClips: true
    )
    #expect(afterShiftState != beforeShiftState)

    // Verify highlight trim badge renders with sparkles when no manual trim is set,
    // and ClipTrimViewModel pre-positions handles onto the active highlight window.
    let highlightClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/highlight.mov"),
      duration: 14.0,
      naturalSize: CGSize(width: 1920, height: 1080),
      highlightTrimRange: ClipTrimRange(start: 3.0, end: 8.0)
    )
    let highlightConfig = ClipRowContentConfiguration(
      orderIndex: 1,
      clip: highlightClip,
      isOrientationMismatched: false,
      showsReferenceOrientation: false,
      trimImpact: nil
    )
    contentView?.configuration = highlightConfig
    contentView?.layoutIfNeeded()
    #expect(contentView?.manualTrimStack.isHidden == true)
    #expect(contentView?.highlightTrimStack.isHidden == false)
    #expect(contentView?.highlightTrimLabel.text == "0:03–0:08")
    #expect(contentView?.accessibilityLabel?.contains("highlight 0:03–0:08") == true)

    // Verify in-progress highlight analysis, Auto-Trim tail-cut reconciliation, complete removal
    // suppression, and short-clip highlight confirmation on ClipRowContentView.
    let untrimmedHighlightCandidate = plainClip.withManualTrim(nil)
    let analyzingHighlightConfig = ClipRowContentConfiguration(
      orderIndex: 1,
      clip: untrimmedHighlightCandidate,
      isOrientationMismatched: false,
      showsReferenceOrientation: false,
      trimImpact: nil,
      highlightMode: .fiveSeconds,
      isAnalyzingHighlight: true
    )
    contentView?.configuration = analyzingHighlightConfig
    contentView?.layoutIfNeeded()
    #expect(contentView?.highlightTrimStack.isHidden == false)
    #expect(contentView?.highlightTrimLabel.text == "Finding highlight…")
    #expect(contentView?.accessibilityLabel?.contains("finding highlight") == true)

    let partialHighlightAutoTrimImpact = ClipTrimImpact(
      clipID: highlightClip.id,
      clipPosition: 2,
      originalDuration: 5.0,
      trimmedDuration: 2.0,
      trimmedFraction: 0.4,
      isCompletelyRemoved: false
    )
    let reconciledHighlightConfig = ClipRowContentConfiguration(
      orderIndex: 2,
      clip: highlightClip,
      isOrientationMismatched: false,
      showsReferenceOrientation: false,
      trimImpact: partialHighlightAutoTrimImpact,
      highlightMode: .fiveSeconds
    )
    contentView?.configuration = reconciledHighlightConfig
    contentView?.layoutIfNeeded()
    #expect(contentView?.highlightTrimStack.isHidden == false)
    #expect(contentView?.highlightTrimLabel.text == "0:03–0:06")
    #expect(contentView?.trimStack.isHidden == false)
    #expect(contentView?.trimLabel.text == "0:02 trimmed")
    #expect(contentView?.accessibilityLabel?.contains("highlight 0:03–0:06") == true)
    #expect(contentView?.accessibilityLabel?.contains("0:02 trimmed") == true)

    let removedHighlightImpact = ClipTrimImpact(
      clipID: highlightClip.id,
      clipPosition: 3,
      originalDuration: 5.0,
      trimmedDuration: 5.0,
      trimmedFraction: 1.0,
      isCompletelyRemoved: true
    )
    let removedHighlightConfig = ClipRowContentConfiguration(
      orderIndex: 3,
      clip: highlightClip,
      isOrientationMismatched: false,
      showsReferenceOrientation: false,
      trimImpact: removedHighlightImpact,
      highlightMode: .fiveSeconds
    )
    contentView?.configuration = removedHighlightConfig
    contentView?.layoutIfNeeded()
    #expect(contentView?.highlightTrimStack.isHidden == true)
    #expect(contentView?.trimStack.isHidden == false)
    #expect(contentView?.trimLabel.text == "Removed by Auto-Trim")

    let shortHighlightClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/short_highlight.mov"),
      duration: 4.0,
      naturalSize: CGSize(width: 1920, height: 1080)
    )
    let shortHighlightConfig = ClipRowContentConfiguration(
      orderIndex: 1,
      clip: shortHighlightClip,
      isOrientationMismatched: false,
      showsReferenceOrientation: false,
      trimImpact: nil,
      highlightMode: .fiveSeconds
    )
    contentView?.configuration = shortHighlightConfig
    contentView?.layoutIfNeeded()
    #expect(contentView?.highlightTrimStack.isHidden == false)
    #expect(contentView?.highlightTrimLabel.text == "0:00–0:04")

    let shortAutoTrimmedConfig = ClipRowContentConfiguration(
      orderIndex: 2,
      clip: shortHighlightClip,
      isOrientationMismatched: false,
      showsReferenceOrientation: false,
      trimImpact: ClipTrimImpact(
        clipID: shortHighlightClip.id,
        clipPosition: 2,
        originalDuration: 4.0,
        trimmedDuration: 1.0,
        trimmedFraction: 0.25,
        isCompletelyRemoved: false
      ),
      highlightMode: .fiveSeconds
    )
    contentView?.configuration = shortAutoTrimmedConfig
    contentView?.layoutIfNeeded()
    #expect(contentView?.highlightTrimStack.isHidden == false)
    #expect(contentView?.highlightTrimLabel.text == "0:00–0:03")
    #expect(contentView?.trimStack.isHidden == false)
    #expect(contentView?.trimLabel.text == "0:01 trimmed")

    let trimVM = ClipTrimViewModel(clip: highlightClip)
    #expect(trimVM.startSeconds == 3.0)
    #expect(trimVM.endSeconds == 8.0)
    #expect(trimVM.playbackSpeed == .normal)
    #expect(abs(trimVM.keptOutputDuration - 5.0) < 0.001)
    trimVM.setPlaybackSpeed(.double)
    #expect(trimVM.playbackSpeed == .double)
    #expect(abs(trimVM.startSeconds - 0.5) < 0.001)
    #expect(abs(trimVM.endSeconds - 10.5) < 0.001)
    #expect(abs(trimVM.keptOutputDuration - 5.0) < 0.001)
    #expect(trimVM.resolvedManualTrimRange == nil)
    trimVM.updateStart(4.0)
    #expect(trimVM.resolvedManualTrimRange == ClipTrimRange(start: 4.0, end: 10.5))
    trimVM.stopAndReleasePlayer()
    #expect(
      afterShiftState.reconfiguredRows(
        comparedTo: beforeShiftState,
        previousRowIDs: Set(beforeShiftState.rowIdentifiers)
      ) == [.clip(plainClip.id)]
    )

    // Verify ClipTrimScrubberMath clamping and ClipTrimView hosting.
    #expect(
      ClipTrimScrubberMath.clampedStart(9.5, currentEnd: 10.0, untrimmedDuration: 10.0) == 9.0
    )
    #expect(
      ClipTrimScrubberMath.clampedEnd(1.5, currentStart: 1.0, untrimmedDuration: 10.0) == 2.0
    )
    #expect(
      abs(ClipTrimScrubberMath.time(forHorizontalOffset: 100, trackWidth: 200, untrimmedDuration: 10.0) - 5.0)
        < 0.001
    )
    #expect(
      abs(ClipTrimScrubberMath.horizontalOffset(forTime: 2.5, trackWidth: 200, untrimmedDuration: 10.0) - 50.0)
        < 0.001
    )
    #expect(ClipTrimScrubberMath.sampleTimes(count: 12, untrimmedDuration: 10.0).count == 8)
    expectRendersSafely(
      ClipTrimView(clip: plainClip, onCancel: {}, onApply: { _ in }),
      in: CGSize(width: 390, height: 844)
    )

    // Verify ClipStampContent, ClipStampRenderer, and ReverseGeocoderCompatibility formatting.
    #expect(ClipStampContent(creationDate: nil, placeName: nil) == nil)
    #expect(ClipStampContent(creationDate: nil, placeName: "   ") == nil)

    let dateOnly = try #require(
      ClipStampContent(
        creationDate: Date(timeIntervalSince1970: 1_766_620_800),
        placeName: "  ",
        locale: Locale(identifier: "en_US")
      )
    )
    #expect(dateOnly.dateLine != nil)
    #expect(dateOnly.locationLine == nil)

    let locationOnly = try #require(
      ClipStampContent(creationDate: nil, placeName: "San Diego, CA")
    )
    #expect(locationOnly.dateLine == nil)
    #expect(locationOnly.locationLine == "San Diego, CA")

    let combined = try #require(
      ClipStampContent(
        creationDate: Date(timeIntervalSince1970: 1_766_620_800),
        placeName: "San Diego, CA",
        locale: Locale(identifier: "en_US")
      )
    )
    let stampImage = try #require(
      ClipStampRenderer.overlayImage(for: combined, outputSize: CGSize(width: 1080, height: 1920))
    )
    #expect(stampImage.extent.width > 0)
    #expect(stampImage.extent.height > 0)
    #expect(stampImage.extent.minX > 0)
    #expect(stampImage.extent.minY > 0)
    #expect(stampImage.extent.maxX < 1080)
    #expect(stampImage.extent.maxY < 1920)

    #expect(
      ReverseGeocoderCompatibility.formattedPlaceName(
        locality: "San Diego",
        subLocality: "La Jolla",
        administrativeArea: "CA",
        country: "United States"
      ) == "San Diego, CA"
    )
    #expect(
      ReverseGeocoderCompatibility.formattedPlaceName(
        locality: "Singapore",
        subLocality: nil,
        administrativeArea: "Singapore",
        country: "Singapore"
      ) == "Singapore"
    )
    #expect(
      ReverseGeocoderCompatibility.formattedPlaceName(
        locality: nil,
        subLocality: "Shibuya",
        administrativeArea: "Tokyo",
        country: "Japan"
      ) == "Shibuya, Tokyo"
    )
    #expect(
      ReverseGeocoderCompatibility.formattedPlaceName(
        locality: nil,
        subLocality: nil,
        administrativeArea: nil,
        country: "Iceland"
      ) == "Iceland"
    )

    // Reconfigure with a heavy/single-clip warning trim impact and verify amber warning styling.
    let heavyTrimImpact = ClipTrimImpact(
      clipID: plainClip.id,
      clipPosition: 2,
      originalDuration: 14.0,
      trimmedDuration: 8.0,
      trimmedFraction: 8.0 / 14.0,
      isCompletelyRemoved: false
    )
    let heavyTrimConfig = ClipRowContentConfiguration(
      orderIndex: 2,
      clip: plainClip,
      isOrientationMismatched: false,
      showsReferenceOrientation: false,
      trimImpact: heavyTrimImpact
    )
    #expect(heavyTrimConfig.hasWarningHighlight == true)

    contentView?.configuration = heavyTrimConfig
    contentView?.layoutIfNeeded()
    #expect(contentView?.trimStack.isHidden == false)
    #expect(contentView?.trimLabel.text == "0:08 trimmed")
    #expect(contentView?.trimLabel.textColor == .systemOrange)
    #expect(contentView?.trimIconView.tintColor == .systemOrange)
    #expect(contentView?.accessibilityLabel?.contains("0:08 trimmed") == true)
  }

  @Test("BannerContentView renders title/message variants, pill actions, and accessibility layout")
  @MainActor
  func bannerContentViewVariantsAndActions() async throws {
    try await TestWindowSceneCoordinator.withExclusiveAccess {
      var prominentTapped = 0
      var secondaryTapped = 0

      let withActionsConfig = BannerContentConfiguration(
        symbolName: "exclamationmark.triangle.fill",
        iconColor: .systemOrange,
        title: "Heavy Auto-Trim",
        message: "Auto-Trim will trim 60% of Clip 2.",
        actions: [
          BannerAction(
            title: "Add Video",
            systemImage: "plus",
            isProminent: true,
            showsActivityIndicator: false,
            isEnabled: true
          ) {
            prominentTapped += 1
          },
          BannerAction(
            title: "Skip Auto-Trim",
            systemImage: "scissors",
            isProminent: false,
            showsActivityIndicator: true,
            isEnabled: false
          ) {
            secondaryTapped += 1
          },
        ]
      )

      let updated = withActionsConfig.updated(
        for: UICellConfigurationState(traitCollection: .current)
      )
      let bannerView = try #require(updated.makeContentView() as? BannerContentView)
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 360, height: 240))
      bannerView.frame = CGRect(x: 0, y: 0, width: 360, height: 140)
      window.addSubview(bannerView)
      window.makeKeyAndVisible()
      defer {
        bannerView.removeFromSuperview()
        window.isHidden = true
      }

      bannerView.layoutIfNeeded()

      #expect(bannerView.titleLabel.isHidden == false)
      #expect(bannerView.titleLabel.text == "Heavy Auto-Trim")
      #expect(bannerView.messageLabel.text == "Auto-Trim will trim 60% of Clip 2.")
      #expect(bannerView.actionsStack.isHidden == false)
      #expect(bannerView.actionsStack.arrangedSubviews.count == 2)
      #expect(bannerView.isAccessibilityElement == false)
      #expect(bannerView.accessibilityLabel == nil)

      if #available(iOS 17, *) {
        bannerView.traitOverrides.preferredContentSizeCategory = .accessibilityLarge
        bannerView.updateTraitsIfNeeded()
        bannerView.setNeedsLayout()
        bannerView.layoutIfNeeded()
        #expect(bannerView.actionsStack.axis == .vertical)
        #expect(bannerView.actionsStack.alignment == .leading)

        bannerView.traitOverrides.preferredContentSizeCategory = .large
        bannerView.updateTraitsIfNeeded()
        bannerView.setNeedsLayout()
        bannerView.layoutIfNeeded()
        #expect(bannerView.actionsStack.axis == .horizontal)
        #expect(bannerView.actionsStack.alignment == .center)
      }

      let buttons = bannerView.actionsStack.arrangedSubviews.compactMap { $0 as? UIButton }
      #expect(buttons.count == 2)
      #expect(buttons[0].isEnabled == true)
      #expect(buttons[1].isEnabled == false)
      buttons[0].sendActions(for: .primaryActionTriggered)
      #expect(prominentTapped == 1)
      #expect(secondaryTapped == 0)

      // Reconfigure to a titled banner with no actions.
      bannerView.configuration = BannerContentConfiguration(
        symbolName: "exclamationmark.triangle.fill",
        iconColor: .systemOrange,
        title: "Incompatible Orientations",
        message: "1 clip has a different orientation.",
        actions: []
      )
      #expect(bannerView.actionsStack.isHidden == true)
      #expect(bannerView.isAccessibilityElement == true)
      #expect(
        bannerView.accessibilityLabel
          == "Incompatible Orientations. 1 clip has a different orientation."
      )

      // Reconfigure to a message-only error banner (no title, no actions).
      bannerView.configuration = BannerContentConfiguration(
        symbolName: "exclamationmark.triangle.fill",
        iconColor: .systemOrange,
        title: nil,
        message: "Select at least 2 videos to merge.",
        actions: []
      )
      #expect(bannerView.titleLabel.isHidden == true)
      #expect(bannerView.actionsStack.isHidden == true)
      #expect(bannerView.isAccessibilityElement == true)
      #expect(bannerView.accessibilityLabel == "Select at least 2 videos to merge.")
    }
  }

  @Test("ClipPreviewLayout computes aspect-matched preview sizes across orientations")
  func clipPreviewLayoutSizing() {
    let sheetBounds = CGSize(width: 393, height: 750)

    let portraitSize = ClipPreviewLayout.preferredSize(
      forOrientedSize: CGSize(width: 1080, height: 1920),
      in: sheetBounds
    )
    #expect(portraitSize.height > portraitSize.width)
    #expect(portraitSize.width <= ClipPreviewLayout.maxPreviewWidth)
    #expect(portraitSize.height <= 435)

    let landscapeSize = ClipPreviewLayout.preferredSize(
      forOrientedSize: CGSize(width: 1920, height: 1080),
      in: sheetBounds
    )
    #expect(landscapeSize.width > landscapeSize.height)
    #expect(landscapeSize.width == 320)
    #expect(landscapeSize.height == 180)

    let squareSize = ClipPreviewLayout.preferredSize(
      forOrientedSize: CGSize(width: 1080, height: 1080),
      in: sheetBounds
    )
    #expect(squareSize.width == squareSize.height)
    #expect(squareSize.width == 320)

    // Zero or invalid dimensions fall back cleanly to a 16:9 aspect ratio.
    let fallbackSize = ClipPreviewLayout.preferredSize(
      forOrientedSize: .zero,
      in: .zero
    )
    #expect(fallbackSize.width == 320)
    #expect(fallbackSize.height == 180)
  }

  @Test("ClipPreviewViewController configures looping playback and releases player cleanly on disappear")
  @MainActor
  func clipPreviewViewControllerLifecycleAndTeardown() async throws {
    let tempDir = try TestVideoFixtureFactory.makeTempDirectory(named: "ClipPreviewTests")
    defer {
      try? FileManager.default.removeItem(at: tempDir)
    }

    let videoURL = try await TestVideoFixtureFactory.makeVideo(
      in: tempDir,
      filename: "preview_portrait.mov",
      size: CGSize(width: 192, height: 108),
      duration: 1.5,
      transform: CGAffineTransform(rotationAngle: .pi / 2),
      includeAudio: false
    )

    let thumbnail = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 60)).image { context in
      UIColor.systemBlue.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 40, height: 60))
    }

    let portraitClip = ClipItem(
      fileURL: videoURL,
      duration: 1.5,
      thumbnail: thumbnail,
      naturalSize: CGSize(width: 192, height: 108),
      preferredTransform: CGAffineTransform(rotationAngle: .pi / 2)
    )

    let controller = ClipPreviewViewController(
      clip: portraitClip,
      containerSize: CGSize(width: 393, height: 750)
    )
    #expect(controller.preferredContentSize.height > controller.preferredContentSize.width)

    controller.loadViewIfNeeded()
    #expect(controller.posterImageView.image != nil)
    #expect(controller.placeholderIconView.isHidden == true)
    #expect(controller.hasActivePlayer == true)
    #expect(controller.hasPreparedLooper == true)
    #expect(controller.view.accessibilityLabel == "Video preview, duration 0:02")

    performAppearanceTransitionForTesting(on: controller, isAppearing: true)
    #expect(controller.hasActivePlayer == true)

    performAppearanceTransitionForTesting(on: controller, isAppearing: false)
    #expect(controller.hasActivePlayer == false)
    #expect(controller.hasPreparedLooper == false)

    // Without a thumbnail, the fallback video placeholder icon stays visible.
    let noThumbClip = ClipItem(
      fileURL: videoURL,
      duration: 1.5,
      thumbnail: nil,
      naturalSize: CGSize(width: 192, height: 108),
      isMuted: true
    )
    let noThumbController = ClipPreviewViewController(
      clip: noThumbClip,
      containerSize: CGSize(width: 393, height: 750)
    )
    noThumbController.loadViewIfNeeded()
    #expect(noThumbController.placeholderIconView.isHidden == false)
    #expect(noThumbController.view.accessibilityLabel == "Video preview, duration 0:02, muted")
    noThumbController.stopAndReleasePlayer()
    #expect(noThumbController.hasActivePlayer == false)

    // Unbaked Slo-Mo clips with TimeScaledSegment ramps build a time-scaled AVComposition
    // preserving portrait preferredTransform and slowed playback duration.
    let rawSloMoURL = try await TestVideoFixtureFactory.makeVideo(
      in: tempDir,
      filename: "preview_slomo_portrait.mov",
      size: CGSize(width: 192, height: 108),
      duration: 2.0,
      fps: 60,
      transform: CGAffineTransform(rotationAngle: .pi / 2),
      includeAudio: true
    )
    let sloMoSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 0.5, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.5, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 0.5, preferredTimescale: 600),
          duration: CMTime(seconds: 1.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 4.0, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 1.5, preferredTimescale: 600),
          duration: CMTime(seconds: 0.5, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.5, preferredTimescale: 600)
      ),
    ]
    let sloMoClip = ClipItem(
      fileURL: rawSloMoURL,
      duration: 2.0,
      thumbnail: thumbnail,
      naturalSize: CGSize(width: 192, height: 108),
      preferredTransform: CGAffineTransform(rotationAngle: .pi / 2)
    ).updatingScaledSegments(sloMoSegments)

    let unmutedPreviewAsset = await ClipPreviewViewController.makePreviewAsset(for: sloMoClip)
    let unmutedPreviewDuration = try await unmutedPreviewAsset.load(.duration)
    #expect(abs(unmutedPreviewDuration.seconds - 5.0) < 0.05)
    let unmutedVideoTracks = try await unmutedPreviewAsset.loadTracks(withMediaType: .video)
    let unmutedAudioTracks = try await unmutedPreviewAsset.loadTracks(withMediaType: .audio)
    #expect(unmutedVideoTracks.count == 1)
    #expect(unmutedAudioTracks.count == 1)
    let previewTransform = try await unmutedVideoTracks[0].load(.preferredTransform)
    let orientedPreviewRect = CGRect(origin: .zero, size: CGSize(width: 192, height: 108))
      .applying(previewTransform)
    #expect(abs(abs(orientedPreviewRect.height) - 192) < 1.0)

    let mutedPreviewAsset = await ClipPreviewViewController.makePreviewAsset(
      for: sloMoClip.withMuted(true)
    )
    let mutedAudioTracks = try await mutedPreviewAsset.loadTracks(withMediaType: .audio)
    #expect(mutedAudioTracks.isEmpty)

    let sloMoController = ClipPreviewViewController(
      clip: sloMoClip,
      containerSize: CGSize(width: 393, height: 750)
    )
    sloMoController.loadViewIfNeeded()
    #expect(sloMoController.hasActivePlayer == true)
    #expect(sloMoController.hasPreparedLooper == false)
    #expect(sloMoController.view.accessibilityLabel == "Video preview, duration 0:05")
    performAppearanceTransitionForTesting(on: sloMoController, isAppearing: true)
    await pollUntilForTesting(description: "Slo-Mo ClipPreviewViewController looper preparation") {
      return sloMoController.hasPreparedLooper
    }
    #expect(sloMoController.hasPreparedLooper == true)
    performAppearanceTransitionForTesting(on: sloMoController, isAppearing: false)
    #expect(sloMoController.hasActivePlayer == false)
    #expect(sloMoController.hasPreparedLooper == false)

    // Rapid press-and-release before async Slo-Mo composition preparation completes cancels the
    // preparation task cleanly without installing a stale looper or retaining an active player.
    let rapidDismissSloMoController = ClipPreviewViewController(
      clip: sloMoClip,
      containerSize: CGSize(width: 393, height: 750)
    )
    rapidDismissSloMoController.loadViewIfNeeded()
    performAppearanceTransitionForTesting(on: rapidDismissSloMoController, isAppearing: true)
    performAppearanceTransitionForTesting(on: rapidDismissSloMoController, isAppearing: false)
    await Task.yield()
    #expect(rapidDismissSloMoController.hasActivePlayer == false)
    #expect(rapidDismissSloMoController.hasPreparedLooper == false)

    let cancelledPreviewTask = Task<Bool, Never> {
      withUnsafeCurrentTask { currentTask in
        currentTask?.cancel()
      }
      let asset = await ClipPreviewViewController.makePreviewAsset(for: sloMoClip)
      return asset is AVURLAsset
    }
    let fellBackToURLAssetOnCancel = await cancelledPreviewTask.value
    #expect(fellBackToURLAssetOnCancel == true)
  }

  @Test("ClipPreviewViewController, ClipTrimViewModel, and VideoMergeEngine align preview, filmstrip, seeks, loop ticks, and export on non-zero sourceVideoTimeRange.start clips")
  @MainActor
  func nonZeroSourceVideoTimeRangeAlignsPreviewScrubberAndExport() async throws {
    let tempDir = try TestVideoFixtureFactory.makeTempDirectory(named: "OffsetSourceRangeTests")
    defer {
      try? FileManager.default.removeItem(at: tempDir)
    }

    // Build a QuickTime edit-list .mov with:
    // - [0.0s ..< 2.0s] empty video lead-in
    // - [2.0s ..< 4.0s] solid RED active video (first 2.0s of active clip)
    // - [4.0s ..< 6.0s] solid GREEN active video (last 2.0s of active clip)
    // - [0.0s ..< 7.0s] audio track (leaving a 1.0s trailing audio overhang past 6.0s)
    let redURL = try await TestVideoFixtureFactory.makeVideo(
      in: tempDir,
      filename: "red_part.mov",
      size: CGSize(width: 160, height: 90),
      duration: 2.0,
      fps: 10,
      color: .red,
      includeAudio: true
    )
    let greenURL = try await TestVideoFixtureFactory.makeVideo(
      in: tempDir,
      filename: "green_part.mov",
      size: CGSize(width: 160, height: 90),
      duration: 2.0,
      fps: 10,
      color: .green,
      includeAudio: true
    )
    let audioCarrierURL = try await TestVideoFixtureFactory.makeVideo(
      in: tempDir,
      filename: "audio_carrier.mov",
      size: CGSize(width: 160, height: 90),
      duration: 7.0,
      fps: 10,
      color: .blue,
      includeAudio: true
    )

    let redAsset = AVURLAsset(url: redURL)
    let greenAsset = AVURLAsset(url: greenURL)
    let audioCarrierAsset = AVURLAsset(url: audioCarrierURL)
    let redVideo = try #require(try await redAsset.loadTracks(withMediaType: .video).first)
    let greenVideo = try #require(try await greenAsset.loadTracks(withMediaType: .video).first)
    let carrierAudio = try #require(
      try await audioCarrierAsset.loadTracks(withMediaType: .audio).first
    )

    let stagedComposition = AVMutableComposition()
    let stagedVideo = try #require(
      stagedComposition.addMutableTrack(
        withMediaType: .video,
        preferredTrackID: kCMPersistentTrackID_Invalid
      )
    )
    let stagedAudio = try #require(
      stagedComposition.addMutableTrack(
        withMediaType: .audio,
        preferredTrackID: kCMPersistentTrackID_Invalid
      )
    )
    try stagedVideo.insertTimeRange(
      CMTimeRange(start: .zero, duration: CMTime(seconds: 2.0, preferredTimescale: 600)),
      of: redVideo,
      at: CMTime(seconds: 2.0, preferredTimescale: 600)
    )
    try stagedVideo.insertTimeRange(
      CMTimeRange(start: .zero, duration: CMTime(seconds: 2.0, preferredTimescale: 600)),
      of: greenVideo,
      at: CMTime(seconds: 4.0, preferredTimescale: 600)
    )
    try stagedAudio.insertTimeRange(
      CMTimeRange(start: .zero, duration: CMTime(seconds: 7.0, preferredTimescale: 600)),
      of: carrierAudio,
      at: .zero
    )

    let editListURL = tempDir.appendingPathComponent("edit_list_offset.mov")
    try await VideoAssetExporter.shared.export(
      composition: stagedComposition,
      presetName: AVAssetExportPresetPassthrough,
      videoComposition: nil,
      audioMix: nil,
      timeRange: nil,
      outputURL: editListURL,
      fileType: .mov,
      onProgress: { _ in }
    )

    let engine = VideoMergeEngine()
    let extensionItem = NSExtensionItem()
    extensionItem.attachments = [
      NSItemProvider(item: editListURL as NSSecureCoding, typeIdentifier: "com.apple.quicktime-movie"),
    ]
    let loadedClips = try await engine.loadClips(from: [extensionItem])
    defer {
      engine.cleanupTemporaryFiles(for: loadedClips)
    }

    let offsetClip = try #require(loadedClips.first)
    #expect(abs(offsetClip.sourceVideoTimeRange.start.seconds - 2.0) < 0.05)
    #expect(abs(offsetClip.untrimmedDuration - 4.0) < 0.1)

    // 1. Untrimmed and trimmed ClipPreviewViewController loop bounds anchor to [2.0s ..< 6.0s]
    // (never looping [0.0s ..< 2.0s] empty lead-in or [6.0s ..< 7.0s] trailing overhang).
    let untrimmedPreviewController = ClipPreviewViewController(
      clip: offsetClip,
      containerSize: CGSize(width: 393, height: 750)
    )
    untrimmedPreviewController.loadViewIfNeeded()
    let untrimmedLoopRange = try #require(untrimmedPreviewController.activeLoopTimeRange)
    #expect(abs(untrimmedLoopRange.start.seconds - 2.0) < 0.05)
    #expect(abs(untrimmedLoopRange.duration.seconds - 4.0) < 0.1)
    untrimmedPreviewController.stopAndReleasePlayer()

    let manualTrim = ClipTrimRange(start: 1.5, end: 3.5)
    let trimmedOffsetClip = offsetClip.withManualTrim(manualTrim)
    let trimmedPreviewController = ClipPreviewViewController(
      clip: trimmedOffsetClip,
      containerSize: CGSize(width: 393, height: 750)
    )
    trimmedPreviewController.loadViewIfNeeded()
    let trimmedLoopRange = try #require(trimmedPreviewController.activeLoopTimeRange)
    #expect(abs(trimmedLoopRange.start.seconds - 3.5) < 0.05)
    #expect(abs(trimmedLoopRange.duration.seconds - 2.0) < 0.05)
    trimmedPreviewController.stopAndReleasePlayer()

    // Also verify makePreviewAsset across 1x, 2x, and 0.5x Slo-Mo slices [2.0s ..< 6.0s] cleanly.
    let untrimmedPreviewAsset = await ClipPreviewViewController.makePreviewAsset(for: offsetClip)
    let untrimmedPreviewDuration = try await untrimmedPreviewAsset.load(.duration)
    #expect(abs(untrimmedPreviewDuration.seconds - 4.0) < 0.1)

    let spedUp2xPreviewAsset = await ClipPreviewViewController.makePreviewAsset(
      for: trimmedOffsetClip.withPlaybackSpeed(.double)
    )
    let spedUp2xDuration = try await spedUp2xPreviewAsset.load(.duration)
    #expect(abs(spedUp2xDuration.seconds - 1.0) < 0.08)

    let sloMoOffsetClip = offsetClip.updatingScaledSegments([
      TimeScaledSegment(
        sourceRange: offsetClip.sourceVideoTimeRange,
        targetDuration: CMTime(seconds: 8.0, preferredTimescale: 600)
      ),
    ]).withManualTrim(ClipTrimRange(start: 3.0, end: 7.0))
    let sloMoPreviewAsset = await ClipPreviewViewController.makePreviewAsset(for: sloMoOffsetClip)
    let sloMoPreviewDuration = try await sloMoPreviewAsset.load(.duration)
    #expect(abs(sloMoPreviewDuration.seconds - 4.0) < 0.1)

    // 2. ClipTrimViewModel anchors filmstrip thumbnails, seeks, and periodic playback ticks to
    // [2.0s ..< 6.0s] across 1x and 2x speeds.
    let trimVM = ClipTrimViewModel(clip: offsetClip)
    let sourceSampleTimes = trimVM.filmstripSourceTimes
    #expect(sourceSampleTimes.count == 8)
    #expect(
      sourceSampleTimes.allSatisfy { sample in
        return sample.seconds >= 2.0 && sample.seconds <= 6.0
      } == true
    )

    trimVM.prepareMediaIfNeeded()
    await pollUntilForTesting(description: "ClipTrimViewModel filmstrip thumbnails for offset clip") {
      return trimVM.thumbnails.count == 8
    }

    let firstThumbRGB = dominantRGBForOffsetTest(in: trimVM.thumbnails[0])
    let lastThumbRGB = dominantRGBForOffsetTest(in: trimVM.thumbnails[7])
    #expect(firstThumbRGB.red > firstThumbRGB.green + 40)
    #expect(lastThumbRGB.green > lastThumbRGB.red + 40)

    trimVM.beginScrubbing()
    trimVM.updateStart(1.5)
    trimVM.updateEnd(3.5)
    trimVM.endScrubbing()
    trimVM.setPlaybackSpeed(.double)

    #expect(abs(trimVM.sourceMediaTime(forClipOffset: trimVM.startSeconds).seconds - 3.5) < 0.05)
    #expect(abs(trimVM.sourceMediaTime(forClipOffset: trimVM.endSeconds).seconds - 5.5) < 0.05)

    // Periodic observer tick reaching endSeconds loops back to startSeconds (1.5s -> source 3.5s).
    let loopTriggerPlayerTime = trimVM.playerTime(forClipOffset: 3.49)
    trimVM.handlePlaybackTick(loopTriggerPlayerTime)
    #expect(abs(trimVM.playheadSeconds - 1.5) < 0.02)

    let savedManualTrim = try #require(trimVM.resolvedManualTrimRange)
    #expect(abs(savedManualTrim.start - 1.5) < 0.02)
    #expect(abs(savedManualTrim.end - 3.5) < 0.02)
    trimVM.stopAndReleasePlayer()

    // 3. VideoMergeEngine export of the saved ClipTrimRange [1.5, 3.5] (0.5s RED + 1.5s GREEN ->
    // source [3.5s ..< 5.5s]) produces the exact same frames previewed in ClipTrimView.
    let exportedURL = tempDir.appendingPathComponent("exported_offset_trim.mov")
    let exportedDuration = try await engine.mergeToFile(
      clips: [offsetClip.withManualTrim(savedManualTrim)],
      configuration: MergeConfiguration(),
      outputURL: exportedURL
    )
    #expect(abs(exportedDuration - 2.0) < 0.1)

    let exportedAsset = AVURLAsset(url: exportedURL)
    let earlyExportThumb = try #require(
      await VideoThumbnailGenerator.shared.generateThumbnail(
        for: exportedAsset,
        at: CMTime(seconds: 0.15, preferredTimescale: 600),
        maximumSize: CGSize(width: 80, height: 80)
      )
    )
    let lateExportThumb = try #require(
      await VideoThumbnailGenerator.shared.generateThumbnail(
        for: exportedAsset,
        at: CMTime(seconds: 1.25, preferredTimescale: 600),
        maximumSize: CGSize(width: 80, height: 80)
      )
    )
    let earlyExportRGB = dominantRGBForOffsetTest(in: earlyExportThumb)
    let lateExportRGB = dominantRGBForOffsetTest(in: lateExportThumb)
    #expect(earlyExportRGB.red > earlyExportRGB.green + 40)
    #expect(lateExportRGB.green > lateExportRGB.red + 40)
  }

  @Test("ClipTrimViewModel isolates 30 Hz playhead ticks from objectWillChange and reuses pre-loaded source assets")
  @MainActor
  func clipTrimViewModelPlayheadIsolationAndPreviewAssetReuse() async throws {
    let tempDir = try TestVideoFixtureFactory.makeTempDirectory(named: "TrimPlayheadIsolationTests")
    defer {
      try? FileManager.default.removeItem(at: tempDir)
    }

    let videoURL = try await TestVideoFixtureFactory.makeVideo(
      in: tempDir,
      filename: "trim_isolation.mov",
      size: CGSize(width: 320, height: 180),
      duration: 4.0,
      fps: 15,
      color: .blue,
      includeAudio: true
    )

    let clip = ClipItem(
      fileURL: videoURL,
      duration: 4.0,
      naturalSize: CGSize(width: 320, height: 180),
      manualTrimRange: ClipTrimRange(start: 0.5, end: 3.5)
    )
    let trimVM = ClipTrimViewModel(clip: clip)
    defer {
      trimVM.stopAndReleasePlayer()
    }

    #expect(abs(trimVM.playheadSeconds - 0.5) < 0.001)
    #expect(abs(trimVM.playheadModel.seconds - 0.5) < 0.001)

    var viewModelWillChangeCount = 0
    var playheadWillChangeCount = 0
    let vmCancellable = trimVM.objectWillChange.sink { _ in
      viewModelWillChangeCount += 1
    }
    let playheadCancellable = trimVM.playheadModel.objectWillChange.sink { _ in
      playheadWillChangeCount += 1
    }
    defer {
      vmCancellable.cancel()
      playheadCancellable.cancel()
    }

    // 1. Simulated 30 Hz periodic playback ticks update playheadModel accurately without
    //    firing ClipTrimViewModel.objectWillChange.
    for tickIndex in 1...15 {
      let tickSeconds = 0.5 + (Double(tickIndex) / 30.0)
      let playerTime = trimVM.playerTime(forClipOffset: tickSeconds)
      trimVM.handlePlaybackTick(playerTime)
      #expect(abs(trimVM.playheadSeconds - tickSeconds) < 0.005)
      #expect(abs(trimVM.playheadModel.seconds - tickSeconds) < 0.005)
    }

    #expect(viewModelWillChangeCount == 0)
    #expect(playheadWillChangeCount == 15)

    // Identical timestamp while paused does not emit redundant playhead invalidations.
    let currentPlayhead = trimVM.playheadSeconds
    trimVM.handlePlaybackTick(trimVM.playerTime(forClipOffset: currentPlayhead))
    #expect(viewModelWillChangeCount == 0)
    #expect(playheadWillChangeCount == 15)

    // 2. Real player preparation + loop wrap-around at endSeconds still keeps viewModel quiet on ticks.
    trimVM.prepareMediaIfNeeded()
    await pollUntilForTesting(description: "ClipTrimViewModel player and thumbnails ready") {
      return trimVM.player != nil && trimVM.thumbnails.count == 8
    }

    let vmChangesAfterPrepare = viewModelWillChangeCount
    let playheadChangesBeforeLoop = playheadWillChangeCount
    trimVM.handlePlaybackTick(trimVM.playerTime(forClipOffset: 3.49))
    #expect(abs(trimVM.playheadSeconds - 0.5) < 0.01)
    #expect(abs(trimVM.playheadModel.seconds - 0.5) < 0.01)
    #expect(viewModelWillChangeCount == vmChangesAfterPrepare)
    #expect(playheadWillChangeCount > playheadChangesBeforeLoop)

    // 3. Scrubbing handle mutations still publish ClipTrimViewModel changes and sync playhead.
    trimVM.beginScrubbing()
    trimVM.updateStart(1.0)
    trimVM.updateEnd(3.0)
    trimVM.endScrubbing(resumingFromStart: false)
    #expect(viewModelWillChangeCount > vmChangesAfterPrepare)
    #expect(abs(trimVM.startSeconds - 1.0) < 0.001)
    #expect(abs(trimVM.endSeconds - 3.0) < 0.001)
    #expect(abs(trimVM.playheadSeconds - 3.0) < 0.001)

    // 4. Pre-loaded sourceAsset overload reuses the passed AVURLAsset directly on untrimmed 1x clips.
    let untrimmedClip = clip.withManualTrim(nil)
    let preloadedAsset = AVURLAsset(url: videoURL)
    let metadata = try #require(
      await ClipPreviewViewController.loadSourceVideoMetadata(
        for: untrimmedClip,
        in: preloadedAsset
      )
    )
    let reusedAsset = await ClipPreviewViewController.makePreviewAsset(
      for: untrimmedClip,
      sourceAsset: preloadedAsset,
      resolvedSourceVideoTimeRange: metadata.resolvedTimeRange,
      preloadedVideoTrack: metadata.videoTrack,
      preloadedAssetDuration: metadata.assetDuration
    )
    #expect(reusedAsset === preloadedAsset)

    let trimmedCompositionAsset = await ClipPreviewViewController.makePreviewAsset(
      for: clip,
      sourceAsset: preloadedAsset,
      resolvedSourceVideoTimeRange: metadata.resolvedTimeRange,
      preloadedVideoTrack: metadata.videoTrack,
      preloadedAssetDuration: metadata.assetDuration
    )
    #expect((trimmedCompositionAsset is AVComposition) == true)
    let compDuration = try await trimmedCompositionAsset.load(.duration)
    #expect(abs(compDuration.seconds - 3.0) < 0.08)

    expectRendersSafely(
      ClipTrimView(clip: clip, onCancel: {}, onApply: { _ in }),
      in: CGSize(width: 390, height: 844)
    )
  }

  @Test("ClipRowContentView muted badge, MinimumHitAreaButton 44pt target, context menu mute actions, and header Add button work cleanly")
  @MainActor
  func mutedRowContextMenuAndHeaderAddButton() throws {
    let baseClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/mute_test.mov"),
      duration: 9.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let mutedClip = baseClip.withMuted(true)

    let unmutedConfig = ClipRowContentConfiguration(
      orderIndex: 1,
      clip: baseClip,
      isOrientationMismatched: false,
      showsReferenceOrientation: false,
      trimImpact: nil
    )
    let mutedConfig = ClipRowContentConfiguration(
      orderIndex: 1,
      clip: mutedClip,
      isOrientationMismatched: false,
      showsReferenceOrientation: false,
      trimImpact: nil
    )
    #expect(unmutedConfig != mutedConfig)

    let rowView = try #require(unmutedConfig.makeContentView() as? ClipRowContentView)
    #expect(rowView.mutedStack.isHidden == true)

    rowView.configuration = mutedConfig
    rowView.layoutIfNeeded()
    #expect(rowView.mutedStack.isHidden == false)
    #expect(rowView.mutedLabel.text == "Muted")
    #expect(rowView.accessibilityLabel?.contains("muted") == true)

    // Verify MinimumHitAreaButton expands compact visual bounds out to 44x44pt.
    let button = MinimumHitAreaButton(frame: CGRect(x: 0, y: 0, width: 52, height: 24))
    #expect(button.point(inside: CGPoint(x: 26, y: -9), with: nil) == true)
    #expect(button.point(inside: CGPoint(x: 26, y: 33), with: nil) == true)
    #expect(button.point(inside: CGPoint(x: 26, y: -15), with: nil) == false)

    // Verify ClipListCollectionViewController context menu and header Add button configuration.
    let controller = ClipListCollectionViewController()
    controller.loadViewIfNeeded()

    let unmutedMenu = controller.makeContextMenu(for: baseClip)
    let unmutedActions = unmutedMenu.children.compactMap { $0 as? UIAction }
    #expect(unmutedActions.map(\.title) == ["Trim Clip…", "Mute Clip", "Remove Clip"])
    #expect(unmutedActions[0].attributes.contains(.disabled) == false)
    let unmutedSpeedMenu = try #require(
      unmutedMenu.children.compactMap { $0 as? UIMenu }.first
    )
    #expect(unmutedSpeedMenu.title == "Speed")
    let unmutedSpeedActions = unmutedSpeedMenu.children.compactMap { $0 as? UIAction }
    #expect(unmutedSpeedActions.map(\.title) == ["1×", "1.5×", "2×"])
    #expect(unmutedSpeedActions.map(\.state) == [.on, .off, .off])

    let fastClip = baseClip.withPlaybackSpeed(.double)
    let fastMenu = controller.makeContextMenu(for: fastClip)
    let fastSpeedMenu = try #require(fastMenu.children.compactMap { $0 as? UIMenu }.first)
    #expect(fastSpeedMenu.title == "Speed (2×)")
    let fastSpeedActions = fastSpeedMenu.children.compactMap { $0 as? UIAction }
    #expect(fastSpeedActions.map(\.state) == [.off, .off, .on])
    #expect(UIImage(systemName: SystemSymbolCompatibility.shared.playbackSpeed) != nil)

    let fastConfig = ClipRowContentConfiguration(
      orderIndex: 1,
      clip: fastClip,
      isOrientationMismatched: false,
      showsReferenceOrientation: false,
      trimImpact: nil
    )
    rowView.configuration = fastConfig
    rowView.layoutIfNeeded()
    #expect(rowView.speedStack.isHidden == false)
    #expect(rowView.speedLabel.text == "2×")
    #expect(rowView.accessibilityLabel?.contains("2× speed") == true)

    let normalConfig = ClipRowContentConfiguration(
      orderIndex: 1,
      clip: baseClip,
      isOrientationMismatched: false,
      showsReferenceOrientation: false,
      trimImpact: nil
    )
    rowView.configuration = normalConfig
    rowView.layoutIfNeeded()
    #expect(rowView.speedStack.isHidden == true)

    // Reconciling Auto-Trim tail cut on a 2x highlight clip scales output trim back to source seconds.
    let spedHighlightClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/sped_highlight.mov"),
      duration: 20.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      playbackSpeed: .double,
      highlightTrimRange: ClipTrimRange(start: 2.0, end: 12.0)
    )
    let spedAutoTrimImpact = ClipTrimImpact(
      clipID: spedHighlightClip.id,
      clipPosition: 1,
      originalDuration: 5.0,
      trimmedDuration: 1.0,
      trimmedFraction: 0.2,
      isCompletelyRemoved: false
    )
    let spedHighlightConfig = ClipRowContentConfiguration(
      orderIndex: 1,
      clip: spedHighlightClip,
      isOrientationMismatched: false,
      showsReferenceOrientation: false,
      trimImpact: spedAutoTrimImpact,
      highlightMode: .fiveSeconds
    )
    #expect(spedHighlightConfig.highlightBadgeText == "0:02–0:10")

    let trimmedClip = baseClip.withManualTrim(ClipTrimRange(start: 1.0, end: 3.0))
    let trimmedMenu = controller.makeContextMenu(for: trimmedClip)
    let trimmedActions = trimmedMenu.children.compactMap { $0 as? UIAction }
    #expect(trimmedActions.map(\.title) == ["Trim Clip…", "Reset Trim", "Mute Clip", "Remove Clip"])

    let tooShortClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/too_short.mov"),
      duration: 0.8,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let shortMenu = controller.makeContextMenu(for: tooShortClip)
    let shortActions = shortMenu.children.compactMap { $0 as? UIAction }
    #expect(shortActions[0].title == "Trim Clip…")
    #expect(shortActions[0].attributes.contains(.disabled) == true)

    let mutedMenu = controller.makeContextMenu(for: mutedClip)
    let mutedActions = mutedMenu.children.compactMap { $0 as? UIAction }
    #expect(mutedActions.map(\.title) == ["Trim Clip…", "Unmute Clip", "Remove Clip"])

    let secondClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/mute_test_2.mov"),
      duration: 4.5,
      naturalSize: CGSize(width: 1080, height: 1920),
      isMuted: true
    )
    var clipState = ShareClipListState(clips: [baseClip, secondClip])
    var addTapped = 0
    let heavyTrimConfiguration = MergeConfiguration(
      autoTrimEnabled: true,
      autoTrimInterval: .fiveSeconds
    )
    let representableWithCapacity = ClipListCollectionView(
      clipState: clipState,
      configuration: heavyTrimConfiguration,
      errorMessage: nil,
      isInteractionDisabled: false,
      isAddingClips: false,
      isScrollDisabled: false,
      canAddMoreClips: true,
      onReorder: { _ in },
      onRemove: { _ in },
      onToggleMute: { _ in },
      onAddClips: { addTapped += 1 }
    )
    controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
    controller.apply(representableWithCapacity)
    controller.view.layoutIfNeeded()

    // Heavy Auto-Trim warning banner renders without an inline Add Video pill since + Add is in the header.
    let collectionView = try #require(
      controller.view.subviews.compactMap { $0 as? UICollectionView }.first
    )
    collectionView.layoutIfNeeded()
    let warningCell = try #require(
      collectionView.cellForItem(at: IndexPath(item: 0, section: 0)) as? UICollectionViewListCell
    )
    let warningBannerConfig = try #require(
      warningCell.contentConfiguration as? BannerContentConfiguration
    )
    #expect(warningBannerConfig.title == "Heavy Auto-Trim")
    #expect(warningBannerConfig.actions.isEmpty == true)

    let headerCell = UICollectionViewListCell()
    controller.configureClipsSectionHeader(headerCell)
    #expect(headerCell.accessories.count == 1)

    if case .customView(let customView) = headerCell.accessories.first?.accessoryType,
      let addButton = customView as? UIButton
    {
      #expect(addButton.accessibilityLabel == "Add Clips")
      addButton.sendActions(for: .primaryActionTriggered)
      #expect(addTapped == 1)
    } else {
      Issue.record("Expected trailing Add Clips custom view accessory on section header")
    }

    // At max capacity, the trailing Add accessory hides cleanly.
    _ = clipState.removeClip(withID: secondClip.id)
    let fullRepresentable = ClipListCollectionView(
      clipState: clipState,
      configuration: MergeConfiguration(),
      errorMessage: nil,
      isInteractionDisabled: false,
      isAddingClips: false,
      isScrollDisabled: false,
      canAddMoreClips: false,
      onReorder: { _ in },
      onRemove: { _ in },
      onToggleMute: { _ in },
      onAddClips: {}
    )
    controller.apply(fullRepresentable)
    controller.configureClipsSectionHeader(headerCell)
    #expect(headerCell.accessories.isEmpty == true)
  }

  @Test("VideoCompositionBuilder configures HDR HLG and SDR BT.709 color spaces and MontagePreviewViewModel releases player cleanly")
  @MainActor
  func hdrColorSpacesAndMontagePreviewLifecycle() async throws {
    let dir = try TestVideoFixtureFactory.makeTempDirectory(named: "HDRPreviewCompatibilityTests")
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let hdrURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "hdr_sample.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.0,
      isHDRHLG: true
    )
    let asset = AVURLAsset(url: hdrURL)
    let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let formats = try await track.load(.formatDescriptions)
    #expect(VideoColorProfile.detect(from: formats) == .hdrHLG)
    #expect(VideoColorProfile.hdrHLG.isHDR == true)
    #expect(VideoColorProfile.hdrPQ.isHDR == true)
    #expect(VideoColorProfile.sdr.isHDR == false)

    let builder = VideoCompositionBuilder.shared
    let range = CMTimeRange(start: .zero, duration: CMTime(seconds: 1.0, preferredTimescale: 600))
    let layer = builder.makeLayerInstruction(track: track, transform: .identity, at: .zero)
    let instruction = builder.makeVideoInstruction(
      timeRange: range,
      backgroundColor: CGColor(red: 0, green: 0, blue: 0, alpha: 1),
      layerInstructions: [layer]
    )

    let hdrComp = builder.makeVideoComposition(
      renderSize: CGSize(width: 160, height: 90),
      frameDuration: CMTime(value: 1, timescale: 30),
      instructions: [instruction],
      colorSpace: .hdrHLG
    )
    #expect(hdrComp.colorPrimaries == AVVideoColorPrimaries_ITU_R_2020)
    #expect(hdrComp.colorTransferFunction == AVVideoTransferFunction_ITU_R_2100_HLG)
    #expect(hdrComp.colorYCbCrMatrix == AVVideoYCbCrMatrix_ITU_R_2020)

    let sdrComp = builder.makeVideoComposition(
      renderSize: CGSize(width: 160, height: 90),
      frameDuration: CMTime(value: 1, timescale: 30),
      instructions: [instruction],
      colorSpace: .sdrBT709
    )
    #expect(sdrComp.colorPrimaries == AVVideoColorPrimaries_ITU_R_709_2)
    #expect(sdrComp.colorTransferFunction == AVVideoTransferFunction_ITU_R_709_2)
    #expect(sdrComp.colorYCbCrMatrix == AVVideoYCbCrMatrix_ITU_R_709_2)

    let previewModel = MontagePreviewViewModel {
      AVPlayerItem(url: hdrURL)
    }
    #expect(previewModel.isLoading == true)
    await previewModel.loadPreviewIfNeeded()
    #expect(previewModel.isLoading == false)
    #expect(previewModel.player != nil)
    #expect(previewModel.errorMessage == nil)

    // Presenting a full-screen controller over MontagePreviewView must keep the active AVPlayer
    // and its AVPlayerItem alive, while dismissing the preview sheet itself releases the player.
    await TestWindowSceneCoordinator.withExclusiveAccess {
      let window: UIWindow
      if let windowScene = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .first
      {
        window = UIWindow(windowScene: windowScene)
      } else {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      }

      let rootController = UIViewController()
      window.rootViewController = rootController
      window.makeKeyAndVisible()
      rootController.loadViewIfNeeded()
      rootController.view.layoutIfNeeded()
      defer {
        window.isHidden = true
        window.rootViewController = nil
      }

      let previewHosting = UIHostingController(
        rootView: MontagePreviewView(
          previewModel: previewModel,
          durationLabel: "0:01",
          onDismiss: {}
        )
      )
      await presentForTesting(previewHosting, from: rootController)
      previewHosting.view.layoutIfNeeded()

      let fullScreenOverlay = UIViewController()
      fullScreenOverlay.modalPresentationStyle = .fullScreen
      await presentForTesting(fullScreenOverlay, from: previewHosting)

      #expect(previewModel.player != nil)
      #expect(previewModel.player?.currentItem != nil)

      await dismissForTesting(fullScreenOverlay)
      #expect(previewModel.player != nil)
      #expect(previewModel.player?.currentItem != nil)

      await dismissForTesting(previewHosting)
      #expect(previewModel.player == nil)
    }
  }

  @Test("Overlapped press-and-hold context-menu dismissal completion keeps the newly presented ClipPreviewViewController player alive")
  @MainActor
  func overlappedContextMenuPreviewDismissalKeepsNewPreviewAlive() async throws {
    let dir = try TestVideoFixtureFactory.makeTempDirectory(
      named: "OverlappedContextMenuPreviewTests"
    )
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let firstURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "preview_one.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.0,
      color: .red
    )
    let secondURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "preview_two.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.0,
      color: .blue
    )

    let firstClip = ClipItem(
      fileURL: firstURL,
      duration: 1.0,
      naturalSize: CGSize(width: 160, height: 90)
    )
    let secondClip = ClipItem(
      fileURL: secondURL,
      duration: 1.0,
      naturalSize: CGSize(width: 160, height: 90)
    )

    let controller = ClipListCollectionViewController()
    controller.loadViewIfNeeded()
    controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
    let representable = ClipListCollectionView(
      clipState: ShareClipListState(clips: [firstClip, secondClip]),
      configuration: MergeConfiguration(),
      errorMessage: nil,
      isInteractionDisabled: false,
      isAddingClips: false,
      isScrollDisabled: false,
      canAddMoreClips: true,
      onReorder: { _ in },
      onRemove: { _ in },
      onToggleMute: { _ in },
      onAddClips: {}
    )
    controller.apply(representable)
    controller.view.layoutIfNeeded()

    let collectionView = try #require(
      controller.view.subviews.compactMap { $0 as? UICollectionView }.first
    )
    collectionView.layoutIfNeeded()

    let firstCell = try #require(
      collectionView.cellForItem(at: IndexPath(item: 0, section: 0))
    )
    let secondCell = try #require(
      collectionView.cellForItem(at: IndexPath(item: 1, section: 0))
    )
    let firstPoint = collectionView.convert(
      CGPoint(x: 24, y: firstCell.contentView.bounds.midY),
      from: firstCell.contentView
    )
    let secondPoint = collectionView.convert(
      CGPoint(x: 24, y: secondCell.contentView.bounds.midY),
      from: secondCell.contentView
    )

    // 1. Present Clip 1's context-menu preview, begin dismissing it with an in-flight animator,
    // then open Clip 2's preview BEFORE Clip 1's dismissal animator completes.
    let firstConfig = try #require(
      controller.collectionView(
        collectionView,
        contextMenuConfigurationForItemAt: IndexPath(item: 0, section: 0),
        point: firstPoint
      )
    )
    let firstPreview = controller.instantiatePreviewController(
      for: firstConfig,
      clip: firstClip
    )
    firstPreview.loadViewIfNeeded()
    performAppearanceTransitionForTesting(on: firstPreview, isAppearing: true)
    #expect(firstPreview.hasActivePlayer == true)
    #expect(controller.currentPreviewController === firstPreview)

    let firstDismissAnimator = MockContextMenuInteractionAnimator()
    controller.collectionView(
      collectionView,
      willEndContextMenuInteraction: firstConfig,
      animator: firstDismissAnimator
    )
    #expect(firstPreview.hasActivePlayer == false)

    let secondConfig = try #require(
      controller.collectionView(
        collectionView,
        contextMenuConfigurationForItemAt: IndexPath(item: 1, section: 0),
        point: secondPoint
      )
    )
    let secondPreview = controller.instantiatePreviewController(
      for: secondConfig,
      clip: secondClip
    )
    secondPreview.loadViewIfNeeded()
    performAppearanceTransitionForTesting(on: secondPreview, isAppearing: true)
    #expect(secondPreview.hasActivePlayer == true)
    #expect(controller.currentPreviewController === secondPreview)

    // Firing the delayed dismissal completion from Clip 1 must NOT stop or clear Clip 2's player.
    firstDismissAnimator.runCompletions()
    #expect(secondPreview.hasActivePlayer == true)
    #expect(controller.currentPreviewController === secondPreview)

    // 2. Re-pressing Clip 2 while Clip 2's previous menu is still animating out also keeps the
    // new Clip 2 preview controller's player alive.
    let secondDismissAnimator = MockContextMenuInteractionAnimator()
    let reopenedSecondConfig = try #require(
      controller.collectionView(
        collectionView,
        contextMenuConfigurationForItemAt: IndexPath(item: 1, section: 0),
        point: secondPoint
      )
    )
    let reopenedSecondPreview = controller.instantiatePreviewController(
      for: reopenedSecondConfig,
      clip: secondClip
    )
    #expect(secondPreview.hasActivePlayer == false)
    reopenedSecondPreview.loadViewIfNeeded()
    performAppearanceTransitionForTesting(on: reopenedSecondPreview, isAppearing: true)
    #expect(reopenedSecondPreview.hasActivePlayer == true)

    controller.collectionView(
      collectionView,
      willEndContextMenuInteraction: secondConfig,
      animator: secondDismissAnimator
    )
    secondDismissAnimator.runCompletions()
    #expect(reopenedSecondPreview.hasActivePlayer == true)
    #expect(controller.currentPreviewController === reopenedSecondPreview)

    // Final normal dismissal clears currentPreviewController cleanly.
    let finalDismissAnimator = MockContextMenuInteractionAnimator()
    controller.collectionView(
      collectionView,
      willEndContextMenuInteraction: reopenedSecondConfig,
      animator: finalDismissAnimator
    )
    finalDismissAnimator.runCompletions()
    #expect(reopenedSecondPreview.hasActivePlayer == false)
    #expect(controller.currentPreviewController == nil)
  }

  @Test("Context menu configuration, preview controller, targeted preview, and clip thumbnail deallocate after interaction ends")
  @MainActor
  func contextMenuConfigurationAndPreviewDeallocateAfterInteraction() async throws {
    let dir = try TestVideoFixtureFactory.makeTempDirectory(
      named: "ContextMenuDeallocationTests"
    )
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let videoURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "dealloc_preview.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.0,
      color: .green
    )

    weak var weakConfiguration: UIContextMenuConfiguration?
    weak var weakPreviewController: ClipPreviewViewController?
    weak var weakThumbnail: UIImage?
    weak var weakTargetedPreview: UITargetedPreview?
    weak var weakController: ClipListCollectionViewController?

    try await TestWindowSceneCoordinator.withExclusiveAccess {
      try autoreleasepool {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        let controller = ClipListCollectionViewController()
        weakController = controller
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.loadViewIfNeeded()
        defer {
          window.isHidden = true
          window.rootViewController = nil
        }

        try autoreleasepool {
          let thumbnail = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 48)).image {
            ctx in
            UIColor.systemGreen.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
          }
          weakThumbnail = thumbnail

          let clip = ClipItem(
            fileURL: videoURL,
            duration: 1.0,
            thumbnail: thumbnail,
            naturalSize: CGSize(width: 160, height: 90)
          )
          let representable = ClipListCollectionView(
            clipState: ShareClipListState(clips: [clip]),
            configuration: MergeConfiguration(),
            errorMessage: nil,
            isInteractionDisabled: false,
            isAddingClips: false,
            isScrollDisabled: false,
            canAddMoreClips: true,
            onReorder: { _ in },
            onRemove: { _ in },
            onToggleMute: { _ in },
            onAddClips: {}
          )
          controller.apply(representable)
          window.layoutIfNeeded()

          let collectionView = try #require(
            controller.view.subviews.compactMap { $0 as? UICollectionView }.first
          )
          collectionView.layoutIfNeeded()

          let cell = try #require(collectionView.cellForItem(at: IndexPath(item: 0, section: 0)))
          let pressPoint = collectionView.convert(
            CGPoint(x: 24, y: cell.contentView.bounds.midY),
            from: cell.contentView
          )

          let config = try #require(
            controller.collectionView(
              collectionView,
              contextMenuConfigurationForItemAt: IndexPath(item: 0, section: 0),
              point: pressPoint
            )
          )
          weakConfiguration = config

          let targetedPreview = try #require(
            controller.collectionView(
              collectionView,
              previewForHighlightingContextMenuWithConfiguration: config
            )
          )
          weakTargetedPreview = targetedPreview

          let previewController = controller.instantiatePreviewController(
            for: config,
            clip: clip
          )
          weakPreviewController = previewController
          previewController.loadViewIfNeeded()
          performAppearanceTransitionForTesting(on: previewController, isAppearing: true)
          #expect(previewController.hasActivePlayer == true)

          let dismissAnimator = MockContextMenuInteractionAnimator()
          controller.collectionView(
            collectionView,
            willEndContextMenuInteraction: config,
            animator: dismissAnimator
          )
          dismissAnimator.runCompletions()
          performAppearanceTransitionForTesting(on: previewController, isAppearing: false)
          #expect(previewController.hasActivePlayer == false)
        }

        #expect(weakConfiguration == nil)
        #expect(weakPreviewController == nil)
        #expect(weakTargetedPreview == nil)
      }

      try await Task.sleep(nanoseconds: 50_000_000)
      #expect(weakController == nil)
      #expect(weakThumbnail == nil)
    }
  }

  @Test("LivePhotoVideoExtractor streams paired video chunks and cancels PHAssetResourceDataRequestID in post-bind and pre-bind races while cleaning partial files")
  func livePhotoVideoExtractorCancelsResourceDataRequestAndCleansPartialFiles() async throws {
    let dir = try TestVideoFixtureFactory.makeTempDirectory(
      named: "LivePhotoResourceCancelTests"
    )
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    // 1. Multi-chunk streaming write concatenates chunks directly to disk without retaining buffers.
    let streamExtractor = LivePhotoVideoExtractor(
      providerResourceResolver: { _ in
        return LivePhotoVideoExtractor.PairedVideoResourceHandle(
          rawFilename: "IMG_1111.MOV",
          requestData: { dataHandler, completion in
            dataHandler(Data([0x01, 0x02]))
            dataHandler(Data([0x03, 0x04]))
            completion(nil)
            return 11
          }
        )
      },
      cancelDataRequestHandler: { _ in }
    )
    let streamed = try await streamExtractor.extractPairedVideo(
      from: NSItemProvider(),
      assetLocalIdentifier: nil,
      allowPhotoLibraryFallback: false,
      index: 0,
      destinationDirectory: dir
    )
    #expect(streamed.copiedURL.lastPathComponent == "00_IMG_1111.MOV")
    #expect(streamed.originalFilename == "IMG_1111.MOV")
    #expect(try Data(contentsOf: streamed.copiedURL) == Data([0x01, 0x02, 0x03, 0x04]))

    // 2. Post-bind cancellation during `extractPairedVideo`: cancelling while PhotoKit
    // `requestData` is mid-stream invokes `cancelDataRequest` with the returned request ID and
    // deletes the partial destination file (ignoring late chunk and completion callbacks).
    let postBindCancelledIDs = LockedValue<[PHAssetResourceDataRequestID]>([])
    let lateChunkHandler = LockedValue<(@Sendable (Data) -> Void)?>(nil)
    let lateCompletion = LockedValue<(@Sendable ((any Error)?) -> Void)?>(nil)
    let (writeStartedStream, writeStartedContinuation) = AsyncStream<Void>.makeStream()

    let postBindExtractor = LivePhotoVideoExtractor(
      providerResourceResolver: { _ in
        return LivePhotoVideoExtractor.PairedVideoResourceHandle(
          rawFilename: "IMG_4567.MOV",
          requestData: { dataHandler, completion in
            dataHandler(Data([0x01, 0x02, 0x03]))
            lateChunkHandler.value = dataHandler
            lateCompletion.value = completion
            writeStartedContinuation.yield()
            return 77
          }
        )
      },
      cancelDataRequestHandler: { requestID in
        postBindCancelledIDs.withLock { ids in
          ids.append(requestID)
        }
      }
    )

    let expectedPartialURL = dir.appendingPathComponent("00_IMG_4567.MOV")
    let extractTask = Task {
      try await postBindExtractor.extractPairedVideo(
        from: NSItemProvider(),
        assetLocalIdentifier: "ASSET-LIVE-77",
        allowPhotoLibraryFallback: true,
        index: 0,
        destinationDirectory: dir
      )
    }
    await awaitStreamSignalForTesting(
      from: writeStartedStream,
      description: "LivePhotoVideoExtractor post-bind write start"
    )

    let activeStagingFiles = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter {
      entry in
      if entry.hasPrefix(".livephoto-tmp-"), entry.hasSuffix("-00_IMG_4567.MOV") {
        return true
      } else {
        return false
      }
    }
    #expect(activeStagingFiles.count == 1)
    #expect(FileManager.default.fileExists(atPath: expectedPartialURL.path) == false)

    extractTask.cancel()
    await #expect(throws: CancellationError.self) {
      _ = try await extractTask.value
    }
    #expect(postBindCancelledIDs.value == [77])
    #expect(FileManager.default.fileExists(atPath: expectedPartialURL.path) == false)
    let remainingAfterCancel = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter
    { entry in
      return entry.hasPrefix(".livephoto-tmp-")
    }
    #expect(remainingAfterCancel.isEmpty == true)

    // Late PhotoKit chunk or completion callbacks after cancellation must not recreate the file or
    // double-resume the continuation.
    lateChunkHandler.value?(Data([0xFF]))
    lateCompletion.value?(nil)
    #expect(FileManager.default.fileExists(atPath: expectedPartialURL.path) == false)

    // 3. Pre-bind race via PhotoKit asset fallback: task cancels inside `requestData` before it
    // returns request ID 88; `bind` cancels request 88 immediately and removes the partial file.
    let preBindCancelledIDs = LockedValue<[PHAssetResourceDataRequestID]>([])
    let preBindTaskRef = LockedValue<Task<(copiedURL: URL, originalFilename: String), Error>?>(nil)
    let (preBindProceedStream, preBindProceedContinuation) = AsyncStream<Void>.makeStream()
    let (preBindReadyStream, preBindReadyContinuation) = AsyncStream<Void>.makeStream()

    let preBindExtractor = LivePhotoVideoExtractor(
      providerResourceResolver: { _ in
        throw VideoMergeError.unreadableVideo
      },
      fallbackAssetResourceResolver: { _ in
        return LivePhotoVideoExtractor.PairedVideoResourceHandle(
          rawFilename: "IMG_8899.MOV",
          requestData: { dataHandler, _ in
            dataHandler(Data([0xAA, 0xBB]))
            preBindTaskRef.value?.cancel()
            preBindReadyContinuation.yield()
            return 88
          }
        )
      },
      cancelDataRequestHandler: { requestID in
        preBindCancelledIDs.withLock { ids in
          ids.append(requestID)
        }
      }
    )

    let fallbackPartialURL = dir.appendingPathComponent("01_IMG_8899.MOV")
    let preBindTask = Task {
      var proceedIterator = preBindProceedStream.makeAsyncIterator()
      _ = await proceedIterator.next()
      return try await preBindExtractor.extractPairedVideo(
        from: NSItemProvider(),
        assetLocalIdentifier: "ASSET-LIVE-88",
        allowPhotoLibraryFallback: true,
        index: 1,
        destinationDirectory: dir
      )
    }
    preBindTaskRef.value = preBindTask
    preBindProceedContinuation.yield()

    await awaitStreamSignalForTesting(
      from: preBindReadyStream,
      description: "LivePhotoVideoExtractor pre-bind ready"
    )
    await #expect(throws: CancellationError.self) {
      _ = try await preBindTask.value
    }
    #expect(preBindCancelledIDs.value == [88])
    #expect(FileManager.default.fileExists(atPath: fallbackPartialURL.path) == false)
    let remainingAfterPreBind = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter
    { entry in
      return entry.hasPrefix(".livephoto-tmp-")
    }
    #expect(remainingAfterPreBind.isEmpty == true)
  }

  @Test("LivePhotoVideoExtractor isolates fallback PHAsset output from late callbacks of a cancelled primary PHLivePhoto stream")
  func livePhotoVideoExtractorIsolatesFallbackDestinationFromLatePrimaryCallbacks() async throws {
    let fixtureDir = try TestVideoFixtureFactory.makeTempDirectory(
      named: "LivePhotoFallbackFixture"
    )
    let stagingDir = try TestVideoFixtureFactory.makeTempDirectory(
      named: "LivePhotoFallbackStaging"
    )
    defer {
      try? FileManager.default.removeItem(at: fixtureDir)
      try? FileManager.default.removeItem(at: stagingDir)
    }

    let validVideoURL = try await TestVideoFixtureFactory.makeVideo(
      in: fixtureDir,
      filename: "fallback_valid.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.5,
      color: .green,
      includeAudio: true
    )
    let validVideoData = try Data(contentsOf: validVideoURL)
    #expect(validVideoData.count > 64)

    let firstBoundary = validVideoData.count / 3
    let secondBoundary = (validVideoData.count * 2) / 3
    let fallbackChunk1 = validVideoData.subdata(in: 0..<firstBoundary)
    let fallbackChunk2 = validVideoData.subdata(in: firstBoundary..<secondBoundary)
    let fallbackChunk3 = validVideoData.subdata(in: secondBoundary..<validVideoData.count)

    // Pre-populate a stale placeholder at `destinationURL` to verify atomic staging promotion
    // replaces pre-existing destination files cleanly only upon fallback completion.
    let expectedDestinationURL = stagingDir.appendingPathComponent("00_IMG_9001.MOV")
    try Data([0xDE, 0xAD]).write(to: expectedDestinationURL)

    let cancelledRequestIDs = LockedValue<[PHAssetResourceDataRequestID]>([])
    let latePrimaryChunkHandler = LockedValue<(@Sendable (Data) -> Void)?>(nil)
    let latePrimaryCompletionHandler = LockedValue<(@Sendable ((any Error)?) -> Void)?>(nil)
    let fallbackDataHandlerBox = LockedValue<(@Sendable (Data) -> Void)?>(nil)
    let fallbackCompletionBox = LockedValue<(@Sendable ((any Error)?) -> Void)?>(nil)
    let shouldFailNextChunkWrite = LockedValue(false)
    let (fallbackMidStream, fallbackMidStreamContinuation) = AsyncStream<Void>.makeStream()

    let extractor = LivePhotoVideoExtractor(
      providerResourceResolver: { _ in
        return LivePhotoVideoExtractor.PairedVideoResourceHandle(
          rawFilename: "IMG_9001.MOV",
          requestData: { dataHandler, completion in
            latePrimaryChunkHandler.value = dataHandler
            latePrimaryCompletionHandler.value = completion

            // Write chunk 1 normally, then fail mid-stream on chunk 2 so primary calls
            // `requestBox.cancel()`, aborts its staging file, and throws into PhotoKit fallback.
            dataHandler(Data([0x01, 0x02, 0x03, 0x04]))
            shouldFailNextChunkWrite.value = true
            dataHandler(Data([0xEE, 0xFF]))
            return 101
          }
        )
      },
      fallbackAssetResourceResolver: { localIdentifier in
        #expect(localIdentifier == "ASSET-LIVE-9001")
        return LivePhotoVideoExtractor.PairedVideoResourceHandle(
          rawFilename: "IMG_9001.MOV",
          requestData: { dataHandler, completion in
            fallbackDataHandlerBox.value = dataHandler
            fallbackCompletionBox.value = completion
            dataHandler(fallbackChunk1)
            fallbackMidStreamContinuation.yield()
            return 202
          }
        )
      },
      cancelDataRequestHandler: { requestID in
        cancelledRequestIDs.withLock { ids in
          ids.append(requestID)
        }
      },
      chunkWriteHandler: { fileHandle, chunk in
        if shouldFailNextChunkWrite.value {
          shouldFailNextChunkWrite.value = false
          throw NSError(domain: NSPOSIXErrorDomain, code: Int(EIO))
        }

        try fileHandle.write(contentsOf: chunk)
      }
    )

    let extractTask = Task {
      return try await extractor.extractPairedVideo(
        from: NSItemProvider(),
        assetLocalIdentifier: "ASSET-LIVE-9001",
        allowPhotoLibraryFallback: true,
        index: 0,
        destinationDirectory: stagingDir
      )
    }

    await awaitStreamSignalForTesting(
      from: fallbackMidStream,
      description: "LivePhotoVideoExtractor fallback mid-stream chunk"
    )

    // Primary request 101 failed mid-stream and was cancelled; fallback request 202 is now
    // actively writing to its own unique `.livephoto-tmp-*` staging file.
    #expect(cancelledRequestIDs.value == [101])
    let midStreamStagingFiles = try FileManager.default.contentsOfDirectory(atPath: stagingDir.path)
      .filter { entry in
        return entry.hasPrefix(".livephoto-tmp-")
      }
    #expect(midStreamStagingFiles.count == 1)

    // 1. Fire late PhotoKit chunk and completion callbacks from the cancelled primary request
    // *while* the fallback stream is actively writing.
    latePrimaryChunkHandler.value?(Data([0x99, 0x88]))
    latePrimaryCompletionHandler.value?(
      NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
    )

    // Fallback's active staging file must remain intact.
    let postLateCallbackStagingFiles = try FileManager.default.contentsOfDirectory(
      atPath: stagingDir.path
    ).filter { entry in
      return entry.hasPrefix(".livephoto-tmp-")
    }
    #expect(postLateCallbackStagingFiles == midStreamStagingFiles)

    // Complete the fallback stream and promote its staging file to `00_IMG_9001.MOV`.
    fallbackDataHandlerBox.value?(fallbackChunk2)
    fallbackDataHandlerBox.value?(fallbackChunk3)
    fallbackCompletionBox.value?(nil)

    let extracted = try await extractTask.value
    #expect(extracted.copiedURL == expectedDestinationURL)
    #expect(extracted.originalFilename == "IMG_9001.MOV")

    // 2. Fire additional late callbacks from the cancelled primary request *after* fallback has
    // promoted its output to `destinationURL` and finished.
    latePrimaryChunkHandler.value?(Data([0x77]))
    latePrimaryCompletionHandler.value?(nil)

    #expect(cancelledRequestIDs.value == [101])
    #expect(FileManager.default.fileExists(atPath: extracted.copiedURL.path) == true)
    #expect(try Data(contentsOf: extracted.copiedURL) == validVideoData)

    let leftoverStagingFiles = try FileManager.default.contentsOfDirectory(atPath: stagingDir.path)
      .filter { entry in
        return entry.hasPrefix(".livephoto-tmp-")
      }
    #expect(leftoverStagingFiles.isEmpty == true)

    // Verify the promoted fallback `.mov` file at `destinationURL` loads cleanly via AVFoundation.
    let loadedAsset = AVURLAsset(url: extracted.copiedURL)
    let videoTracks = try await loadedAsset.loadTracks(withMediaType: .video)
    let audioTracks = try await loadedAsset.loadTracks(withMediaType: .audio)
    let loadedDuration = try await loadedAsset.load(.duration)
    #expect(videoTracks.count == 1)
    #expect(audioTracks.count == 1)
    #expect(abs(loadedDuration.seconds - 1.5) < 0.1)
  }

  @Test("LivePhotoVideoExtractor sanitizes missing, empty, slash, dot, backslash, and NUL PHAssetResource filenames into flat staged files with empty originalFilename")
  func livePhotoVideoExtractorSanitizesDegenerateAndPathPrefixedResourceFilenames() async throws {
    let stagingDir = try TestVideoFixtureFactory.makeTempDirectory(
      named: "LivePhotoFilenameSanitization"
    )
    defer {
      try? FileManager.default.removeItem(at: stagingDir)
    }

    let degenerateInputs: [String?] = [
      "",
      nil,
      "/",
      ".",
      "..",
      "   \t\n  ",
      "///",
      "./",
      "../",
      "subdir/..",
      "subdir/.",
      "foo\\bar.mov",
      "IMG_\01234.MOV",
    ]
    let payloadBytes = Data([0x00, 0x00, 0x00, 0x14, 0x66, 0x74, 0x79, 0x70])

    for (index, rawInput) in degenerateInputs.enumerated() {
      #expect(PhotoAssetResourceCompatibility.sanitizedFilename(rawInput) == nil)

      let extractor = LivePhotoVideoExtractor(
        providerResourceResolver: { _ in
          return LivePhotoVideoExtractor.PairedVideoResourceHandle(
            rawFilename: rawInput,
            requestData: { dataHandler, completion in
              dataHandler(payloadBytes)
              completion(nil)
              return PHAssetResourceDataRequestID(index + 1)
            }
          )
        },
        cancelDataRequestHandler: { _ in }
      )

      let extracted = try await extractor.extractPairedVideo(
        from: NSItemProvider(),
        assetLocalIdentifier: nil,
        allowPhotoLibraryFallback: false,
        index: index,
        destinationDirectory: stagingDir
      )
      let expectedFilename = String(format: "%02d_LivePhoto.mov", index)
      #expect(extracted.originalFilename == "")
      #expect(extracted.copiedURL.lastPathComponent == expectedFilename)
      #expect(
        extracted.copiedURL.deletingLastPathComponent().standardizedFileURL
          == stagingDir.standardizedFileURL
      )
      #expect(FileManager.default.fileExists(atPath: extracted.copiedURL.path) == true)
      #expect(try Data(contentsOf: extracted.copiedURL) == payloadBytes)
    }

    // Path-prefixed PHAssetResource filenames strip leading directory components while preserving
    // the real basename in `originalFilename`.
    let pathPrefixedIndex = degenerateInputs.count
    let pathPrefixedExtractor = LivePhotoVideoExtractor(
      providerResourceResolver: { _ in
        return LivePhotoVideoExtractor.PairedVideoResourceHandle(
          rawFilename: "/var/mobile/Media/DCIM/100APPLE/IMG_7788.MOV",
          requestData: { dataHandler, completion in
            dataHandler(payloadBytes)
            completion(nil)
            return 99
          }
        )
      },
      cancelDataRequestHandler: { _ in }
    )
    let pathPrefixedExtracted = try await pathPrefixedExtractor.extractPairedVideo(
      from: NSItemProvider(),
      assetLocalIdentifier: nil,
      allowPhotoLibraryFallback: false,
      index: pathPrefixedIndex,
      destinationDirectory: stagingDir
    )
    #expect(pathPrefixedExtracted.originalFilename == "IMG_7788.MOV")
    #expect(
      pathPrefixedExtracted.copiedURL.lastPathComponent
        == String(format: "%02d_IMG_7788.MOV", pathPrefixedIndex)
    )
    #expect(
      pathPrefixedExtracted.copiedURL.deletingLastPathComponent().standardizedFileURL
        == stagingDir.standardizedFileURL
    )

    let leftoverStagingFiles = try FileManager.default.contentsOfDirectory(atPath: stagingDir.path)
      .filter { entry in
        return entry.hasPrefix(".livephoto-tmp-")
      }
    #expect(leftoverStagingFiles.isEmpty == true)
  }

  @Test("stagedFileComponents and LivePhotoVideoExtractor bound 255-char ASCII, multi-byte CJK, and multi-scalar emoji filenames on grapheme boundaries without truncating originalFilename")
  func stagedFileComponentsBoundsLongUnicodeFilenamesSafely() async throws {
    let stagingDir = try TestVideoFixtureFactory.makeTempDirectory(
      named: "BoundedStagedFilenameTests"
    )
    defer {
      try? FileManager.default.removeItem(at: stagingDir)
    }

    let payloadBytes = Data([0x00, 0x00, 0x00, 0x14, 0x66, 0x74, 0x79, 0x70])

    let longASCIIFilename = String(repeating: "A", count: 251) + ".mov"
    let longCJKFilename = String(repeating: "家族旅行の思い出ビデオ", count: 8) + ".mp4"
    let longEmojiFilename = String(repeating: "👨‍👩‍👧‍👦🎬🏽", count: 12) + ".MOV"
    let overlongExtensionFilename = "clip_with_huge_ext." + String(repeating: "x", count: 80)
    let dotPrefixOverflowFilename = String(repeating: ".", count: 70) + "trailing.mov"

    let cases: [(raw: String, expectedExtension: String)] = [
      (longASCIIFilename, "mov"),
      (longCJKFilename, "mp4"),
      (longEmojiFilename, "MOV"),
      (overlongExtensionFilename, "mov"),
      (dotPrefixOverflowFilename, "mov"),
    ]

    for (index, testCase) in cases.enumerated() {
      let sanitized = try #require(PhotoAssetResourceCompatibility.sanitizedFilename(testCase.raw))
      #expect(sanitized == testCase.raw)

      let components = PhotoAssetResourceCompatibility.stagedFileComponents(
        for: sanitized,
        fallbackBaseName: "LivePhoto"
      )
      #expect(components.fileExtension == testCase.expectedExtension)
      #expect(
        components.baseName.utf16.count
          <= PhotoAssetResourceCompatibility.maxStagedBaseNameUTF16Count
      )
      #expect(
        components.baseName.utf8.count
          <= PhotoAssetResourceCompatibility.maxStagedBaseNameUTF8Count
      )

      // Verify UTF-16 code units contain zero orphaned surrogates and round-trip cleanly.
      let utf16Units = Array(components.baseName.utf16)
      let roundTrippedUTF16 = String(utf16CodeUnits: utf16Units, count: utf16Units.count)
      #expect(roundTrippedUTF16 == components.baseName)
      #expect(components.baseName.contains("\u{FFFD}") == false)

      if testCase.raw == longEmojiFilename {
        // Each "👨‍👩‍👧‍👦🎬🏽" group is 2 Character clusters (11 + 4 = 15 UTF-16 units, 25 + 8 = 33 UTF-8 bytes),
        // so truncation must preserve whole multi-scalar clusters without splitting ZWJ or skin tones.
        for character in components.baseName {
          let isFamilyCluster = character == "👨‍👩‍👧‍👦"
          let isClapperCluster = character == "🎬🏽" || character == "🎬" || character == "🏽"
          #expect(isFamilyCluster || isClapperCluster)
        }
      }

      if testCase.raw == dotPrefixOverflowFilename {
        #expect(components.baseName == "trailing")
      }

      let extractor = LivePhotoVideoExtractor(
        providerResourceResolver: { _ in
          return LivePhotoVideoExtractor.PairedVideoResourceHandle(
            rawFilename: testCase.raw,
            requestData: { dataHandler, completion in
              dataHandler(payloadBytes)
              completion(nil)
              return PHAssetResourceDataRequestID(200 + index)
            }
          )
        },
        cancelDataRequestHandler: { _ in }
      )

      let extracted = try await extractor.extractPairedVideo(
        from: NSItemProvider(),
        assetLocalIdentifier: nil,
        allowPhotoLibraryFallback: false,
        index: index,
        destinationDirectory: stagingDir
      )
      #expect(extracted.originalFilename == testCase.raw)
      #expect(extracted.copiedURL.lastPathComponent.utf16.count < 100)
      #expect(extracted.copiedURL.lastPathComponent.utf8.count < 160)
      #expect(FileManager.default.fileExists(atPath: extracted.copiedURL.path) == true)
      #expect(try Data(contentsOf: extracted.copiedURL) == payloadBytes)
    }

    let remainingTemps = try FileManager.default.contentsOfDirectory(atPath: stagingDir.path)
      .filter { entry in
        return entry.hasPrefix(".livephoto-tmp-")
      }
    #expect(remainingTemps.isEmpty == true)
  }

  @Test("stagedFileComponents preserves container extensions on leading-dot extension-only filenames and strips leading dots from hidden file stems")
  func stagedFileComponentsParsesLeadingDotExtensionOnlyAndHiddenFilenames() async throws {
    let stagingDir = try TestVideoFixtureFactory.makeTempDirectory(
      named: "LeadingDotStagedFilenameTests"
    )
    defer {
      try? FileManager.default.removeItem(at: stagingDir)
    }

    let payloadBytes = Data([0x00, 0x00, 0x00, 0x14, 0x66, 0x74, 0x79, 0x70])
    let oversizedSingleCluster = "a" + String(repeating: "\u{0301}", count: 80) + ".mov"

    let expectedCases: [(raw: String, fallback: String, expectedBase: String, expectedExt: String)] =
      [
        (".mov", "Video", "Video", "mov"),
        ("..mov", "Video", "Video", "mov"),
        (".avi", "Video", "Video", "avi"),
        ("..AVI", "Video", "Video", "AVI"),
        (".ts", "Video", "Video", "ts"),
        (".MP4", "LivePhoto", "LivePhoto", "MP4"),
        (".hidden", "Video", "hidden", "mov"),
        ("..hidden", "Video", "hidden", "mov"),
        (".clip", "LivePhoto", "clip", "mov"),
        (".IMG1234", "Video", "IMG1234", "mov"),
        ("2026.12.19", "Video", "2026.12.19", "mov"),
        ("clip.v1", "Video", "clip.v1", "mov"),
        ("family.1", "Video", "family.1", "mov"),
        ("video.bak", "Video", "video.bak", "mov"),
        (".hidden.v1", "Video", "hidden.v1", "mov"),
        (".hidden_clip.mp4", "Video", "hidden_clip", "mp4"),
        ("..hidden.family.video.MOV", "Video", "hidden.family.video", "MOV"),
        (
          ".overlonginvalidextensiontoken12345",
          "Video",
          "overlonginvalidextensiontoken12345",
          "mov"
        ),
        (oversizedSingleCluster, "LivePhoto", "LivePhoto", "mov"),
      ]

    for recognizedExt in ["mov", "MOV", "mp4", "MP4", "m4v", "3gp", "3g2", "avi", "AVI", "ts", "mts", "m2ts"] {
      #expect(PhotoAssetResourceCompatibility.isRecognizedAudiovisualExtension(recognizedExt))
      #expect(PhotoAssetResourceCompatibility.isRecognizedMediaStemExtension(recognizedExt))
    }

    for nonAudiovisualExt in ["hidden", "clip", "IMG1234", "19", "v1", "1", "bak", "heic", "jpg", "png", ""] {
      #expect(
        PhotoAssetResourceCompatibility.isRecognizedAudiovisualExtension(nonAudiovisualExt) == false
      )
    }

    for stillImageExt in ["heic", "HEIC", "heif", "jpg", "JPG", "jpeg", "png"] {
      #expect(PhotoAssetResourceCompatibility.isRecognizedMediaStemExtension(stillImageExt))
    }

    for (index, item) in expectedCases.enumerated() {
      let sanitized = try #require(PhotoAssetResourceCompatibility.sanitizedFilename(item.raw))
      let components = PhotoAssetResourceCompatibility.stagedFileComponents(
        for: sanitized,
        fallbackBaseName: item.fallback
      )
      #expect(components.baseName == item.expectedBase)
      #expect(components.fileExtension == item.expectedExt)
      #expect(components.baseName.hasPrefix(".") == false)

      let extractor = LivePhotoVideoExtractor(
        providerResourceResolver: { _ in
          return LivePhotoVideoExtractor.PairedVideoResourceHandle(
            rawFilename: item.raw,
            requestData: { dataHandler, completion in
              dataHandler(payloadBytes)
              completion(nil)
              return PHAssetResourceDataRequestID(300 + index)
            }
          )
        },
        cancelDataRequestHandler: { _ in }
      )
      let extracted = try await extractor.extractPairedVideo(
        from: NSItemProvider(),
        assetLocalIdentifier: nil,
        allowPhotoLibraryFallback: false,
        index: index,
        destinationDirectory: stagingDir
      )
      let liveComponents = PhotoAssetResourceCompatibility.stagedFileComponents(
        for: sanitized,
        fallbackBaseName: "LivePhoto"
      )
      let expectedStagedName = String(
        format: "%02d_%@.%@",
        index,
        liveComponents.baseName,
        liveComponents.fileExtension
      )
      #expect(extracted.copiedURL.lastPathComponent == expectedStagedName)
      #expect(extracted.copiedURL.lastPathComponent.hasPrefix(".") == false)
      #expect(FileManager.default.fileExists(atPath: extracted.copiedURL.path) == true)
    }
  }

  @Test("LivePhotoVideoExtractor stages hidden extensionless, dotted non-media, and container-only (.avi, .ts) resources so AVURLAsset loads video tracks without -11828")
  func livePhotoVideoExtractorStagesHiddenDottedAndContainerResourcesReadableByAVURLAsset()
    async throws
  {
    let dir = try TestVideoFixtureFactory.makeTempDirectory(
      named: "LivePhotoExtractorAVURLAssetTests"
    )
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let sourceDir = dir.appendingPathComponent("sources", isDirectory: true)
    let stageDir = dir.appendingPathComponent("staged", isDirectory: true)
    try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)

    let movFixtureURL = try await TestVideoFixtureFactory.makeVideo(
      in: sourceDir,
      filename: "base_live_paired.mov",
      size: CGSize(width: 96, height: 64),
      duration: 1.0,
      color: .blue
    )
    let movBytes = try Data(contentsOf: movFixtureURL)

    let aviFixtureURL = try await TestVideoFixtureFactory.makeMJPEGAVIVideo(
      in: sourceDir,
      filename: "base_live_paired.avi",
      size: CGSize(width: 96, height: 64),
      duration: 1.0,
      color: .red
    )
    let aviBytes = try Data(contentsOf: aviFixtureURL)
    let tsPacketBytes = Data([0x47, 0x40, 0x00, 0x10]) + Data(repeating: 0xFF, count: 184)

    let extractionCases:
      [(rawFilename: String, payload: Data, expectedStagedSuffix: String, loadsLocalTracks: Bool)] =
        [
          (".hidden", movBytes, "_hidden.mov", true),
          (".clip", movBytes, "_clip.mov", true),
          ("..hidden", movBytes, "_hidden.mov", true),
          (".IMG1234", movBytes, "_IMG1234.mov", true),
          ("2026.12.19", movBytes, "_2026.12.19.mov", true),
          ("clip.v1", movBytes, "_clip.v1.mov", true),
          ("family.1", movBytes, "_family.1.mov", true),
          ("video.bak", movBytes, "_video.bak.mov", true),
          (".hidden.v1", movBytes, "_hidden.v1.mov", true),
          (".avi", aviBytes, "_LivePhoto.avi", true),
          (".ts", tsPacketBytes, "_LivePhoto.ts", false),
        ]

    for (index, item) in extractionCases.enumerated() {
      let extractor = LivePhotoVideoExtractor(
        providerResourceResolver: { _ in
          return LivePhotoVideoExtractor.PairedVideoResourceHandle(
            rawFilename: item.rawFilename,
            requestData: { dataHandler, completion in
              dataHandler(item.payload)
              completion(nil)
              return PHAssetResourceDataRequestID(500 + index)
            }
          )
        },
        cancelDataRequestHandler: { _ in }
      )

      let extracted = try await extractor.extractPairedVideo(
        from: NSItemProvider(),
        assetLocalIdentifier: nil,
        allowPhotoLibraryFallback: false,
        index: index,
        destinationDirectory: stageDir
      )
      let expectedStagedName = String(format: "%02d%@", index, item.expectedStagedSuffix)
      #expect(extracted.copiedURL.lastPathComponent == expectedStagedName)
      #expect(extracted.originalFilename == item.rawFilename)

      if item.loadsLocalTracks {
        let asset = AVURLAsset(url: extracted.copiedURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        #expect(videoTracks.isEmpty == false)
      }
    }
  }

  @Test("MontagePreviewView preserves active player on unchanged foreground refresh, tears down before rebuilding on setting or Slo-Mo changes, and cancels superseded rapid builds")
  @MainActor
  func montagePreviewLiveRebuildOnForegroundInputChanges() async throws {
    let dir = try TestVideoFixtureFactory.makeTempDirectory(
      named: "MontagePreviewRebuildTests"
    )
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let suiteName = "com.sareshwala.faraaz.montage.tests.preview.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let settings = AppSettings(defaults: defaults)
    settings.transitionStyle = .none
    settings.autoTrimEnabled = false
    settings.autoTrimInterval = .fiveSeconds

    let clip1URL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "preview_rebuild_1.mov",
      size: CGSize(width: 160, height: 90),
      duration: 3.0,
      fps: 120,
      color: .red,
      includeAudio: true
    )
    let clip2URL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "preview_rebuild_2.mov",
      size: CGSize(width: 160, height: 90),
      duration: 3.0,
      color: .blue,
      includeAudio: true
    )

    let clip1 = ClipItem(
      fileURL: clip1URL,
      duration: 3.0,
      naturalSize: CGSize(width: 160, height: 90),
      nominalFrameRate: 120
    )
    let clip2 = ClipItem(
      fileURL: clip2URL,
      duration: 3.0,
      naturalSize: CGSize(width: 160, height: 90)
    )

    let sloMoUnlocked = LockedValue(false)
    let sloMoSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 3.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 6.0, preferredTimescale: 600)
      ),
    ]

    let realEngine = VideoMergeEngine()
    let previewEngine = PreviewRebuildTestEngine(
      initialClips: [clip1, clip2],
      realEngine: realEngine,
      prepareHandler: { clips in
        return clips.map { clip in
          let withMetadata = clip.updatingPhotoAsset(
            localIdentifier: "ASSET-\(clip.id.uuidString)",
            creationDate: Date(timeIntervalSince1970: 1_700_000_000),
            location: nil
          )
          if sloMoUnlocked.value, clip.id == clip1.id {
            return withMetadata.updatingScaledSegments(sloMoSegments)
          } else {
            return withMetadata
          }
        }
      }
    )

    let viewModel = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: previewEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await viewModel.loadSharedClips()
    viewModel.presentMontagePreview()
    #expect(viewModel.isShowingMontagePreview == true)

    let buildCount = LockedValue(0)
    let suspendNextBuild = LockedValue(false)
    let (buildSuspendedStream, buildSuspendedContinuation) = AsyncStream<Void>.makeStream()
    let (buildReleaseStream, buildReleaseContinuation) = AsyncStream<Void>.makeStream()

    let previewModel = MontagePreviewViewModel(
      initialInputs: viewModel.previewInputs
    ) {
      let currentBuild = buildCount.withLock { count -> Int in
        count += 1
        return count
      }
      if suspendNextBuild.value {
        suspendNextBuild.value = false
        buildSuspendedContinuation.yield()
        await awaitStreamSignalForTesting(
          from: buildReleaseStream,
          description: "MontagePreviewViewModel suspended build release"
        )
        try Task.checkCancellation()
      }

      _ = currentBuild
      return try await viewModel.makePreviewPlayerItem()
    }

    try await TestWindowSceneCoordinator.withExclusiveAccess {
      let window: UIWindow
      if let windowScene = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .first
      {
        window = UIWindow(windowScene: windowScene)
      } else {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      }

      let rootController = UIViewController()
      window.rootViewController = rootController
      window.makeKeyAndVisible()
      rootController.loadViewIfNeeded()
      defer {
        window.isHidden = true
        window.rootViewController = nil
      }

      let makeHostedView = { () -> MontagePreviewView in
        return MontagePreviewView(
          previewModel: previewModel,
          inputs: viewModel.previewInputs,
          durationLabel: DurationFormatter.format(viewModel.estimatedOutputDuration),
          onDismiss: {
            viewModel.dismissMontagePreview()
          }
        )
      }

      let previewHosting = UIHostingController(rootView: makeHostedView())
      await presentForTesting(previewHosting, from: rootController)
      previewHosting.view.layoutIfNeeded()

      await previewModel.loadPreviewIfNeeded(for: viewModel.previewInputs)
      let initialPlayer = try #require(previewModel.player)
      let initialItem = try #require(initialPlayer.currentItem)
      let initialAssetDuration = try await initialItem.asset.load(.duration)
      #expect(abs(initialAssetDuration.seconds - 6.0) < 0.05)
      #expect(buildCount.value == 1)

      // 1. Returning to foreground with unchanged playback settings (and even changing non-preview
      // preferences like `deleteSourceClipsAfterMerge` or `defaultClipOrder`) must NOT rebuild or
      // interrupt the active AVPlayer.
      settings.deleteSourceClipsAfterMerge = true
      settings.defaultClipOrder = .chronological
      viewModel.refreshSettingsFromForeground()
      previewHosting.rootView = makeHostedView()
      previewHosting.view.layoutIfNeeded()

      #expect(previewModel.updateInputs(viewModel.previewInputs) == nil)
      #expect(buildCount.value == 1)
      #expect(previewModel.isLoading == false)
      #expect(previewModel.player === initialPlayer)
      #expect(initialPlayer.currentItem === initialItem)

      // 2. Changing playback-affecting host settings (`TransitionStyle.crossDissolve` + `Auto-Trim`
      // 5s) tears down and releases the stale player BEFORE building the replacement composition,
      // even while a full-screen overlay is presented over the preview controller.
      let fullScreenOverlay = UIViewController()
      fullScreenOverlay.modalPresentationStyle = .fullScreen
      await presentForTesting(fullScreenOverlay, from: previewHosting)

      suspendNextBuild.value = true
      settings.transitionStyle = .crossDissolve
      settings.autoTrimEnabled = true
      settings.autoTrimInterval = .fiveSeconds
      viewModel.refreshSettingsFromForeground()
      #expect(abs(viewModel.estimatedOutputDuration - 5.0) < 0.05)

      previewHosting.rootView = makeHostedView()
      previewHosting.view.layoutIfNeeded()
      let settingsRebuildTask = previewModel.updateInputs(viewModel.previewInputs)

      await awaitStreamSignalForTesting(
        from: buildSuspendedStream,
        description: "settings rebuild suspension"
      )

      // While the replacement build is suspended, the old player is ALREADY paused, detached from
      // its AVPlayerItem, and cleared from `previewModel.player` while `isLoading` is `true`.
      #expect(previewModel.isLoading == true)
      #expect(previewModel.player == nil)
      #expect(initialPlayer.currentItem == nil)

      buildReleaseContinuation.yield()
      await settingsRebuildTask?.value
      await pollUntilForTesting(description: "settings rebuild completion") {
        if previewModel.isLoading {
          return false
        } else {
          return true
        }
      }

      let trimmedPlayer = try #require(previewModel.player)
      #expect(trimmedPlayer !== initialPlayer)
      #expect(previewModel.isLoading == false)
      let trimmedItem = try #require(trimmedPlayer.currentItem)
      #expect(abs(trimmedItem.forwardPlaybackEndTime.seconds - 5.0) < 0.05)

      await dismissForTesting(fullScreenOverlay)

      // 3. Rapid back-to-back updates (e.g. turning off Auto-Trim on foreground return followed
      // moments later by PhotoKit resolving Clip 1's 6s Slo-Mo segments and muting Clip 2) cancel
      // the intermediate build and install only the final 8.5s (6s + 3s - 0.5s cross-dissolve) item.
      suspendNextBuild.value = true
      settings.autoTrimEnabled = false
      sloMoUnlocked.value = true
      previewEngine.setPhotoAuthorizationStatus(.limited)
      let fgResolutionTask = viewModel.refreshSettingsFromForeground()
      previewHosting.rootView = makeHostedView()
      let intermediateBuildTask = previewModel.updateInputs(viewModel.previewInputs)

      await awaitStreamSignalForTesting(
        from: buildSuspendedStream,
        description: "intermediate Slo-Mo rebuild suspension"
      )
      #expect(trimmedPlayer.currentItem == nil)
      #expect(previewModel.player == nil)
      #expect(previewModel.isLoading == true)

      // Before the intermediate 5.5s build is released, foreground Slo-Mo resolution completes (and
      // Clip 2 mute state updates), superseding the intermediate build revision.
      await fgResolutionTask?.value
      #expect(abs(viewModel.clipState.clips[0].duration - 6.0) < 0.05)
      #expect(abs(viewModel.estimatedOutputDuration - 8.5) < 0.05)

      previewHosting.rootView = makeHostedView()
      let finalBuildTask = previewModel.updateInputs(viewModel.previewInputs)

      // Unblock the cancelled intermediate build closure; it must NOT overwrite the final build.
      buildReleaseContinuation.yield()
      await intermediateBuildTask?.value
      await finalBuildTask?.value
      await pollUntilForTesting(description: "final Slo-Mo rebuild completion") {
        if previewModel.isLoading {
          return false
        } else {
          return true
        }
      }

      let finalPlayer = try #require(previewModel.player)
      #expect(previewModel.isLoading == false)
      #expect(previewModel.errorMessage == nil)
      let finalItem = try #require(finalPlayer.currentItem)
      let finalDuration = try await finalItem.asset.load(.duration)
      #expect(abs(finalDuration.seconds - 8.5) < 0.08)

      // Muting a clip also updates `PreviewInputs` and rebuilds omitting that clip's audio.
      let mutedInputs = PreviewInputs(
        clips: [viewModel.clipState.clips[0].withMuted(true), viewModel.clipState.clips[1]],
        configuration: viewModel.configuration
      )
      #expect(mutedInputs != viewModel.previewInputs)

      await dismissForTesting(previewHosting)
      #expect(previewModel.player == nil)
    }
  }

  @Test("MontagePreviewView keeps player controller mounted across build errors, recovers on subsequent foreground input changes, and exits full-screen cleanly on error without poisoning dismissal state")
  @MainActor
  func montagePreviewRecoversFromBuildErrorsAndDismissesFullScreenOnFailure() async throws {
    let dir = try TestVideoFixtureFactory.makeTempDirectory(
      named: "MontagePreviewErrorRecoveryTests"
    )
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let videoURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "preview_recovery.mov",
      size: CGSize(width: 160, height: 90),
      duration: 2.0,
      color: .blue
    )

    let clip = ClipItem(
      fileURL: videoURL,
      duration: 2.0,
      naturalSize: CGSize(width: 160, height: 90)
    )
    let initialInputs = PreviewInputs(
      clips: [clip],
      configuration: MergeConfiguration(transitionStyle: .none)
    )
    let recoveredInputs = PreviewInputs(
      clips: [clip],
      configuration: MergeConfiguration(transitionStyle: .crossDissolve)
    )
    let failedFullScreenInputs = PreviewInputs(
      clips: [clip],
      configuration: MergeConfiguration(transitionStyle: .dipToBlack)
    )
    let postFullScreenInputs = PreviewInputs(
      clips: [clip],
      configuration: MergeConfiguration(transitionStyle: .slide)
    )

    let shouldFailBuild = LockedValue(true)
    let previewModel = MontagePreviewViewModel(initialInputs: initialInputs) {
      if shouldFailBuild.value {
        throw VideoMergeError.unreadableVideo
      }

      return AVPlayerItem(url: videoURL)
    }

    try await TestWindowSceneCoordinator.withExclusiveAccess {
      let window: UIWindow
      if let windowScene = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .first
      {
        window = UIWindow(windowScene: windowScene)
      } else {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      }

      let rootController = UIViewController()
      window.rootViewController = rootController
      window.makeKeyAndVisible()
      rootController.loadViewIfNeeded()
      defer {
        window.isHidden = true
        window.rootViewController = nil
      }

      var currentInputs = initialInputs
      var didInvokeDismissCallback = false
      let makeHostedView = { () -> MontagePreviewView in
        return MontagePreviewView(
          previewModel: previewModel,
          inputs: currentInputs,
          durationLabel: "0:02",
          onDismiss: {
            didInvokeDismissCallback = true
          }
        )
      }

      let previewHosting = UIHostingController(rootView: makeHostedView())
      await presentForTesting(previewHosting, from: rootController)
      previewHosting.view.layoutIfNeeded()

      let playerController = try #require(findAVPlayerViewController(in: previewHosting))
      #expect(playerController.parent != nil)

      // 1. Initial preview build fails: `MontagePreviewView` renders "Preview Unavailable" while
      // keeping `PreviewPlayerViewController` stably mounted so `isStoppedForDismissal` is NOT set.
      await previewModel.loadPreviewIfNeeded(for: initialInputs)
      previewHosting.rootView = makeHostedView()
      previewHosting.view.layoutIfNeeded()
      await Task.yield()

      #expect(previewModel.isLoading == false)
      #expect(previewModel.player == nil)
      #expect(previewModel.errorMessage == VideoMergeError.unreadableVideo.localizedDescription)
      #expect(previewModel.isStoppedForDismissal == false)
      #expect(playerController.parent != nil)

      // 2. While the preview sheet remains open on "Preview Unavailable", a subsequent foreground
      // `updateInputs(_:)` recovers and attaches a new `AVPlayer` to the mounted controller.
      shouldFailBuild.value = false
      currentInputs = recoveredInputs
      previewHosting.rootView = makeHostedView()
      let recoveryTask = previewModel.updateInputs(recoveredInputs)
      #expect(recoveryTask != nil)
      await recoveryTask?.value
      previewHosting.view.layoutIfNeeded()

      let recoveredPlayer = try #require(previewModel.player)
      #expect(previewModel.isLoading == false)
      #expect(previewModel.errorMessage == nil)
      #expect(previewModel.isStoppedForDismissal == false)
      #expect(playerController.parent != nil)
      #expect(playerController.player === recoveredPlayer)

      // 3. Enter full-screen presentation on `AVPlayerViewController` (both setting the delegate's
      // `isFullScreenPresentationActive` state and presenting a `.fullScreen` child controller that
      // detaches `previewHosting.view` from the window), then fail a foreground rebuild.
      let transitionCoordinator = MockFullScreenTransitionCoordinator()
      playerController.delegate?.playerViewController?(
        playerController,
        willBeginFullScreenPresentationWithAnimationCoordinator: transitionCoordinator
      )
      transitionCoordinator.runCompletions()

      let fullScreenController = UIViewController()
      fullScreenController.modalPresentationStyle = .fullScreen
      await presentForTesting(fullScreenController, from: playerController)
      #expect(previewHosting.presentedViewController === fullScreenController)
      #expect(fullScreenController.presentingViewController != nil)

      shouldFailBuild.value = true
      currentInputs = failedFullScreenInputs
      let failedFullScreenTask = previewModel.updateInputs(failedFullScreenInputs)
      #expect(failedFullScreenTask != nil)
      await failedFullScreenTask?.value
      previewHosting.rootView = makeHostedView()
      previewHosting.view.layoutIfNeeded()
      for _ in 0..<50 {
        if previewHosting.presentedViewController == nil {
          break
        }

        try await Task.sleep(nanoseconds: 10_000_000)
      }

      previewHosting.view.layoutIfNeeded()

      // Full-screen controller is dismissed cleanly back to "Preview Unavailable" without poisoning
      // `isStoppedForDismissal` or unmounting `PreviewPlayerViewController`.
      #expect(previewModel.isLoading == false)
      #expect(previewModel.player == nil)
      #expect(previewModel.errorMessage == VideoMergeError.unreadableVideo.localizedDescription)
      #expect(previewHosting.presentedViewController == nil)
      #expect(fullScreenController.presentingViewController == nil)
      #expect(previewHosting.view.window === window)
      #expect(playerController.parent != nil)
      #expect(playerController.player == nil)
      #expect(previewModel.isStoppedForDismissal == false)
      #expect(didInvokeDismissCallback == false)

      // 4. Actual sheet dismissal afterward (e.g. interactive swipe-down dismissal of `previewHosting`
      // while "Preview Unavailable" is displayed) reliably triggers `viewDidDisappear` teardown and
      // sets `isStoppedForDismissal = true`.
      await dismissForTesting(previewHosting)
      #expect(previewModel.isStoppedForDismissal == true)
      #expect(previewModel.player == nil)
      #expect(previewModel.updateInputs(postFullScreenInputs) == nil)

      // 5. Explicit Done / Close button teardown (`stopAndReleasePlayer()`) stops and releases the
      // active player immediately and sets `isStoppedForDismissal = true` before dismissal finishes.
      let donePreviewModel = MontagePreviewViewModel(initialInputs: recoveredInputs) {
        return AVPlayerItem(url: videoURL)
      }
      let doneHosting = UIHostingController(
        rootView: MontagePreviewView(
          previewModel: donePreviewModel,
          inputs: recoveredInputs,
          durationLabel: "0:02",
          onDismiss: {}
        )
      )
      await presentForTesting(doneHosting, from: rootController)
      doneHosting.view.layoutIfNeeded()
      await donePreviewModel.loadPreviewIfNeeded(for: recoveredInputs)
      doneHosting.view.layoutIfNeeded()
      #expect(donePreviewModel.player != nil)
      #expect(donePreviewModel.isStoppedForDismissal == false)

      donePreviewModel.stopAndReleasePlayer()
      #expect(donePreviewModel.isStoppedForDismissal == true)
      #expect(donePreviewModel.player == nil)
      #expect(donePreviewModel.updateInputs(initialInputs) == nil)

      await dismissForTesting(doneHosting)
    }
  }

  @Test("ShareExtensionView delivers foreground setting and Slo-Mo updates to an open MontagePreviewView while detached under full-screen playback and ignores stale .task re-entry on full-screen exit")
  @MainActor
  func shareExtensionViewRebuildsDetachedFullScreenPreviewAndPreservesErrorOnFullScreenExit()
    async throws
  {
    let dir = try TestVideoFixtureFactory.makeTempDirectory(
      named: "DetachedFullScreenPreviewTests"
    )
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let suiteName = "com.sareshwala.faraaz.montage.tests.fullscreen-preview.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let shareSettings = AppSettings(defaults: defaults)
    shareSettings.transitionStyle = .none
    shareSettings.autoTrimEnabled = false
    shareSettings.autoTrimInterval = .fiveSeconds
    let hostSettingsWriter = AppSettings(defaults: defaults)

    let clip1URL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "detached_preview_1.mov",
      size: CGSize(width: 160, height: 90),
      duration: 3.0,
      fps: 120,
      color: .red,
      includeAudio: true
    )
    let clip2URL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "detached_preview_2.mov",
      size: CGSize(width: 160, height: 90),
      duration: 3.0,
      color: .blue,
      includeAudio: true
    )

    let clip1 = ClipItem(
      fileURL: clip1URL,
      duration: 3.0,
      naturalSize: CGSize(width: 160, height: 90),
      nominalFrameRate: 120
    )
    let clip2 = ClipItem(
      fileURL: clip2URL,
      duration: 3.0,
      naturalSize: CGSize(width: 160, height: 90)
    )

    let sloMoUnlocked = LockedValue(false)
    let shouldFailPreviewBuild = LockedValue(false)
    let previewBuildCount = LockedValue(0)
    let sloMoSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 3.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 6.0, preferredTimescale: 600)
      ),
    ]

    let realEngine = VideoMergeEngine()
    let previewEngine = PreviewRebuildTestEngine(
      initialClips: [clip1, clip2],
      realEngine: realEngine,
      prepareHandler: { clips in
        return clips.map { clip in
          let withMetadata = clip.updatingPhotoAsset(
            localIdentifier: "ASSET-\(clip.id.uuidString)",
            creationDate: Date(timeIntervalSince1970: 1_700_000_000),
            location: nil
          )
          if sloMoUnlocked.value, clip.id == clip1.id {
            return withMetadata.updatingScaledSegments(sloMoSegments)
          } else {
            return withMetadata
          }
        }
      },
      previewBuildHook: {
        previewBuildCount.withLock { count in
          count += 1
        }
        if shouldFailPreviewBuild.value {
          throw VideoMergeError.unreadableVideo
        }
      }
    )

    let viewModel = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: shareSettings,
      engine: previewEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )

    try await TestWindowSceneCoordinator.withExclusiveAccess {
      let window: UIWindow
      if let windowScene = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .first
      {
        window = UIWindow(windowScene: windowScene)
      } else {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      }

      window.overrideUserInterfaceStyle = .light
      let rootHosting = UIHostingController(rootView: ShareExtensionView(viewModel: viewModel))
      rootHosting.overrideUserInterfaceStyle = .light
      window.rootViewController = rootHosting
      window.makeKeyAndVisible()
      rootHosting.loadViewIfNeeded()
      rootHosting.view.layoutIfNeeded()
      defer {
        window.isHidden = true
        window.rootViewController = nil
      }

      for _ in 0..<80 {
        if !viewModel.isLoadingClips, viewModel.clipState.clips.count == 2 {
          break
        }

        try await Task.sleep(nanoseconds: 10_000_000)
      }

      #expect(viewModel.isLoadingClips == false)
      #expect(viewModel.clipState.clips.count == 2)

      viewModel.presentMontagePreview()
      #expect(viewModel.isShowingMontagePreview == true)

      var presentedPreviewSheet: UIViewController?
      var mountedPlayerController: AVPlayerViewController?
      for _ in 0..<100 {
        rootHosting.view.layoutIfNeeded()
        if let sheet = rootHosting.presentedViewController {
          presentedPreviewSheet = sheet
          sheet.view.layoutIfNeeded()
          if let foundPlayer = findAVPlayerViewController(in: sheet),
            foundPlayer.player?.currentItem != nil
          {
            mountedPlayerController = foundPlayer
            break
          }
        }

        try await Task.sleep(nanoseconds: 15_000_000)
      }

      let previewSheetController = try #require(presentedPreviewSheet)
      let playerController = try #require(mountedPlayerController)
      let initialPlayer = try #require(playerController.player)
      let initialItem = try #require(initialPlayer.currentItem)
      let initialDuration = try await initialItem.asset.load(.duration)
      #expect(abs(initialDuration.seconds - 6.0) < 0.05)
      #expect(previewBuildCount.value == 1)
      #expect(previewSheetController.view.window === window)

      // 1. Expand the preview into `.fullScreen`, detaching `previewSheetController.view` from
      // `UIWindow` so SwiftUI suspends `.compatibleOnChange(of: inputs)` on `MontagePreviewView`.
      let transitionCoordinator = MockFullScreenTransitionCoordinator()
      playerController.delegate?.playerViewController?(
        playerController,
        willBeginFullScreenPresentationWithAnimationCoordinator: transitionCoordinator
      )
      transitionCoordinator.runCompletions()

      let fullScreenController = UIViewController()
      fullScreenController.modalPresentationStyle = .fullScreen
      await presentForTesting(fullScreenController, from: playerController)

      #expect(previewSheetController.presentedViewController === fullScreenController)
      #expect(previewSheetController.view.window == nil)

      // 2. While `previewSheetController.view` is detached under `.fullScreen`, update shared host
      // settings in App Group `UserDefaults` and post a foreground notification. The open preview
      // must immediately rebuild via `ShareExtensionViewModel.previewInputsPublisher`.
      hostSettingsWriter.transitionStyle = .crossDissolve
      NotificationCenter.default.post(
        name: UIApplication.willEnterForegroundNotification,
        object: nil
      )

      for _ in 0..<80 {
        if previewBuildCount.value >= 2,
          let replacementPlayer = playerController.player,
          replacementPlayer !== initialPlayer,
          replacementPlayer.currentItem != nil
        {
          break
        }

        try await Task.sleep(nanoseconds: 15_000_000)
      }

      #expect(previewSheetController.view.window == nil)
      #expect(previewBuildCount.value == 2)
      let crossDissolvePlayer = try #require(playerController.player)
      #expect(crossDissolvePlayer !== initialPlayer)
      let crossDissolveItem = try #require(crossDissolvePlayer.currentItem)
      let crossDissolveDuration = try await crossDissolveItem.asset.load(.duration)
      #expect(abs(crossDissolveDuration.seconds - 5.5) < 0.05)

      // 3. Still detached under `.fullScreen` with host settings untouched, unlock PhotoKit Slo-Mo
      // metadata on foreground return; `scheduleForegroundPhotoResolutionIfNeeded()` alone publishes
      // updated `PreviewInputs` and rebuilds to the 8.5s Slo-Mo composition.
      sloMoUnlocked.value = true
      previewEngine.setPhotoAuthorizationStatus(.limited)
      NotificationCenter.default.post(
        name: UIApplication.willEnterForegroundNotification,
        object: nil
      )

      for _ in 0..<80 {
        if previewBuildCount.value >= 3,
          let replacementPlayer = playerController.player,
          replacementPlayer !== crossDissolvePlayer,
          replacementPlayer.currentItem != nil
        {
          break
        }

        try await Task.sleep(nanoseconds: 15_000_000)
      }

      #expect(previewSheetController.view.window == nil)
      #expect(previewBuildCount.value == 3)
      let sloMoPlayer = try #require(playerController.player)
      #expect(sloMoPlayer !== crossDissolvePlayer)
      let sloMoItem = try #require(sloMoPlayer.currentItem)
      let sloMoDuration = try await sloMoItem.asset.load(.duration)
      #expect(abs(sloMoDuration.seconds - 8.5) < 0.08)

      // 4. Fail a subsequent foreground rebuild while `.fullScreen` is active: `.fullScreen` must
      // auto-dismiss back to the inline sheet and re-attaching `previewSheetController.view` must NOT
      // re-fire a stale `.task` rebuild or wipe out `Preview Unavailable`.
      shouldFailPreviewBuild.value = true
      hostSettingsWriter.transitionStyle = .dipToBlack
      NotificationCenter.default.post(
        name: UIApplication.willEnterForegroundNotification,
        object: nil
      )

      for _ in 0..<80 {
        if previewBuildCount.value >= 4,
          previewSheetController.presentedViewController == nil
        {
          break
        }

        try await Task.sleep(nanoseconds: 15_000_000)
      }

      previewSheetController.view.layoutIfNeeded()
      try await Task.sleep(nanoseconds: 60_000_000)
      previewSheetController.view.layoutIfNeeded()

      #expect(previewBuildCount.value == 4)
      #expect(previewSheetController.presentedViewController == nil)
      #expect(previewSheetController.view.window === window)
      #expect(playerController.player == nil)
      #expect(viewModel.isShowingMontagePreview == true)
      #expect(
        findFirstSubview(ofType: UIActivityIndicatorView.self, in: previewSheetController.view)
          == nil
      )
      let unavailableNavBar = try #require(
        findFirstSubview(ofType: UINavigationBar.self, in: previewSheetController.view)
      )
      #expect(unavailableNavBar.traitCollection.userInterfaceStyle == .light)

      viewModel.dismissMontagePreview()
      for _ in 0..<60 {
        if rootHosting.presentedViewController == nil {
          break
        }

        try await Task.sleep(nanoseconds: 15_000_000)
      }

      // 5. Standalone `MontagePreviewView` whose `inputs` prop genuinely mutates while detached
      // (without any publisher or imperative `updateInputs` call) still catches up on `.fullScreen`
      // exit when `.task` re-fires with `inputs != lastObservedViewInputs`.
      let standaloneBuildCount = LockedValue(0)
      let standaloneInitial = PreviewInputs(
        clips: [clip2],
        configuration: MergeConfiguration(transitionStyle: .none)
      )
      let standaloneMutated = PreviewInputs(
        clips: [clip2],
        configuration: MergeConfiguration(transitionStyle: .slide)
      )
      let standaloneModel = MontagePreviewViewModel(initialInputs: standaloneInitial) {
        standaloneBuildCount.withLock { count in
          count += 1
        }
        return AVPlayerItem(url: clip2URL)
      }
      var standaloneInputs = standaloneInitial
      let makeStandaloneView = { () -> MontagePreviewView in
        return MontagePreviewView(
          previewModel: standaloneModel,
          inputs: standaloneInputs,
          durationLabel: "0:03",
          onDismiss: {}
        )
      }
      let standaloneHosting = UIHostingController(rootView: makeStandaloneView())
      await presentForTesting(standaloneHosting, from: rootHosting)

      for _ in 0..<40 {
        if standaloneModel.player != nil {
          break
        }

        try await Task.sleep(nanoseconds: 10_000_000)
      }

      #expect(standaloneBuildCount.value == 1)
      #expect(standaloneModel.activeInputs == standaloneInitial)

      let detachedOverlay = UIViewController()
      detachedOverlay.modalPresentationStyle = .fullScreen
      await presentForTesting(detachedOverlay, from: standaloneHosting)
      #expect(standaloneHosting.view.window == nil)

      standaloneInputs = standaloneMutated
      standaloneHosting.rootView = makeStandaloneView()

      await dismissForTesting(detachedOverlay)
      standaloneHosting.view.layoutIfNeeded()
      for _ in 0..<40 {
        if standaloneBuildCount.value >= 2, !standaloneModel.isLoading {
          break
        }

        try await Task.sleep(nanoseconds: 10_000_000)
      }

      #expect(standaloneBuildCount.value == 2)
      #expect(standaloneModel.activeInputs == standaloneMutated)
      #expect(standaloneModel.player != nil)

      await dismissForTesting(standaloneHosting)
    }
  }

  @Test("ClipPreviewViewController and MontagePreviewView enforce dark high-contrast foreground traits over black canvases in Light Mode while keeping Preview Unavailable adaptive")
  @MainActor
  func lightModePreviewCanvasesResolveDarkHighContrastForegroundColors() async throws {
    let dir = try TestVideoFixtureFactory.makeTempDirectory(
      named: "LightModePreviewContrastTests"
    )
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let videoURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "contrast_preview.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.5,
      color: .blue
    )
    let noThumbClip = ClipItem(
      fileURL: videoURL,
      duration: 1.5,
      thumbnail: nil,
      naturalSize: CGSize(width: 160, height: 90)
    )

    try await TestWindowSceneCoordinator.withExclusiveAccess {
      let window: UIWindow
      if let windowScene = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .first
      {
        window = UIWindow(windowScene: windowScene)
      } else {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      }

      window.overrideUserInterfaceStyle = .light
      let rootController = UIViewController()
      rootController.overrideUserInterfaceStyle = .light
      window.rootViewController = rootController
      window.makeKeyAndVisible()
      rootController.loadViewIfNeeded()
      defer {
        window.isHidden = true
        window.rootViewController = nil
      }

      #expect(rootController.traitCollection.userInterfaceStyle == .light)

      // 1. ClipPreviewViewController hosted inside a Light Mode hierarchy resolves dark traits and
      // >= 4.5:1 WCAG contrast for `placeholderIconView.tintColor` over its black canvas.
      let clipPreview = ClipPreviewViewController(
        clip: noThumbClip,
        containerSize: CGSize(width: 390, height: 750)
      )
      rootController.addChild(clipPreview)
      clipPreview.view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
      rootController.view.addSubview(clipPreview.view)
      clipPreview.didMove(toParent: rootController)
      clipPreview.view.layoutIfNeeded()

      #expect(clipPreview.overrideUserInterfaceStyle == .dark)
      #expect(clipPreview.traitCollection.userInterfaceStyle == .dark)
      #expect(clipPreview.view.traitCollection.userInterfaceStyle == .dark)
      #expect(clipPreview.placeholderIconView.traitCollection.userInterfaceStyle == .dark)
      #expect(clipPreview.placeholderIconView.isHidden == false)

      let resolvedPlaceholderTint = clipPreview.placeholderIconView.tintColor.resolvedColor(
        with: clipPreview.placeholderIconView.traitCollection
      )
      let resolvedClipCanvasBackground = try #require(
        clipPreview.view.backgroundColor?.resolvedColor(with: clipPreview.view.traitCollection)
      )
      let placeholderContrast = wcagContrastRatio(
        foreground: resolvedPlaceholderTint,
        overOpaqueBackground: resolvedClipCanvasBackground
      )
      #expect(placeholderContrast >= 4.5)

      clipPreview.stopAndReleasePlayer()
      clipPreview.willMove(toParent: nil)
      clipPreview.view.removeFromSuperview()
      clipPreview.removeFromParent()

      // 2. MontagePreviewView loading state inside a Light Mode hierarchy resolves dark traits on its
      // spinner, navigation bar, and rendered "Preparing Preview…" text over `Color.black`, then
      // switches cleanly back to Light Mode adaptive styling on "Preview Unavailable".
      let (loadGateStream, loadGateContinuation) = AsyncStream<Bool>.makeStream()
      let initialInputs = PreviewInputs(
        clips: [noThumbClip],
        configuration: MergeConfiguration(transitionStyle: .none)
      )
      let playingInputs = PreviewInputs(
        clips: [noThumbClip],
        configuration: MergeConfiguration(transitionStyle: .crossDissolve)
      )

      let previewModel = MontagePreviewViewModel(initialInputs: initialInputs) {
        let shouldSucceed =
          await awaitStreamSignalForTesting(
            from: loadGateStream,
            description: "Light Mode MontagePreviewViewModel loadGate"
          ) ?? false
        if !shouldSucceed {
          throw VideoMergeError.unreadableVideo
        }

        return AVPlayerItem(url: videoURL)
      }

      var activeInputs = initialInputs
      let makeHostedPreview = { () -> MontagePreviewView in
        return MontagePreviewView(
          previewModel: previewModel,
          inputs: activeInputs,
          durationLabel: "0:02",
          onDismiss: {}
        )
      }

      let previewHosting = UIHostingController(rootView: makeHostedPreview())
      await presentForTesting(previewHosting, from: rootController)

      _ = previewModel.updateInputs(initialInputs)
      previewHosting.rootView = makeHostedPreview()
      previewHosting.view.layoutIfNeeded()
      for _ in 0..<20 {
        if findFirstSubview(ofType: UIActivityIndicatorView.self, in: previewHosting.view) != nil {
          break
        }

        await Task.yield()
        previewHosting.view.layoutIfNeeded()
      }

      #expect(previewModel.isLoading == true)
      #expect(previewHosting.traitCollection.userInterfaceStyle == .light)

      let activityIndicator = try #require(
        findFirstSubview(ofType: UIActivityIndicatorView.self, in: previewHosting.view)
      )
      #expect(activityIndicator.traitCollection.userInterfaceStyle == .dark)

      let resolvedLoadingSecondary = UIColor.secondaryLabel.resolvedColor(
        with: activityIndicator.traitCollection
      )
      let loadingSecondaryContrast = wcagContrastRatio(
        foreground: resolvedLoadingSecondary,
        overOpaqueBackground: .black
      )
      #expect(loadingSecondaryContrast >= 4.5)

      let navBar = try #require(
        findFirstSubview(ofType: UINavigationBar.self, in: previewHosting.view)
      )
      #expect(navBar.traitCollection.userInterfaceStyle == .dark)

      // Render the live loading overlay hierarchy and confirm actual drawn foreground pixels (spinner,
      // "Preparing Preview…" text, and navigation bar title) achieve >= 4.5:1 contrast over black.
      let loadingCanvasBounds = previewHosting.view.bounds
      let rendererFormat = UIGraphicsImageRendererFormat()
      rendererFormat.scale = 1.0
      let loadingSnapshot = UIGraphicsImageRenderer(
        size: loadingCanvasBounds.size,
        format: rendererFormat
      ).image { _ in
        previewHosting.view.drawHierarchy(in: loadingCanvasBounds, afterScreenUpdates: true)
      }
      let centerBandRect = CGRect(
        x: 0,
        y: (loadingCanvasBounds.height * 0.30).rounded(.down),
        width: loadingCanvasBounds.width,
        height: (loadingCanvasBounds.height * 0.45).rounded(.down)
      )
      let loadingBandExtremes = renderedLuminanceExtremes(
        in: loadingSnapshot,
        croppingTo: centerBandRect
      )
      let renderedLoadingContrast = (loadingBandExtremes.max + 0.05) / 0.05
      #expect(renderedLoadingContrast >= 4.5)

      let navBandRect = CGRect(
        x: 0,
        y: 0,
        width: loadingCanvasBounds.width,
        height: min(loadingCanvasBounds.height, 120)
      )
      let navBandExtremes = renderedLuminanceExtremes(in: loadingSnapshot, croppingTo: navBandRect)
      let renderedNavContrast = (navBandExtremes.max + 0.05) / 0.05
      #expect(renderedNavContrast >= 4.5)

      // Fail the build to transition to "Preview Unavailable": verify the error state restores
      // ambient Light Mode styling over opaque white `systemBackground` with >= 4.5:1 foreground
      // contrast.
      loadGateContinuation.yield(false)
      await pollUntilForTesting(description: "Light Mode Preview Unavailable transition") {
        if previewModel.isLoading {
          return false
        } else {
          return true
        }
      }

      previewHosting.rootView = makeHostedPreview()
      previewHosting.view.layoutIfNeeded()
      await Task.yield()
      previewHosting.view.layoutIfNeeded()

      #expect(previewModel.isLoading == false)
      #expect(previewModel.errorMessage != nil)
      let unavailableNavBar = try #require(
        findFirstSubview(ofType: UINavigationBar.self, in: previewHosting.view)
      )
      #expect(unavailableNavBar.traitCollection.userInterfaceStyle == .light)

      let unavailableSnapshot = UIGraphicsImageRenderer(
        size: loadingCanvasBounds.size,
        format: rendererFormat
      ).image { _ in
        previewHosting.view.drawHierarchy(in: loadingCanvasBounds, afterScreenUpdates: true)
      }
      let unavailableExtremes = renderedLuminanceExtremes(
        in: unavailableSnapshot,
        croppingTo: centerBandRect
      )
      #expect(unavailableExtremes.max > 0.9)
      let renderedUnavailableContrast =
        (unavailableExtremes.max + 0.05) / (unavailableExtremes.min + 0.05)
      #expect(renderedUnavailableContrast >= 4.5)

      // Recover into active playback and confirm the player controller and navigation bar return to
      // dark traits over the black playback canvas.
      activeInputs = playingInputs
      previewHosting.rootView = makeHostedPreview()
      let playTask = previewModel.updateInputs(playingInputs)
      loadGateContinuation.yield(true)
      await playTask?.value
      previewHosting.rootView = makeHostedPreview()
      previewHosting.view.layoutIfNeeded()
      await Task.yield()
      previewHosting.view.layoutIfNeeded()

      #expect(previewModel.player != nil)
      let playerController = try #require(findAVPlayerViewController(in: previewHosting))
      #expect(playerController.traitCollection.userInterfaceStyle == .dark)
      let playingNavBar = try #require(
        findFirstSubview(ofType: UINavigationBar.self, in: previewHosting.view)
      )
      #expect(playingNavBar.traitCollection.userInterfaceStyle == .dark)

      previewModel.stopAndReleasePlayer()
      await dismissForTesting(previewHosting)
    }
  }

  @Test("TestVideoFixtureFactory.makeVideo with audio throws CancellationError cleanly when Task is already cancelled")
  func testVideoFixtureFactoryHandlesPreCancelledTask() async throws {
    let tempDir = try TestVideoFixtureFactory.makeTempDirectory(named: "FixturePreCancelTests")
    defer {
      try? FileManager.default.removeItem(at: tempDir)
    }

    for iteration in 0..<8 {
      let filename = "precancelled_\(iteration).mov"
      let expectedURL = tempDir.appendingPathComponent(filename)
      let task = Task<URL, any Error> {
        withUnsafeCurrentTask { currentTask in
          currentTask?.cancel()
        }

        return try await TestVideoFixtureFactory.makeVideo(
          in: tempDir,
          filename: filename,
          size: CGSize(width: 160, height: 90),
          duration: 1.0,
          fps: 30,
          includeAudio: true
        )
      }

      let result = await task.result
      switch result {
      case .success(let url):
        Issue.record("Expected pre-cancelled makeVideo task to throw CancellationError, got \(url)")
      case .failure(let error):
        #expect(error is CancellationError)
      }

      #expect(FileManager.default.fileExists(atPath: expectedURL.path) == false)
    }

    let customFilename = "precancelled_custom_timescale.mov"
    let customExpectedURL = tempDir.appendingPathComponent(customFilename)
    let customTask = Task<URL, any Error> {
      withUnsafeCurrentTask { currentTask in
        currentTask?.cancel()
      }

      return try await TestVideoFixtureFactory.makeCustomTimescaleVideo(
        in: tempDir,
        filename: customFilename,
        frameCount: 10,
        frameStep: 1_001,
        videoTimescale: 30_000,
        audioSampleRate: 44_100,
        audioSampleCount: 14_700
      )
    }

    let customResult = await customTask.result
    switch customResult {
    case .success(let url):
      Issue.record(
        "Expected pre-cancelled makeCustomTimescaleVideo task to throw CancellationError, got \(url)"
      )
    case .failure(let error):
      #expect(error is CancellationError)
    }

    #expect(FileManager.default.fileExists(atPath: customExpectedURL.path) == false)
  }

  @Test("TestVideoFixtureFactory.makeVideo with audio survives rapid concurrent cancellation races without hanging or crashing")
  func testVideoFixtureFactorySurvivesConcurrentCancellationRaces() async throws {
    let tempDir = try TestVideoFixtureFactory.makeTempDirectory(
      named: "FixtureConcurrentCancelTests"
    )
    defer {
      try? FileManager.default.removeItem(at: tempDir)
    }

    for wave in 0..<5 {
      var entries: [(expectedURL: URL, task: Task<URL, any Error>)] = []
      for slot in 0..<4 {
        let filename = "race_w\(wave)_s\(slot).mov"
        let expectedURL = tempDir.appendingPathComponent(filename)
        let clipDuration: TimeInterval
        let clipFPS: Int32
        if slot % 2 == 0 {
          clipDuration = 0.05
          clipFPS = 15
        } else {
          clipDuration = 1.2
          clipFPS = 30
        }

        let task = Task<URL, any Error> {
          return try await TestVideoFixtureFactory.makeVideo(
            in: tempDir,
            filename: filename,
            size: CGSize(width: 160, height: 90),
            duration: clipDuration,
            fps: clipFPS,
            includeAudio: true
          )
        }
        entries.append((expectedURL: expectedURL, task: task))

        if slot == 0 {
          task.cancel()
        }
      }

      await Task.yield()
      entries[1].task.cancel()

      try? await TaskSleepCompatibility.shared.sleep(milliseconds: 2)
      entries[2].task.cancel()

      try? await TaskSleepCompatibility.shared.sleep(milliseconds: 4)
      entries[3].task.cancel()

      for entry in entries {
        let outcome = await entry.task.result
        switch outcome {
        case .success(let outputURL):
          #expect(FileManager.default.fileExists(atPath: outputURL.path) == true)
        case .failure(let error):
          #expect(error is CancellationError)
          #expect(FileManager.default.fileExists(atPath: entry.expectedURL.path) == false)
        }
      }
    }

    let sanityURL = try await TestVideoFixtureFactory.makeVideo(
      in: tempDir,
      filename: "post_race_sanity.mov",
      size: CGSize(width: 160, height: 90),
      duration: 0.3,
      fps: 30,
      includeAudio: true
    )
    let sanityAsset = AVURLAsset(url: sanityURL)
    let videoTracks = try await sanityAsset.loadTracks(withMediaType: .video)
    let audioTracks = try await sanityAsset.loadTracks(withMediaType: .audio)
    #expect(videoTracks.count == 1)
    #expect(audioTracks.count == 1)
  }

  @Test("VideoAssetExporter recovers from a wedged export attempt, resets inactivity timers on progress, and unblocks wedged cancellations")
  func videoAssetExporterRecoversFromStalledSessionAndUnblocksCancellation() async throws {
    let tempDir = try TestVideoFixtureFactory.makeTempDirectory(
      named: "VideoAssetExporterWatchdogTests"
    )
    defer {
      try? FileManager.default.removeItem(at: tempDir)
    }

    let heldContinuations = LockedValue<[CheckedContinuation<Void, Never>]>([])
    defer {
      let continuations = heldContinuations.withLock { stored -> [CheckedContinuation<Void, Never>] in
        let copy = stored
        stored.removeAll()
        return copy
      }
      for continuation in continuations {
        continuation.resume()
      }
    }

    let hangForever: @Sendable () async -> Void = {
      await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        heldContinuations.withLock { stored in
          stored.append(continuation)
        }
      }
    }

    let composition = AVMutableComposition()

    // 1. First attempt stalls after 25% progress; watchdog abandons it, cleans partial output,
    //    retries on a fresh session whose active progress resets the timer, and succeeds.
    let attemptCounter = LockedValue<Int>(0)
    let staleProgressCallbackBox = LockedValue<(@Sendable (Double) -> Void)?>(nil)
    let cleanedBeforeRetry = LockedValue<Bool>(false)
    let recordedProgress = LockedRecorder<Double>()

    let recoveringExporter = VideoAssetExporter(
      inactivityTimeoutSeconds: 0.08,
      maxStallRetries: 1,
      cancelGraceSeconds: 0.05,
      retryBackoffMilliseconds: 5
    ) { request, onProgress in
      let attempt = attemptCounter.withLock { count -> Int in
        count += 1
        return count
      }

      if attempt == 1 {
        try Data("partial".utf8).write(to: request.outputURL)
        onProgress(0.25)
        staleProgressCallbackBox.value = onProgress
        await hangForever()
        return
      }

      let partialStillPresent = FileManager.default.fileExists(atPath: request.outputURL.path)
      if partialStillPresent {
        cleanedBeforeRetry.value = false
      } else {
        cleanedBeforeRetry.value = true
      }

      for step in [0.3, 0.6, 0.9] {
        try await TaskSleepCompatibility.shared.sleep(milliseconds: 35)
        onProgress(step)
      }

      try Data("completed".utf8).write(to: request.outputURL)
      onProgress(1.0)
    }

    let recoveredURL = tempDir.appendingPathComponent("recovered.mov")
    try await recoveringExporter.export(
      composition: composition,
      presetName: AVAssetExportPresetHighestQuality,
      videoComposition: nil,
      audioMix: nil,
      timeRange: nil,
      outputURL: recoveredURL,
      fileType: .mov,
      onProgress: { fraction in
        recordedProgress.record(fraction)
      }
    )

    // Late progress emitted by the abandoned first session must be ignored.
    staleProgressCallbackBox.value?(0.99)

    #expect(attemptCounter.value == 2)
    #expect(cleanedBeforeRetry.value == true)
    #expect(try Data(contentsOf: recoveredURL) == Data("completed".utf8))
    let snapshots = recordedProgress.snapshot()
    #expect(snapshots.contains(0.99) == false)
    #expect(snapshots.last == 1.0)

    // 2. When every retry attempt remains wedged, exporter fails fast with VideoMergeError.exportFailed.
    let exhaustedAttempts = LockedValue<Int>(0)
    let failingExporter = VideoAssetExporter(
      inactivityTimeoutSeconds: 0.05,
      maxStallRetries: 1,
      cancelGraceSeconds: 0.05,
      retryBackoffMilliseconds: 5
    ) { request, _ in
      exhaustedAttempts.withLock { count in
        count += 1
      }
      try Data("wedged".utf8).write(to: request.outputURL)
      await hangForever()
    }

    let failedURL = tempDir.appendingPathComponent("failed.mov")
    do {
      try await failingExporter.export(
        composition: composition,
        presetName: AVAssetExportPresetHighestQuality,
        videoComposition: nil,
        audioMix: nil,
        timeRange: nil,
        outputURL: failedURL,
        fileType: .mov,
        onProgress: { _ in }
      )
      Issue.record("Expected permanently wedged exporter to throw VideoMergeError.exportFailed")
    } catch let error as VideoMergeError {
      if case .exportFailed(let reason) = error {
        #expect(reason.contains("timed out"))
      } else {
        Issue.record("Expected VideoMergeError.exportFailed, got \(error)")
      }
    }

    #expect(exhaustedAttempts.value == 2)
    #expect(FileManager.default.fileExists(atPath: failedURL.path) == false)

    // 3. Cancelling the caller Task while a session is wedged unblocks via cancelGraceSeconds.
    let (startedStream, startedContinuation) = AsyncStream<Void>.makeStream()
    let wedgedCancelExporter = VideoAssetExporter(
      inactivityTimeoutSeconds: 10.0,
      maxStallRetries: 1,
      cancelGraceSeconds: 0.05,
      retryBackoffMilliseconds: 5
    ) { _, _ in
      startedContinuation.yield(())
      await hangForever()
    }

    let cancelledURL = tempDir.appendingPathComponent("cancelled.mov")
    let cancelTask = Task<Void, any Error> {
      try await wedgedCancelExporter.export(
        composition: composition,
        presetName: AVAssetExportPresetHighestQuality,
        videoComposition: nil,
        audioMix: nil,
        timeRange: nil,
        outputURL: cancelledURL,
        fileType: .mov,
        onProgress: { _ in }
      )
    }

    _ = await awaitStreamSignalForTesting(
      from: startedStream,
      description: "wedged export attempt start"
    )
    cancelTask.cancel()

    let cancelOutcome = await cancelTask.result
    switch cancelOutcome {
    case .success:
      Issue.record("Expected cancelled wedged export to throw CancellationError")
    case .failure(let error):
      #expect(error is CancellationError)
    }
  }

  @Test("SerialWriterCoordinator unblocks when finishWriting wedges and cleans up on pre-bind cancellation")
  func serialWriterCoordinatorUnblocksOnWedgedFinishWritingAndPreBindCancellation() async throws {
    let tempDir = try TestVideoFixtureFactory.makeTempDirectory(
      named: "SerialWriterCoordinatorWatchdogTests"
    )
    defer {
      try? FileManager.default.removeItem(at: tempDir)
    }

    var pixelBufferOut: CVPixelBuffer?
    let attrs: [CFString: Any] = [
      kCVPixelBufferCGImageCompatibilityKey: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey: true,
      kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
    ]
    let status = CVPixelBufferCreate(
      kCFAllocatorDefault,
      64,
      64,
      kCVPixelFormatType_32BGRA,
      attrs as CFDictionary,
      &pixelBufferOut
    )
    #expect(status == kCVReturnSuccess)
    let pixelBuffer = try #require(pixelBufferOut)

    let videoSettings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: 64,
      AVVideoHeightKey: 64,
      AVVideoCompressionPropertiesKey: [
        AVVideoAllowFrameReorderingKey: false,
      ],
    ]

    // 1. Pre-bind cancellation before start(with:) resumes immediately with CancellationError.
    let preBindURL = tempDir.appendingPathComponent("prebind_staging.mov")
    let preBindWriter = try AVAssetWriter(outputURL: preBindURL, fileType: .mov)
    let preBindInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    let preBindAdaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: preBindInput,
      sourcePixelBufferAttributes: nil
    )
    preBindWriter.add(preBindInput)
    #expect(preBindWriter.startWriting() == true)
    preBindWriter.startSession(atSourceTime: .zero)

    let preBindCoordinator = TestVideoFixtureFactory.SerialWriterCoordinator(
      writer: preBindWriter,
      stagingURL: preBindURL,
      videoInput: preBindInput,
      adaptor: preBindAdaptor,
      audioInput: nil,
      pixelBuffer: pixelBuffer,
      totalFrames: 2,
      frameStep: 1,
      videoTimescale: 15,
      audioSampleRate: 44_100,
      totalAudioSamples: 0,
      audioStartOffsetSamples: 0,
      audioSineAmplitude: 0.0,
      audioFormatDescription: nil,
      watchdogSeconds: 5.0,
      cancelGraceSeconds: 0.5
    )

    preBindCoordinator.cancelFromTaskCancellation()
    do {
      try await withCheckedThrowingContinuation {
        (continuation: CheckedContinuation<Void, any Error>) in
        preBindCoordinator.start(with: continuation)
      }
      Issue.record("Expected pre-bind cancelled SerialWriterCoordinator to throw CancellationError")
    } catch {
      #expect(error is CancellationError)
    }

    #expect(FileManager.default.fileExists(atPath: preBindURL.path) == false)

    // 2. Wedged finishWriting completion handler unblocks on the independent watchdog queue.
    let wedgedURL = tempDir.appendingPathComponent("wedged_finish.mov")
    let wedgedWriter = try AVAssetWriter(outputURL: wedgedURL, fileType: .mov)
    let wedgedInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    let wedgedAdaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: wedgedInput,
      sourcePixelBufferAttributes: nil
    )
    wedgedWriter.add(wedgedInput)
    #expect(wedgedWriter.startWriting() == true)
    wedgedWriter.startSession(atSourceTime: .zero)

    let finishHookInvoked = LockedValue<Bool>(false)
    let wedgedCoordinator = TestVideoFixtureFactory.SerialWriterCoordinator(
      writer: wedgedWriter,
      stagingURL: wedgedURL,
      videoInput: wedgedInput,
      adaptor: wedgedAdaptor,
      audioInput: nil,
      pixelBuffer: pixelBuffer,
      totalFrames: 2,
      frameStep: 1,
      videoTimescale: 15,
      audioSampleRate: 44_100,
      totalAudioSamples: 0,
      audioStartOffsetSamples: 0,
      audioSineAmplitude: 0.0,
      audioFormatDescription: nil,
      watchdogSeconds: 0.08,
      cancelGraceSeconds: 0.05,
      finishWritingHook: { _ in
        finishHookInvoked.value = true
      }
    )

    do {
      try await withCheckedThrowingContinuation {
        (continuation: CheckedContinuation<Void, any Error>) in
        wedgedCoordinator.start(with: continuation)
      }
      Issue.record("Expected wedged finishWriting coordinator to throw writerTimedOut")
    } catch TestVideoFixtureFactory.FixtureError.writerTimedOut {
      #expect(finishHookInvoked.value == true)
    } catch {
      Issue.record("Expected FixtureError.writerTimedOut, got \(error)")
    }

    await pollUntilForTesting(description: "aborted staging file cleanup") {
      if FileManager.default.fileExists(atPath: wedgedURL.path) {
        return false
      } else {
        return true
      }
    }
  }

  @Test("SerialWriterCoordinator fallback readiness timer drains multi-track writes without KVO callbacks and under concurrent 120fps load")
  func serialWriterCoordinatorDrainsMissedReadinessEdgesAndConcurrentHighFrameRateWrites()
    async throws
  {
    let tempDir = try TestVideoFixtureFactory.makeTempDirectory(
      named: "SerialWriterReadinessFallbackTests"
    )
    defer {
      try? FileManager.default.removeItem(at: tempDir)
    }

    // 1. Deterministic missed-KVO simulation: disable requestMediaDataWhenReady registration
    //    entirely so only SerialWriterCoordinator's fallback DispatchSourceTimer re-polls
    //    isReadyForMoreMediaData across 120 video frames (120 fps) + 1.0s of 44.1 kHz audio.
    var pixelBufferOut: CVPixelBuffer?
    let attrs: [CFString: Any] = [
      kCVPixelBufferCGImageCompatibilityKey: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey: true,
      kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
    ]
    let bufferStatus = CVPixelBufferCreate(
      kCFAllocatorDefault,
      160,
      90,
      kCVPixelFormatType_32BGRA,
      attrs as CFDictionary,
      &pixelBufferOut
    )
    #expect(bufferStatus == kCVReturnSuccess)
    let pixelBuffer = try #require(pixelBufferOut)

    let fallbackURL = tempDir.appendingPathComponent("timer_only_multitrack.mov")
    let fallbackWriter = try AVAssetWriter(outputURL: fallbackURL, fileType: .mov)
    let videoSettings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: 160,
      AVVideoHeightKey: 90,
      AVVideoCompressionPropertiesKey: [
        AVVideoAllowFrameReorderingKey: false,
      ],
    ]
    let audioSettings: [String: Any] = [
      AVFormatIDKey: kAudioFormatMPEG4AAC,
      AVNumberOfChannelsKey: 1,
      AVSampleRateKey: 44_100,
      AVEncoderBitRateKey: 64_000,
    ]
    let fallbackVideoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    let fallbackAdaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: fallbackVideoInput,
      sourcePixelBufferAttributes: nil
    )
    let fallbackAudioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
    let audioFormat = try TestVideoFixtureFactory.makePCMFormatDescription(sampleRate: 44_100)

    fallbackWriter.add(fallbackVideoInput)
    fallbackWriter.add(fallbackAudioInput)
    #expect(fallbackWriter.startWriting() == true)
    fallbackWriter.startSession(atSourceTime: .zero)

    let timerOnlyCoordinator = TestVideoFixtureFactory.SerialWriterCoordinator(
      writer: fallbackWriter,
      stagingURL: fallbackURL,
      videoInput: fallbackVideoInput,
      adaptor: fallbackAdaptor,
      audioInput: fallbackAudioInput,
      pixelBuffer: pixelBuffer,
      totalFrames: 120,
      frameStep: 1,
      videoTimescale: 120,
      audioSampleRate: 44_100,
      totalAudioSamples: 44_100,
      audioStartOffsetSamples: 0,
      audioSineAmplitude: 0.2,
      audioFormatDescription: audioFormat,
      watchdogSeconds: 20.0,
      cancelGraceSeconds: 1.0,
      readinessPollMilliseconds: 5,
      registerReadinessCallbacks: false
    )

    try await withCheckedThrowingContinuation {
      (continuation: CheckedContinuation<Void, any Error>) in
      timerOnlyCoordinator.start(with: continuation)
    }

    let timerOnlyAsset = AVURLAsset(url: fallbackURL)
    let timerOnlyVideoTracks = try await timerOnlyAsset.loadTracks(withMediaType: .video)
    let timerOnlyAudioTracks = try await timerOnlyAsset.loadTracks(withMediaType: .audio)
    let timerOnlyDuration = try await timerOnlyAsset.load(.duration)
    #expect(timerOnlyVideoTracks.count == 1)
    #expect(timerOnlyAudioTracks.count == 1)
    #expect(abs(timerOnlyDuration.seconds - 1.0) < 0.1)

    // 2. End-to-end stress: repeated concurrent waves of high-frame-count (120 fps, audio-enabled)
    //    multi-track TestVideoFixtureFactory.makeVideo writes saturating VTCompressionSession
    //    readiness transitions across parallel serial writer queues.
    for wave in 0..<2 {
      let urls = try await withThrowingTaskGroup(of: URL.self) { group -> [URL] in
        for slot in 0..<4 {
          let filename = "hfr_w\(wave)_s\(slot).mov"
          group.addTask {
            return try await TestVideoFixtureFactory.makeVideo(
              in: tempDir,
              filename: filename,
              size: CGSize(width: 160, height: 90),
              duration: 1.0,
              fps: 120,
              includeAudio: true,
              audioSineAmplitude: 0.25
            )
          }
        }

        var collected: [URL] = []
        for try await url in group {
          collected.append(url)
        }

        return collected
      }

      #expect(urls.count == 4)
      for url in urls {
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let duration = try await asset.load(.duration)
        #expect(videoTracks.count == 1)
        #expect(audioTracks.count == 1)
        #expect(abs(duration.seconds - 1.0) < 0.1)
      }
    }
  }

  @Test("Static photo rows display Photo badge and context menu omits Trim and Mute actions")
  @MainActor
  func staticPhotoRowBadgeAndContextMenu() {
    let photoClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/photo_row.mov"),
      duration: ClipItem.defaultStaticPhotoDuration,
      naturalSize: CGSize(width: 1080, height: 1440),
      isStaticPhoto: true,
      kenBurnsAnchor: KenBurnsAnchor(x: 0.4, y: 0.3)
    )
    let config = ClipRowContentConfiguration(
      orderIndex: 1,
      clip: photoClip,
      isOrientationMismatched: false,
      showsReferenceOrientation: false,
      trimImpact: nil
    )
    let rowView = config.makeContentView() as? ClipRowContentView
    #expect(rowView != nil)
    #expect(rowView?.photoStack.isHidden == false)
    #expect(rowView?.accessibilityLabel?.contains("photo") == true)

    let controller = ClipListCollectionViewController()
    controller.loadViewIfNeeded()
    let menu = controller.makeContextMenu(for: photoClip)
    #expect(menu.children.count == 1)
    #expect(menu.children.first?.title == "Remove Clip")
    #expect(rowView?.speedStack.isHidden == true)
  }

  @Test("StaticPhotoVideoExtractor decodes large, small, grayscale, and EXIF-rotated photos once into upright thumbnails, focal anchors, and 4-frame carriers")
  func staticPhotoVideoExtractorSinglePassDecodeAndOrientation() async throws {
    let dir = try TestVideoFixtureFactory.makeTempDirectory(named: "StaticPhotoSinglePassTests")
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let recordedAnalysisSizes = LockedValue<[CGSize]>([])
    let customAnchor = KenBurnsAnchor(x: 0.32, y: 0.41)
    let recordingAnalyzer = RecordingPhotoSubjectAnalyzer(
      anchorToReturn: customAnchor,
      onAnalyze: { cgImage in
        recordedAnalysisSizes.withLock { sizes in
          sizes.append(CGSize(width: cgImage.width, height: cgImage.height))
        }
      }
    )
    let extractor = StaticPhotoVideoExtractor(subjectAnalyzer: recordingAnalyzer)

    // 1. Large > 1920px image (2400x1800) downscales carrier to 1920x1440, Vision input to
    //    512x384, and UI thumbnail to 240x180 while producing a 4-frame silent H.264 carrier.
    let largeURL = dir.appendingPathComponent("LARGE_PHOTO.JPG")
    try writeTestImageFile(
      to: largeURL,
      utType: UTType.jpeg.identifier as CFString,
      width: 2400,
      height: 1800,
      orientation: nil
    ) { context, width, height in
      context.setFillColor(red: 0.15, green: 0.35, blue: 0.85, alpha: 1.0)
      context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    }

    let largeExtracted = try #require(
      try await extractor.extractStaticPhoto(
        fromImageFileURL: largeURL,
        originalFilename: "LARGE_PHOTO.JPG",
        index: 1,
        destinationDirectory: dir
      )
    )
    #expect(largeExtracted.carrierSize == CGSize(width: 1920, height: 1440))
    let largeThumbCG = try #require(largeExtracted.thumbnail?.cgImage)
    #expect(largeThumbCG.width == 240)
    #expect(largeThumbCG.height == 180)
    #expect(largeExtracted.kenBurnsAnchor == customAnchor)
    #expect(recordedAnalysisSizes.value.last == CGSize(width: 512, height: 384))
    let largeVideoStats = try await inspectCarrierVideo(at: largeExtracted.videoFileURL)
    #expect(largeVideoStats.naturalSize == CGSize(width: 1920, height: 1440))
    #expect(largeVideoStats.frameCount == 4)
    #expect(abs(largeVideoStats.durationSeconds - ClipItem.defaultStaticPhotoDuration) < 0.05)

    // 2. Small <= 240px image (200x150) returns the original CGImage without re-rendering
    //    for both thumbnail and Vision analysis, and encodes a valid 4-frame carrier.
    let smallURL = dir.appendingPathComponent("SMALL_PHOTO.PNG")
    try writeTestImageFile(
      to: smallURL,
      utType: UTType.png.identifier as CFString,
      width: 200,
      height: 150,
      orientation: nil
    ) { context, width, height in
      context.setFillColor(red: 0.2, green: 0.75, blue: 0.3, alpha: 1.0)
      context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    }

    let smallSource = try #require(CGImageSourceCreateWithURL(smallURL as CFURL, nil))
    let smallCG = try #require(CGImageSourceCreateImageAtIndex(smallSource, 0, nil))
    let unrenderedDownscale = try #require(
      StaticPhotoVideoExtractor.downscaleUprightImage(smallCG, maxPixelSize: 240)
    )
    #expect(unrenderedDownscale === smallCG)

    let smallExtracted = try #require(
      try await extractor.extractStaticPhoto(
        fromImageFileURL: smallURL,
        originalFilename: "SMALL_PHOTO.PNG",
        index: 2,
        destinationDirectory: dir
      )
    )
    #expect(smallExtracted.carrierSize == CGSize(width: 200, height: 150))
    let smallThumbCG = try #require(smallExtracted.thumbnail?.cgImage)
    #expect(smallThumbCG.width == 200)
    #expect(smallThumbCG.height == 150)
    #expect(recordedAnalysisSizes.value.last == CGSize(width: 200, height: 150))
    let smallVideoStats = try await inspectCarrierVideo(at: smallExtracted.videoFileURL)
    #expect(smallVideoStats.naturalSize == CGSize(width: 200, height: 150))
    #expect(smallVideoStats.frameCount == 4)

    // 3. Portrait EXIF-oriented image (raw 600x300 landscape buffer with orientation 6 -> upright
    //    300x600 portrait) produces upright portrait thumbnail, Vision input, and carrier video,
    //    and works end-to-end with real VisionPhotoSubjectAnalyzer.
    let portraitURL = dir.appendingPathComponent("PORTRAIT_EXIF.JPG")
    try writeTestImageFile(
      to: portraitURL,
      utType: UTType.jpeg.identifier as CFString,
      width: 600,
      height: 300,
      orientation: Int(CGImagePropertyOrientation.right.rawValue)
    ) { context, width, height in
      // Raw left half red, raw right half blue -> after 90° CW upright rotation, top and bottom
      // halves become distinct red vs. blue bands across a 300x600 portrait frame.
      context.setFillColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1.0)
      context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
      context.setFillColor(red: 0.1, green: 0.2, blue: 0.9, alpha: 1.0)
      context.fill(CGRect(x: width / 2, y: 0, width: width / 2, height: height))
    }

    let realVisionExtractor = StaticPhotoVideoExtractor()
    let portraitExtracted = try #require(
      try await realVisionExtractor.extractStaticPhoto(
        fromImageFileURL: portraitURL,
        originalFilename: "PORTRAIT_EXIF.JPG",
        index: 3,
        destinationDirectory: dir
      )
    )
    #expect(portraitExtracted.carrierSize == CGSize(width: 300, height: 600))
    let portraitThumb = try #require(portraitExtracted.thumbnail)
    let portraitThumbCG = try #require(portraitThumb.cgImage)
    #expect(portraitThumbCG.width == 120)
    #expect(portraitThumbCG.height == 240)
    #expect(portraitExtracted.kenBurnsAnchor.x >= 0.0 && portraitExtracted.kenBurnsAnchor.x <= 1.0)
    #expect(portraitExtracted.kenBurnsAnchor.y >= 0.0 && portraitExtracted.kenBurnsAnchor.y <= 1.0)

    let portraitVideoStats = try await inspectCarrierVideo(at: portraitExtracted.videoFileURL)
    #expect(portraitVideoStats.naturalSize == CGSize(width: 300, height: 600))
    #expect(portraitVideoStats.preferredTransform == .identity)
    #expect(portraitVideoStats.frameCount == 4)

    let topThumbColor = sampleNormalizedRGB(
      in: portraitThumbCG,
      normalizedX: 0.5,
      normalizedY: 0.2
    )
    let bottomThumbColor = sampleNormalizedRGB(
      in: portraitThumbCG,
      normalizedX: 0.5,
      normalizedY: 0.8
    )
    let carrierFrameCG = try #require(
      await VideoThumbnailGenerator.shared.generateCGImage(
        for: AVURLAsset(url: portraitExtracted.videoFileURL),
        at: .zero,
        maximumSize: CGSize(width: 300, height: 600)
      )
    )
    let topCarrierColor = sampleNormalizedRGB(
      in: carrierFrameCG,
      normalizedX: 0.5,
      normalizedY: 0.2
    )
    let bottomCarrierColor = sampleNormalizedRGB(
      in: carrierFrameCG,
      normalizedX: 0.5,
      normalizedY: 0.8
    )
    #expect(abs(topThumbColor.red - bottomThumbColor.red) > 0.4)
    #expect(abs(topThumbColor.red - topCarrierColor.red) < 0.15)
    #expect(abs(bottomThumbColor.blue - bottomCarrierColor.blue) < 0.15)

    // 4. 16-bit grayscale CGImage downscales cleanly via the 8-bit sRGB CGContext without failing
    //    on unsupported source bitmapInfo / colorSpace combinations.
    let grayColorSpace = CGColorSpaceCreateDeviceGray()
    let grayBitmapInfo =
      CGImageAlphaInfo.none.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
    let grayContext = try #require(
      CGContext(
        data: nil,
        width: 1000,
        height: 500,
        bitsPerComponent: 16,
        bytesPerRow: 2000,
        space: grayColorSpace,
        bitmapInfo: grayBitmapInfo
      )
    )
    grayContext.setFillColor(gray: 0.7, alpha: 1.0)
    grayContext.fill(CGRect(x: 0, y: 0, width: 1000, height: 500))
    let gray16Image = try #require(grayContext.makeImage())
    let downscaledGray = try #require(
      StaticPhotoVideoExtractor.downscaleUprightImage(gray16Image, maxPixelSize: 240)
    )
    #expect(downscaledGray.width == 240)
    #expect(downscaledGray.height == 120)
  }
}

private actor PreviewRebuildTestEngine: VideoMerging {
  private let initialClips: [ClipItem]
  private let realEngine: VideoMergeEngine
  private let prepareHandler: @Sendable ([ClipItem]) async throws -> [ClipItem]
  private let previewBuildHook: (@Sendable () async throws -> Void)?
  private let authStatusBox = LockedValue<PHAuthorizationStatus>(.denied)

  init(
    initialClips: [ClipItem],
    realEngine: VideoMergeEngine,
    prepareHandler: @escaping @Sendable ([ClipItem]) async throws -> [ClipItem],
    previewBuildHook: (@Sendable () async throws -> Void)? = nil
  ) {
    self.initialClips = initialClips
    self.realEngine = realEngine
    self.prepareHandler = prepareHandler
    self.previewBuildHook = previewBuildHook
  }

  nonisolated func setPhotoAuthorizationStatus(_ status: PHAuthorizationStatus) {
    authStatusBox.value = status
  }

  nonisolated func photoLibraryAuthorizationStatus() -> PHAuthorizationStatus {
    return authStatusBox.value
  }

  func loadClips(
    from extensionItems: [NSExtensionItem],
    maxCount: Int?,
    onProgress: (@Sendable (Int, Int) -> Void)?
  ) async throws -> [ClipItem] {
    return initialClips
  }

  func loadClips(
    from providers: [NSItemProvider],
    assetIdentifiers: [String?],
    maxCount: Int?,
    onProgress: (@Sendable (Int, Int) -> Void)?
  ) async throws -> [ClipItem] {
    return []
  }

  func prepareClipsForMerge(clips: [ClipItem]) async throws -> [ClipItem] {
    return try await prepareHandler(clips)
  }

  func makePreviewComposition(
    clips: [ClipItem],
    configuration: MergeConfiguration
  ) async throws -> PreviewCompositionSpec {
    try await previewBuildHook?()
    return try await realEngine.makePreviewComposition(
      clips: clips,
      configuration: configuration
    )
  }

  func mergeAndSave(
    clips: [ClipItem],
    configuration: MergeConfiguration,
    onPhaseChange: (@Sendable (MergePhase) -> Void)?
  ) async throws -> MergeResult {
    throw VideoMergeError.cancelled
  }

  func deleteSourceAssets(localIdentifiers: [String]) async throws -> Bool {
    return false
  }

  func performSourceAssetCleanup(
    localIdentifiers: [String]
  ) async throws -> SourceCleanupExecutionResult {
    return .skippedNoDeletableAssets
  }

  nonisolated func refreshTemporaryFilesHeartbeat(for clips: [ClipItem]) {}

  nonisolated func cleanupTemporaryFile(for clip: ClipItem) {}

  nonisolated func cleanupTemporaryFiles(for clips: [ClipItem]) {}
}

@MainActor
private final class MockContextMenuInteractionAnimator: NSObject, UIContextMenuInteractionAnimating
{
  var previewViewController: UIViewController?
  private var completions: [() -> Void] = []

  func addAnimations(_ animations: @escaping () -> Void) {
    animations()
  }

  func addCompletion(_ completion: @escaping () -> Void) {
    completions.append(completion)
  }

  func runCompletions() {
    let queued = completions
    completions.removeAll()
    for completion in queued {
      completion()
    }
  }
}

@MainActor
private func findAVPlayerViewController(in root: UIViewController) -> AVPlayerViewController? {
  if let playerController = root as? AVPlayerViewController {
    return playerController
  }

  for child in root.children {
    if let match = findAVPlayerViewController(in: child) {
      return match
    }
  }

  return nil
}

@MainActor
private final class MockFullScreenTransitionCoordinator:
  NSObject,
  UIViewControllerTransitionCoordinator
{
  private var completions: [(any UIViewControllerTransitionCoordinatorContext) -> Void] = []

  var isAnimated: Bool {
    return false
  }

  var presentationStyle: UIModalPresentationStyle {
    return .fullScreen
  }

  var initiallyInteractive: Bool {
    return false
  }

  var isInterruptible: Bool {
    return false
  }

  var isInteractive: Bool {
    return false
  }

  var isCancelled: Bool {
    return false
  }

  var transitionDuration: TimeInterval {
    return 0
  }

  var percentComplete: CGFloat {
    return 1
  }

  var completionVelocity: CGFloat {
    return 1
  }

  var completionCurve: UIView.AnimationCurve {
    return .easeInOut
  }

  var containerView: UIView {
    return UIView()
  }

  var targetTransform: CGAffineTransform {
    return .identity
  }

  func viewController(forKey key: UITransitionContextViewControllerKey) -> UIViewController? {
    return nil
  }

  func view(forKey key: UITransitionContextViewKey) -> UIView? {
    return nil
  }

  func animate(
    alongsideTransition animation: ((any UIViewControllerTransitionCoordinatorContext) -> Void)?,
    completion: ((any UIViewControllerTransitionCoordinatorContext) -> Void)? = nil
  ) -> Bool {
    animation?(self)
    if let completion {
      completions.append(completion)
    }

    return true
  }

  func animateAlongsideTransition(
    in view: UIView?,
    animation: ((any UIViewControllerTransitionCoordinatorContext) -> Void)?,
    completion: ((any UIViewControllerTransitionCoordinatorContext) -> Void)? = nil
  ) -> Bool {
    return animate(alongsideTransition: animation, completion: completion)
  }

  func notifyWhenInteractionEnds(
    _ handler: @escaping (any UIViewControllerTransitionCoordinatorContext) -> Void
  ) {}

  func notifyWhenInteractionChanges(
    _ handler: @escaping (any UIViewControllerTransitionCoordinatorContext) -> Void
  ) {}

  func runCompletions() {
    let queued = completions
    completions.removeAll()
    for completion in queued {
      completion(self)
    }
  }
}

@MainActor
private func findFirstSubview<TargetView: UIView>(
  ofType type: TargetView.Type,
  in rootView: UIView
) -> TargetView? {
  if let matched = rootView as? TargetView {
    return matched
  }

  for subview in rootView.subviews {
    if let matched = findFirstSubview(ofType: type, in: subview) {
      return matched
    }
  }

  return nil
}

private func srgbRelativeLuminance(red: CGFloat, green: CGFloat, blue: CGFloat) -> CGFloat {
  let linearize = { (channel: CGFloat) -> CGFloat in
    let clamped = min(1, max(0, channel))
    if clamped <= 0.04045 {
      return clamped / 12.92
    } else {
      return pow((clamped + 0.055) / 1.055, 2.4)
    }
  }

  let linR = linearize(red)
  let linG = linearize(green)
  let linB = linearize(blue)
  return 0.2126 * linR + 0.7152 * linG + 0.0722 * linB
}

private func wcagContrastRatio(
  foreground: UIColor,
  overOpaqueBackground background: UIColor
) -> CGFloat {
  var fgR: CGFloat = 0
  var fgG: CGFloat = 0
  var fgB: CGFloat = 0
  var fgA: CGFloat = 0
  _ = foreground.getRed(&fgR, green: &fgG, blue: &fgB, alpha: &fgA)

  var bgR: CGFloat = 0
  var bgG: CGFloat = 0
  var bgB: CGFloat = 0
  var bgA: CGFloat = 0
  _ = background.getRed(&bgR, green: &bgG, blue: &bgB, alpha: &bgA)

  let compositedR = fgR * fgA + bgR * (1 - fgA)
  let compositedG = fgG * fgA + bgG * (1 - fgA)
  let compositedB = fgB * fgA + bgB * (1 - fgA)

  let fgLuminance = srgbRelativeLuminance(red: compositedR, green: compositedG, blue: compositedB)
  let bgLuminance = srgbRelativeLuminance(red: bgR, green: bgG, blue: bgB)
  let lighter = max(fgLuminance, bgLuminance)
  let darker = min(fgLuminance, bgLuminance)
  return (lighter + 0.05) / (darker + 0.05)
}

private func renderedLuminanceExtremes(
  in image: UIImage,
  croppingTo rect: CGRect
) -> (min: CGFloat, max: CGFloat) {
  guard let cgImage = image.cgImage?.cropping(to: rect) else {
    return (min: 0, max: 0)
  }

  let width = cgImage.width
  let height = cgImage.height
  guard width > 0, height > 0 else {
    return (min: 0, max: 0)
  }

  let bytesPerPixel = 4
  let bytesPerRow = width * bytesPerPixel
  var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
  let colorSpace = CGColorSpaceCreateDeviceRGB()
  let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    | CGBitmapInfo.byteOrder32Big.rawValue
  guard
    let context = CGContext(
      data: &pixels,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: bytesPerRow,
      space: colorSpace,
      bitmapInfo: bitmapInfo
    )
  else {
    return (min: 0, max: 0)
  }

  context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

  var minLuminance: CGFloat = 1
  var maxLuminance: CGFloat = 0
  for pixelIndex in stride(from: 0, to: pixels.count, by: bytesPerPixel) {
    let red = CGFloat(pixels[pixelIndex]) / 255.0
    let green = CGFloat(pixels[pixelIndex + 1]) / 255.0
    let blue = CGFloat(pixels[pixelIndex + 2]) / 255.0
    let luminance = srgbRelativeLuminance(red: red, green: green, blue: blue)
    if luminance < minLuminance {
      minLuminance = luminance
    }

    if luminance > maxLuminance {
      maxLuminance = luminance
    }
  }

  return (min: minLuminance, max: maxLuminance)
}

private func dominantRGBForOffsetTest(
  in image: UIImage
) -> (red: Double, green: Double, blue: Double) {
  guard let cgImage = image.cgImage else {
    return (red: 0, green: 0, blue: 0)
  }

  let width = max(1, min(16, cgImage.width))
  let height = max(1, min(16, cgImage.height))
  let bytesPerPixel = 4
  let bytesPerRow = width * bytesPerPixel
  var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
  let colorSpace = CGColorSpaceCreateDeviceRGB()
  let bitmapInfo =
    CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
  guard
    let context = CGContext(
      data: &pixels,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: bytesPerRow,
      space: colorSpace,
      bitmapInfo: bitmapInfo
    )
  else {
    return (red: 0, green: 0, blue: 0)
  }

  context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

  var redSum: Double = 0
  var greenSum: Double = 0
  var blueSum: Double = 0
  let count = Double(width * height)
  for pixelIndex in stride(from: 0, to: pixels.count, by: bytesPerPixel) {
    redSum += Double(pixels[pixelIndex])
    greenSum += Double(pixels[pixelIndex + 1])
    blueSum += Double(pixels[pixelIndex + 2])
  }

  return (red: redSum / count, green: greenSum / count, blue: blueSum / count)
}

private nonisolated final class RecordingPhotoSubjectAnalyzer: PhotoSubjectAnalyzing {
  private let anchorToReturn: KenBurnsAnchor
  private let onAnalyze: @Sendable (CGImage) -> Void

  init(
    anchorToReturn: KenBurnsAnchor,
    onAnalyze: @escaping @Sendable (CGImage) -> Void
  ) {
    self.anchorToReturn = anchorToReturn
    self.onAnalyze = onAnalyze
  }

  func detectFocalAnchor(in image: CGImage) -> KenBurnsAnchor? {
    onAnalyze(image)
    return anchorToReturn
  }
}

private nonisolated struct CarrierVideoInspectionResult {
  let naturalSize: CGSize
  let preferredTransform: CGAffineTransform
  let durationSeconds: TimeInterval
  let frameCount: Int
}

private func writeTestImageFile(
  to fileURL: URL,
  utType: CFString,
  width: Int,
  height: Int,
  orientation: Int?,
  draw: (CGContext, CGFloat, CGFloat) -> Void
) throws {
  let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
  let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
  let context = try #require(
    CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: colorSpace,
      bitmapInfo: bitmapInfo
    )
  )
  draw(context, CGFloat(width), CGFloat(height))
  let cgImage = try #require(context.makeImage())
  let destination = try #require(
    CGImageDestinationCreateWithURL(fileURL as CFURL, utType, 1, nil)
  )
  var properties: [CFString: Any] = [:]
  if let orientation {
    properties[kCGImagePropertyOrientation] = orientation
  }

  CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
  #expect(CGImageDestinationFinalize(destination) == true)
}

private func inspectCarrierVideo(at videoURL: URL) async throws -> CarrierVideoInspectionResult {
  let asset = AVURLAsset(url: videoURL)
  let videoTracks = try await asset.loadTracks(withMediaType: .video)
  let audioTracks = try await asset.loadTracks(withMediaType: .audio)
  #expect(videoTracks.count == 1)
  #expect(audioTracks.isEmpty == true)
  let videoTrack = try #require(videoTracks.first)
  let naturalSize = try await videoTrack.load(.naturalSize)
  let preferredTransform = try await videoTrack.load(.preferredTransform)
  let duration = try await asset.load(.duration)

  let reader = try AVAssetReader(asset: asset)
  let output = AVAssetReaderTrackOutput(
    track: videoTrack,
    outputSettings: [
      kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
    ]
  )
  output.alwaysCopiesSampleData = false
  reader.add(output)
  #expect(reader.startReading() == true)
  var frameCount = 0
  while let sampleBuffer = output.copyNextSampleBuffer() {
    _ = sampleBuffer
    frameCount += 1
  }

  #expect(reader.status == .completed)
  return CarrierVideoInspectionResult(
    naturalSize: naturalSize,
    preferredTransform: preferredTransform,
    durationSeconds: duration.seconds,
    frameCount: frameCount
  )
}

private func sampleNormalizedRGB(
  in cgImage: CGImage,
  normalizedX: CGFloat,
  normalizedY: CGFloat
) -> (red: Double, green: Double, blue: Double) {
  let width = cgImage.width
  let height = cgImage.height
  guard width > 0, height > 0 else {
    return (red: 0, green: 0, blue: 0)
  }

  var pixel = [UInt8](repeating: 0, count: 4)
  let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
  let bitmapInfo =
    CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
  guard
    let context = CGContext(
      data: &pixel,
      width: 1,
      height: 1,
      bitsPerComponent: 8,
      bytesPerRow: 4,
      space: colorSpace,
      bitmapInfo: bitmapInfo
    )
  else {
    return (red: 0, green: 0, blue: 0)
  }

  let sampleX = min(CGFloat(width - 1), max(0, (CGFloat(width) * normalizedX).rounded(.down)))
  let sampleY = min(CGFloat(height - 1), max(0, (CGFloat(height) * normalizedY).rounded(.down)))
  context.translateBy(x: -sampleX, y: -(CGFloat(height - 1) - sampleY))
  context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
  return (
    red: Double(pixel[0]) / 255.0,
    green: Double(pixel[1]) / 255.0,
    blue: Double(pixel[2]) / 255.0
  )
}
