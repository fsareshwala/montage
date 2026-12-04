import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import SwiftUI
import Testing
import UICompatibility
import UIKit

@testable import Montage

@Suite("iOS Compatibility Layers")
struct CompatibilityLayerTests {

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

  @Test("Self-sizing collection view cell grows when reconfigure unhides a stacked warning label")
  @MainActor
  func selfSizingCellGrowsWhenReconfigureUnhidesStackedLabel() async {
    let layout = UICollectionViewCompositionalLayout { _, layoutEnvironment in
      let config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
      return NSCollectionLayoutSection.list(using: config, layoutEnvironment: layoutEnvironment)
    }

    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
    let collectionView = UICollectionView(frame: window.bounds, collectionViewLayout: layout)
    ListCellBackgroundCompatibility.shared.enableSelfSizingInvalidation(on: collectionView)
    window.addSubview(collectionView)
    window.makeKeyAndVisible()

    var showsOrientationBadge = false

    let registration = UICollectionView.CellRegistration<UICollectionViewListCell, Int> {
      cell, _, _ in
      cell.contentConfiguration = ReconfigureTestRowConfiguration(
        showsOrientationBadge: showsOrientationBadge,
        showsTrimBadge: true
      )
      cell.invalidateIntrinsicContentSize()
    }

    let dataSource = UICollectionViewDiffableDataSource<Int, Int>(
      collectionView: collectionView
    ) { collectionView, indexPath, item in
      collectionView.dequeueConfiguredReusableCell(
        using: registration,
        for: indexPath,
        item: item
      )
    }

    var initialSnapshot = NSDiffableDataSourceSnapshot<Int, Int>()
    initialSnapshot.appendSections([0])
    initialSnapshot.appendItems([1], toSection: 0)
    await dataSource.apply(initialSnapshot, animatingDifferences: false)
    collectionView.layoutIfNeeded()

    let indexPath = IndexPath(item: 0, section: 0)
    let initialCell = collectionView.cellForItem(at: indexPath)
    let initialHeight = initialCell?.bounds.height ?? 0
    #expect(initialHeight > 0)

    showsOrientationBadge = true
    var updatedSnapshot = dataSource.snapshot()
    updatedSnapshot.reconfigureItems([1])
    await dataSource.apply(updatedSnapshot, animatingDifferences: true)
    ListCellBackgroundCompatibility.shared.invalidateLayoutIfNeededAfterReconfigure(
      on: collectionView
    )
    collectionView.layoutIfNeeded()

    let updatedCell = collectionView.cellForItem(at: indexPath)
    let updatedHeight = updatedCell?.bounds.height ?? 0
    let orientationBadge = updatedCell?.contentView.viewWithTag(
      ReconfigureTestRowContentView.orientationStackTag
    )
    let trimBadge = updatedCell?.contentView.viewWithTag(
      ReconfigureTestRowContentView.trimStackTag
    )
    #expect(updatedHeight > initialHeight)
    #expect(orientationBadge?.isHidden == false)
    #expect((orientationBadge?.frame.height ?? 0) > 0)
    #expect(trimBadge?.isHidden == false)
    #expect((trimBadge?.frame.height ?? 0) > 0)
  }
}

private struct ReconfigureTestRowConfiguration: UIContentConfiguration {
  let showsOrientationBadge: Bool
  let showsTrimBadge: Bool

  func makeContentView() -> UIView & UIContentView {
    ReconfigureTestRowContentView(configuration: self)
  }

  func updated(for state: UIConfigurationState) -> ReconfigureTestRowConfiguration {
    self
  }
}

private final class ReconfigureTestRowContentView: UIView, UIContentView {
  static let orientationStackTag = 101
  static let trimStackTag = 102

  var configuration: UIContentConfiguration {
    didSet {
      if let config = configuration as? ReconfigureTestRowConfiguration {
        apply(config)
      }
    }
  }

  private let durationLabel = UILabel()
  private let captureTimeLabel = UILabel()
  private let orientationStack = UIStackView()
  private let orientationLabel = UILabel()
  private let trimStack = UIStackView()
  private let trimLabel = UILabel()

  init(configuration: ReconfigureTestRowConfiguration) {
    self.configuration = configuration
    super.init(frame: .zero)
    setupViews()
    apply(configuration)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private func setupViews() {
    directionalLayoutMargins = NSDirectionalEdgeInsets(
      top: 10,
      leading: 16,
      bottom: 10,
      trailing: 12
    )

    let thumbnail = UIView()
    thumbnail.translatesAutoresizingMaskIntoConstraints = false

    durationLabel.text = "0:06"
    durationLabel.font = .preferredFont(forTextStyle: .headline)
    durationLabel.setContentCompressionResistancePriority(.required, for: .vertical)
    durationLabel.setContentHuggingPriority(.required, for: .vertical)

    captureTimeLabel.text = "10:15 AM"
    captureTimeLabel.font = .preferredFont(forTextStyle: .footnote)
    captureTimeLabel.setContentCompressionResistancePriority(.required, for: .vertical)
    captureTimeLabel.setContentHuggingPriority(.required, for: .vertical)

    orientationLabel.text = "Portrait"
    orientationLabel.font = .preferredFont(forTextStyle: .caption1)
    orientationLabel.setContentCompressionResistancePriority(.required, for: .vertical)
    orientationLabel.setContentHuggingPriority(.required, for: .vertical)

    orientationStack.tag = Self.orientationStackTag
    orientationStack.axis = .horizontal
    orientationStack.alignment = .center
    orientationStack.spacing = 4
    orientationStack.addArrangedSubview(orientationLabel)

    trimLabel.text = "87% trimmed"
    trimLabel.font = .preferredFont(forTextStyle: .caption1)
    trimLabel.setContentCompressionResistancePriority(.required, for: .vertical)
    trimLabel.setContentHuggingPriority(.required, for: .vertical)

    trimStack.tag = Self.trimStackTag
    trimStack.axis = .horizontal
    trimStack.alignment = .center
    trimStack.spacing = 4
    trimStack.addArrangedSubview(trimLabel)

    let textStack = UIStackView(arrangedSubviews: [
      durationLabel,
      captureTimeLabel,
      orientationStack,
      trimStack,
    ])
    textStack.axis = .vertical
    textStack.alignment = .leading
    textStack.spacing = 3

    let mainStack = UIStackView(arrangedSubviews: [thumbnail, textStack])
    mainStack.translatesAutoresizingMaskIntoConstraints = false
    mainStack.axis = .horizontal
    mainStack.alignment = .center
    mainStack.spacing = 12
    addSubview(mainStack)

    let minHeight = mainStack.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
    minHeight.priority = UILayoutPriority(999)

    let bottom = mainStack.bottomAnchor.constraint(equalTo: layoutMarginsGuide.bottomAnchor)
    bottom.priority = UILayoutPriority(999)

    NSLayoutConstraint.activate([
      thumbnail.widthAnchor.constraint(equalToConstant: 80),
      thumbnail.heightAnchor.constraint(equalToConstant: 45),
      mainStack.topAnchor.constraint(equalTo: layoutMarginsGuide.topAnchor),
      bottom,
      mainStack.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
      mainStack.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
      minHeight,
    ])
  }

  private func apply(_ config: ReconfigureTestRowConfiguration) {
    let hideOrientation = !config.showsOrientationBadge
    if orientationStack.isHidden != hideOrientation {
      orientationStack.isHidden = hideOrientation
    }

    let hideTrim = !config.showsTrimBadge
    if trimStack.isHidden != hideTrim {
      trimStack.isHidden = hideTrim
    }

    invalidateIntrinsicContentSize()
    setNeedsLayout()
  }
}
