import Foundation
import UIKit

// MARK: - Shared Constants and Styling Helpers

enum ShareExtensionLimits {
  static let defaultMaxClipCount = 30

  static var maxClipCount: Int {
    maxClipCount(in: .main)
  }

  static func maxClipCount(in bundle: Bundle) -> Int {
    guard
      let nsExtension = bundle.object(forInfoDictionaryKey: "NSExtension") as? [String: Any],
      let attributes = nsExtension["NSExtensionAttributes"] as? [String: Any],
      let activationRule = attributes["NSExtensionActivationRule"] as? [String: Any],
      let configuredMax = activationRule["NSExtensionActivationSupportsMovieWithMaxCount"] as? Int,
      configuredMax > 0
    else {
      return defaultMaxClipCount
    }

    return configuredMax
  }
}

enum ClipListStyle {
  static let warningTintColor = UIColor.systemOrange.withAlphaComponent(0.10)
}

// MARK: - Collection View Snapshot & Scoped Reconfigure Diffing

nonisolated enum ClipListSectionID: Hashable, Sendable {
  case error
  case warning
  case clips
}

nonisolated enum ClipListRowID: Hashable, Sendable {
  case error
  case warning(ShareSheetWarningBanner.Kind)
  case clip(UUID)
}

struct ClipRowDisplayState: Equatable {
  let configuration: ClipRowContentConfiguration
  let showsReorderAccessory: Bool
  let isInteractionDisabled: Bool
}

struct WarningBannerDisplayState: Equatable {
  let banner: ShareSheetWarningBanner
}

struct ErrorBannerDisplayState: Equatable {
  let message: String
  let showsAddVideoAction: Bool
  let isInteractionDisabled: Bool
  let isAddingClips: Bool
}

struct ClipListSnapshotState: Equatable {
  var clips: [ClipItem] = []
  var highlightMode: HighlightMode = .off
  var analyzingHighlightClipIDs: Set<UUID> = []
  var errorMessage: String?
  var isSingleClipNotice = false
  var warningBanners: [ShareSheetWarningBanner] = []
  var orientationAudit: ClipOrientationAudit?
  var trimImpacts: [ClipTrimImpact] = []
  var sectionHeaderTitle = "Video Clips"
  var isInteractionDisabled = false
  var isAddingClips = false
  var canAddMoreClips = true

  init() {}

  init(
    clipState: ShareClipListState,
    configuration: MergeConfiguration,
    analyzingHighlightClipIDs: Set<UUID> = [],
    errorMessage: String?,
    isInteractionDisabled: Bool,
    isAddingClips: Bool,
    canAddMoreClips: Bool
  ) {
    self.clips = clipState.clips
    self.highlightMode = configuration.highlightMode
    self.analyzingHighlightClipIDs = analyzingHighlightClipIDs
    self.errorMessage = errorMessage
    let notice = clipState.noticeMessage(for: configuration)
    if let errorMessage, errorMessage == notice {
      self.isSingleClipNotice = true
    } else {
      self.isSingleClipNotice = false
    }

    self.warningBanners = clipState.warningBanners(for: configuration)
    self.orientationAudit = clipState.orientationAudit
    self.trimImpacts = clipState.trimImpacts(for: configuration)
    self.sectionHeaderTitle = clipState.sectionHeaderTitle
    self.isInteractionDisabled = isInteractionDisabled
    self.isAddingClips = isAddingClips
    self.canAddMoreClips = canAddMoreClips
  }

  var rowIdentifiers: [ClipListRowID] {
    var rows: [ClipListRowID] = []
    if errorMessage != nil {
      rows.append(.error)
    }

    rows.append(contentsOf: warningBanners.map { ClipListRowID.warning($0.kind) })
    rows.append(contentsOf: clips.map { ClipListRowID.clip($0.id) })
    return rows
  }

  func reconfiguredRows(
    comparedTo previousState: ClipListSnapshotState?,
    previousRowIDs: Set<ClipListRowID>
  ) -> [ClipListRowID] {
    return rowIdentifiers.filter { row in
      guard previousRowIDs.contains(row) else {
        return false
      }

      return shouldReconfigureRow(row, comparedTo: previousState)
    }
  }

  func shouldReconfigureRow(
    _ row: ClipListRowID,
    comparedTo previousState: ClipListSnapshotState?
  ) -> Bool {
    guard let previousState else {
      return true
    }

    switch row {
    case .error:
      return previousState.errorDisplayState != errorDisplayState
    case .warning(let kind):
      return previousState.warningDisplayState(for: kind) != warningDisplayState(for: kind)
    case .clip(let clipID):
      return previousState.clipDisplayState(for: clipID) != clipDisplayState(for: clipID)
    }
  }

  var errorDisplayState: ErrorBannerDisplayState? {
    guard let errorMessage else {
      return nil
    }

    return ErrorBannerDisplayState(
      message: errorMessage,
      showsAddVideoAction: isSingleClipNotice && canAddMoreClips,
      isInteractionDisabled: isInteractionDisabled,
      isAddingClips: isAddingClips
    )
  }

  func clipDisplayState(for clipID: UUID) -> ClipRowDisplayState? {
    guard let index = clips.firstIndex(where: { $0.id == clipID }) else {
      return nil
    }

    let clip = clips[index]
    let isMismatched = orientationAudit?.isMismatched(clip) ?? false
    let hasMismatches = orientationAudit?.hasMismatches ?? false
    let showsReferenceOrientation = index == 0 && hasMismatches
    let trimImpact = trimImpacts.first(where: { $0.clipID == clip.id })

    let configuration = ClipRowContentConfiguration(
      orderIndex: index + 1,
      clip: clip,
      isOrientationMismatched: isMismatched,
      showsReferenceOrientation: showsReferenceOrientation,
      trimImpact: trimImpact,
      highlightMode: highlightMode,
      isAnalyzingHighlight: analyzingHighlightClipIDs.contains(clip.id)
    )
    return ClipRowDisplayState(
      configuration: configuration,
      showsReorderAccessory: clips.count >= 2,
      isInteractionDisabled: isInteractionDisabled
    )
  }

  func warningDisplayState(for kind: ShareSheetWarningBanner.Kind) -> WarningBannerDisplayState? {
    guard let banner = warningBanners.first(where: { $0.kind == kind }) else {
      return nil
    }

    return WarningBannerDisplayState(banner: banner)
  }

  static func == (lhs: ClipListSnapshotState, rhs: ClipListSnapshotState) -> Bool {
    guard
      lhs.clips.count == rhs.clips.count,
      lhs.highlightMode == rhs.highlightMode,
      lhs.analyzingHighlightClipIDs == rhs.analyzingHighlightClipIDs,
      lhs.errorMessage == rhs.errorMessage,
      lhs.isSingleClipNotice == rhs.isSingleClipNotice,
      lhs.warningBanners == rhs.warningBanners,
      lhs.orientationAudit == rhs.orientationAudit,
      lhs.trimImpacts == rhs.trimImpacts,
      lhs.sectionHeaderTitle == rhs.sectionHeaderTitle,
      lhs.isInteractionDisabled == rhs.isInteractionDisabled,
      lhs.isAddingClips == rhs.isAddingClips,
      lhs.canAddMoreClips == rhs.canAddMoreClips
    else {
      return false
    }

    for (leftClip, rightClip) in zip(lhs.clips, rhs.clips) {
      let matches =
        leftClip.id == rightClip.id
        && leftClip.duration == rightClip.duration
        && leftClip.manualTrimRange == rightClip.manualTrimRange
        && leftClip.highlightTrimRange == rightClip.highlightTrimRange
        && leftClip.suppressesHighlightTrim == rightClip.suppressesHighlightTrim
        && leftClip.isMuted == rightClip.isMuted
        && leftClip.playbackSpeed == rightClip.playbackSpeed
        && leftClip.creationDate == rightClip.creationDate
        && leftClip.hasTimeScaling == rightClip.hasTimeScaling
        && leftClip.isStaticPhoto == rightClip.isStaticPhoto
        && leftClip.kenBurnsAnchor == rightClip.kenBurnsAnchor
      if !matches {
        return false
      }
    }

    return true
  }
}

extension UIFont {
  static func monospacedHeadlineFont() -> UIFont {
    monospacedDigitFont(forTextStyle: .headline)
  }

  static func monospacedDigitFont(
    forTextStyle textStyle: UIFont.TextStyle,
    weight: UIFont.Weight? = nil
  ) -> UIFont {
    let baseFont: UIFont
    if let weight {
      baseFont = preferredFont(forTextStyle: textStyle, weight: weight)
    } else {
      baseFont = UIFont.preferredFont(forTextStyle: textStyle)
    }

    let descriptor = baseFont.fontDescriptor.addingAttributes([
      .featureSettings: [
        [
          UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
          UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
        ],
      ],
    ])
    return UIFont(descriptor: descriptor, size: 0)
  }

  static func preferredFont(
    forTextStyle textStyle: UIFont.TextStyle,
    weight: UIFont.Weight
  ) -> UIFont {
    let descriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: textStyle)
      .addingAttributes([
        .traits: [
          UIFontDescriptor.TraitKey.weight: weight,
        ],
      ])
    return UIFont(descriptor: descriptor, size: 0)
  }
}

extension UIView {
  /// Updates `isHidden` only when the value changes, avoiding `UIStackView` visibility-state
  /// glitches when reconfiguring cells inside animated diffable snapshot updates.
  func setHiddenIfNeeded(_ hidden: Bool) {
    if isHidden != hidden {
      isHidden = hidden
    }
  }

  /// Locks vertical hugging and compression resistance so self-sizing cells never clip stacked rows.
  func requireVerticalSizing() {
    setContentCompressionResistancePriority(.required, for: .vertical)
    setContentHuggingPriority(.required, for: .vertical)
  }
}

// MARK: - Clip Row Content Configuration

struct ClipRowContentConfiguration: UIContentConfiguration, Equatable {
  let orderIndex: Int
  let clip: ClipItem
  let isOrientationMismatched: Bool
  let showsReferenceOrientation: Bool
  let trimImpact: ClipTrimImpact?
  var highlightMode: HighlightMode = .off
  var isAnalyzingHighlight: Bool = false

  var hasWarningHighlight: Bool {
    let hasTrimWarning = trimImpact?.showsWarningHighlight ?? false
    if isOrientationMismatched || hasTrimWarning {
      return true
    } else {
      return false
    }
  }

  /// Subtitle badge text describing this clip's active or pending Highlight Mode window,
  /// reconciled with any Auto-Trim tail cut or complete removal so both features never conflict.
  var highlightBadgeText: String? {
    if clip.isStaticPhoto || clip.hasManualTrimOverride {
      return nil
    }

    if let trimImpact, trimImpact.isCompletelyRemoved {
      return nil
    }

    if isAnalyzingHighlight {
      return "Finding highlight…"
    }

    if let highlightRange = clip.highlightTrimRange {
      if let trimImpact, trimImpact.trimmedDuration > MergeConfiguration.autoTrimTolerance {
        let sourceTrimmedDuration = trimImpact.trimmedDuration * clip.playbackSpeed.multiplier
        let adjustedEnd = max(highlightRange.start, highlightRange.end - sourceTrimmedDuration)
        let adjustedRange = ClipTrimRange(start: highlightRange.start, end: adjustedEnd)
        return adjustedRange.formattedBadge(untrimmedDuration: clip.untrimmedDuration)
      }

      return highlightRange.formattedBadge(untrimmedDuration: clip.untrimmedDuration)
    }

    if highlightMode.isEnabled, clip.untrimmedDuration > 0 {
      if let trimImpact, trimImpact.trimmedDuration > MergeConfiguration.autoTrimTolerance {
        let sourceTrimmedDuration = trimImpact.trimmedDuration * clip.playbackSpeed.multiplier
        let adjustedEnd = max(0, clip.untrimmedDuration - sourceTrimmedDuration)
        let adjustedRange = ClipTrimRange(start: 0, end: adjustedEnd)
        return adjustedRange.formattedBadge(untrimmedDuration: clip.untrimmedDuration)
      }

      let formattedFullEnd = DurationFormatter.format(clip.untrimmedDuration)
      if formattedFullEnd == "0:00" {
        return
          "\(DurationFormatter.formatTenths(0))–\(DurationFormatter.formatTenths(clip.untrimmedDuration))"
      }

      return "\(DurationFormatter.format(0))–\(formattedFullEnd)"
    }

    return nil
  }

  static func == (lhs: ClipRowContentConfiguration, rhs: ClipRowContentConfiguration) -> Bool {
    return lhs.orderIndex == rhs.orderIndex
      && lhs.clip == rhs.clip
      && lhs.clip.isMuted == rhs.clip.isMuted
      && lhs.clip.playbackSpeed == rhs.clip.playbackSpeed
      && lhs.clip.duration == rhs.clip.duration
      && lhs.clip.manualTrimRange == rhs.clip.manualTrimRange
      && lhs.clip.highlightTrimRange == rhs.clip.highlightTrimRange
      && lhs.clip.suppressesHighlightTrim == rhs.clip.suppressesHighlightTrim
      && lhs.clip.creationDate == rhs.clip.creationDate
      && lhs.clip.hasTimeScaling == rhs.clip.hasTimeScaling
      && lhs.clip.isStaticPhoto == rhs.clip.isStaticPhoto
      && lhs.clip.kenBurnsAnchor == rhs.clip.kenBurnsAnchor
      && lhs.isOrientationMismatched == rhs.isOrientationMismatched
      && lhs.showsReferenceOrientation == rhs.showsReferenceOrientation
      && lhs.trimImpact == rhs.trimImpact
      && lhs.highlightMode == rhs.highlightMode
      && lhs.isAnalyzingHighlight == rhs.isAnalyzingHighlight
  }

  func makeContentView() -> UIView & UIContentView {
    ClipRowContentView(configuration: self)
  }

  func updated(for state: UIConfigurationState) -> ClipRowContentConfiguration {
    self
  }
}

final class ClipRowContentView: UIView, UIContentView {
  var configuration: UIContentConfiguration {
    didSet {
      if let config = configuration as? ClipRowContentConfiguration {
        apply(config)
      }
    }
  }

  private var currentConfig: ClipRowContentConfiguration

  let thumbnailContainer = UIView()
  let thumbnailImageView = UIImageView()
  let placeholderIconView = UIImageView()
  private let durationLabel = UILabel()
  let captureTimeLabel = UILabel()
  let photoStack = UIStackView()
  private let photoIconView = UIImageView()
  private let photoLabel = UILabel()
  let orientationStack = UIStackView()
  private let orientationIconView = UIImageView()
  private let orientationLabel = UILabel()
  let manualTrimStack = UIStackView()
  private let manualTrimIconView = UIImageView()
  let manualTrimLabel = UILabel()
  let highlightTrimStack = UIStackView()
  private let highlightTrimIconView = UIImageView()
  let highlightTrimLabel = UILabel()
  let speedStack = UIStackView()
  private let speedIconView = UIImageView()
  let speedLabel = UILabel()
  let mutedStack = UIStackView()
  private let mutedIconView = UIImageView()
  let mutedLabel = UILabel()
  let trimStack = UIStackView()
  let trimIconView = UIImageView()
  let trimLabel = UILabel()

  init(configuration: ClipRowContentConfiguration) {
    self.configuration = configuration
    self.currentConfig = configuration
    super.init(frame: .zero)
    setupViews()
    apply(configuration)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    updateThumbnailBorderColor()
  }

  private func setupViews() {
    directionalLayoutMargins = NSDirectionalEdgeInsets(
      top: 10,
      leading: 16,
      bottom: 10,
      trailing: 12
    )

    thumbnailContainer.translatesAutoresizingMaskIntoConstraints = false
    thumbnailContainer.backgroundColor = .secondarySystemFill
    thumbnailContainer.layer.cornerRadius = 8
    thumbnailContainer.layer.cornerCurve = .continuous
    thumbnailContainer.clipsToBounds = true

    thumbnailImageView.translatesAutoresizingMaskIntoConstraints = false
    thumbnailImageView.contentMode = .scaleAspectFill
    thumbnailImageView.clipsToBounds = true
    thumbnailContainer.addSubview(thumbnailImageView)

    placeholderIconView.translatesAutoresizingMaskIntoConstraints = false
    placeholderIconView.contentMode = .scaleAspectFit
    placeholderIconView.tintColor = .secondaryLabel
    placeholderIconView.image = UIImage(
      systemName: "video.fill",
      withConfiguration: UIImage.SymbolConfiguration(textStyle: .subheadline)
    )
    thumbnailContainer.addSubview(placeholderIconView)

    durationLabel.font = .monospacedHeadlineFont()
    durationLabel.adjustsFontForContentSizeCategory = true
    durationLabel.textColor = .label
    durationLabel.requireVerticalSizing()

    captureTimeLabel.font = .preferredFont(forTextStyle: .footnote)
    captureTimeLabel.adjustsFontForContentSizeCategory = true
    captureTimeLabel.textColor = .secondaryLabel
    captureTimeLabel.requireVerticalSizing()

    orientationIconView.contentMode = .scaleAspectFit
    orientationIconView.setContentHuggingPriority(.required, for: .horizontal)
    orientationIconView.requireVerticalSizing()

    orientationLabel.font = .preferredFont(forTextStyle: .caption1)
    orientationLabel.adjustsFontForContentSizeCategory = true
    orientationLabel.requireVerticalSizing()

    orientationStack.axis = .horizontal
    orientationStack.alignment = .center
    orientationStack.spacing = 4
    orientationStack.addArrangedSubview(orientationIconView)
    orientationStack.addArrangedSubview(orientationLabel)

    manualTrimIconView.contentMode = .scaleAspectFit
    manualTrimIconView.setContentHuggingPriority(.required, for: .horizontal)
    manualTrimIconView.requireVerticalSizing()
    manualTrimIconView.image = UIImage(
      systemName: "scissors",
      withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption2)
    )
    manualTrimIconView.tintColor = .secondaryLabel

    manualTrimLabel.font = .monospacedDigitFont(forTextStyle: .caption1)
    manualTrimLabel.adjustsFontForContentSizeCategory = true
    manualTrimLabel.textColor = .secondaryLabel
    manualTrimLabel.requireVerticalSizing()

    manualTrimStack.axis = .horizontal
    manualTrimStack.alignment = .center
    manualTrimStack.spacing = 4
    manualTrimStack.addArrangedSubview(manualTrimIconView)
    manualTrimStack.addArrangedSubview(manualTrimLabel)

    highlightTrimIconView.contentMode = .scaleAspectFit
    highlightTrimIconView.setContentHuggingPriority(.required, for: .horizontal)
    highlightTrimIconView.requireVerticalSizing()
    highlightTrimIconView.image = UIImage(
      systemName: "sparkles",
      withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption2)
    )
    highlightTrimIconView.tintColor = tintColor

    highlightTrimLabel.font = .monospacedDigitFont(forTextStyle: .caption1)
    highlightTrimLabel.adjustsFontForContentSizeCategory = true
    highlightTrimLabel.textColor = .secondaryLabel
    highlightTrimLabel.requireVerticalSizing()

    highlightTrimStack.axis = .horizontal
    highlightTrimStack.alignment = .center
    highlightTrimStack.spacing = 4
    highlightTrimStack.addArrangedSubview(highlightTrimIconView)
    highlightTrimStack.addArrangedSubview(highlightTrimLabel)

    speedIconView.contentMode = .scaleAspectFit
    speedIconView.setContentHuggingPriority(.required, for: .horizontal)
    speedIconView.requireVerticalSizing()
    speedIconView.image = UIImage(
      systemName: SystemSymbolCompatibility.shared.playbackSpeed,
      withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption2)
    )
    speedIconView.tintColor = .secondaryLabel

    speedLabel.font = .monospacedDigitFont(forTextStyle: .caption1)
    speedLabel.adjustsFontForContentSizeCategory = true
    speedLabel.textColor = .secondaryLabel
    speedLabel.requireVerticalSizing()

    speedStack.axis = .horizontal
    speedStack.alignment = .center
    speedStack.spacing = 4
    speedStack.addArrangedSubview(speedIconView)
    speedStack.addArrangedSubview(speedLabel)

    mutedIconView.contentMode = .scaleAspectFit
    mutedIconView.setContentHuggingPriority(.required, for: .horizontal)
    mutedIconView.requireVerticalSizing()
    mutedIconView.image = UIImage(
      systemName: "speaker.slash.fill",
      withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption2)
    )
    mutedIconView.tintColor = .secondaryLabel

    mutedLabel.font = .preferredFont(forTextStyle: .caption1)
    mutedLabel.adjustsFontForContentSizeCategory = true
    mutedLabel.textColor = .secondaryLabel
    mutedLabel.text = "Muted"
    mutedLabel.requireVerticalSizing()

    mutedStack.axis = .horizontal
    mutedStack.alignment = .center
    mutedStack.spacing = 4
    mutedStack.addArrangedSubview(mutedIconView)
    mutedStack.addArrangedSubview(mutedLabel)

    trimIconView.contentMode = .scaleAspectFit
    trimIconView.setContentHuggingPriority(.required, for: .horizontal)
    trimIconView.requireVerticalSizing()

    trimLabel.font = .preferredFont(forTextStyle: .caption1)
    trimLabel.adjustsFontForContentSizeCategory = true
    trimLabel.requireVerticalSizing()

    trimStack.axis = .horizontal
    trimStack.alignment = .center
    trimStack.spacing = 4
    trimStack.addArrangedSubview(trimIconView)
    trimStack.addArrangedSubview(trimLabel)

    photoIconView.contentMode = .scaleAspectFit
    photoIconView.setContentHuggingPriority(.required, for: .horizontal)
    photoIconView.requireVerticalSizing()
    photoIconView.image = UIImage(
      systemName: "photo",
      withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption2)
    )
    photoIconView.tintColor = .secondaryLabel

    photoLabel.font = .preferredFont(forTextStyle: .caption1)
    photoLabel.adjustsFontForContentSizeCategory = true
    photoLabel.textColor = .secondaryLabel
    photoLabel.text = "Photo"
    photoLabel.requireVerticalSizing()

    photoStack.axis = .horizontal
    photoStack.alignment = .center
    photoStack.spacing = 4
    photoStack.addArrangedSubview(photoIconView)
    photoStack.addArrangedSubview(photoLabel)

    let textStack = UIStackView(arrangedSubviews: [
      durationLabel,
      captureTimeLabel,
      photoStack,
      orientationStack,
      manualTrimStack,
      highlightTrimStack,
      speedStack,
      mutedStack,
      trimStack,
    ])
    textStack.axis = .vertical
    textStack.alignment = .leading
    textStack.spacing = 3

    let mainStack = UIStackView(arrangedSubviews: [thumbnailContainer, textStack])
    mainStack.translatesAutoresizingMaskIntoConstraints = false
    mainStack.axis = .horizontal
    mainStack.alignment = .center
    mainStack.spacing = 12
    addSubview(mainStack)

    let minHeightConstraint = mainStack.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
    minHeightConstraint.priority = UILayoutPriority(999)

    let bottomConstraint = mainStack.bottomAnchor.constraint(
      equalTo: layoutMarginsGuide.bottomAnchor
    )
    bottomConstraint.priority = UILayoutPriority(999)

    NSLayoutConstraint.activate([
      thumbnailContainer.widthAnchor.constraint(equalToConstant: 80),
      thumbnailContainer.heightAnchor.constraint(equalToConstant: 45),

      thumbnailImageView.topAnchor.constraint(equalTo: thumbnailContainer.topAnchor),
      thumbnailImageView.bottomAnchor.constraint(equalTo: thumbnailContainer.bottomAnchor),
      thumbnailImageView.leadingAnchor.constraint(equalTo: thumbnailContainer.leadingAnchor),
      thumbnailImageView.trailingAnchor.constraint(equalTo: thumbnailContainer.trailingAnchor),

      placeholderIconView.centerXAnchor.constraint(equalTo: thumbnailContainer.centerXAnchor),
      placeholderIconView.centerYAnchor.constraint(equalTo: thumbnailContainer.centerYAnchor),

      mainStack.topAnchor.constraint(equalTo: layoutMarginsGuide.topAnchor),
      bottomConstraint,
      mainStack.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
      mainStack.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
      minHeightConstraint,
    ])

    isAccessibilityElement = true
  }

  private func apply(_ config: ClipRowContentConfiguration) {
    currentConfig = config

    if let image = config.clip.thumbnail {
      thumbnailImageView.image = image
      thumbnailImageView.setHiddenIfNeeded(false)
      placeholderIconView.setHiddenIfNeeded(true)
    } else {
      let placeholderSymbol: String
      if config.clip.isStaticPhoto {
        placeholderSymbol = "photo.fill"
      } else {
        placeholderSymbol = "video.fill"
      }

      placeholderIconView.image = UIImage(
        systemName: placeholderSymbol,
        withConfiguration: UIImage.SymbolConfiguration(textStyle: .subheadline)
      )
      thumbnailImageView.image = nil
      thumbnailImageView.setHiddenIfNeeded(true)
      placeholderIconView.setHiddenIfNeeded(false)
    }

    if config.hasWarningHighlight {
      thumbnailContainer.layer.borderWidth = 1.5
    } else {
      thumbnailContainer.layer.borderWidth = 0.5
    }

    updateThumbnailBorderColor()

    durationLabel.text = config.clip.formattedDuration

    if let captureTime = config.clip.formattedCaptureTime {
      captureTimeLabel.text = captureTime
      captureTimeLabel.setHiddenIfNeeded(false)
    } else {
      captureTimeLabel.text = nil
      captureTimeLabel.setHiddenIfNeeded(true)
    }

    if config.clip.isStaticPhoto {
      photoStack.setHiddenIfNeeded(false)
    } else {
      photoStack.setHiddenIfNeeded(true)
    }

    if config.isOrientationMismatched, let orientation = config.clip.orientation {
      orientationIconView.image = UIImage(
        systemName: "exclamationmark.triangle.fill",
        withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption2)
      )
      orientationIconView.tintColor = .systemOrange
      orientationLabel.text = orientation.displayName
      orientationLabel.font = .preferredFont(forTextStyle: .caption1, weight: .semibold)
      orientationLabel.textColor = .systemOrange
      orientationStack.setHiddenIfNeeded(false)
    } else if config.showsReferenceOrientation, let orientation = config.clip.orientation {
      orientationIconView.image = UIImage(
        systemName: orientation.symbolName,
        withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption2)
      )
      orientationIconView.tintColor = .secondaryLabel
      orientationLabel.text = orientation.displayName
      orientationLabel.font = .preferredFont(forTextStyle: .caption1)
      orientationLabel.textColor = .secondaryLabel
      orientationStack.setHiddenIfNeeded(false)
    } else {
      orientationStack.setHiddenIfNeeded(true)
    }

    if let manualTrimBadge = config.clip.formattedManualTrimBadge {
      manualTrimLabel.text = manualTrimBadge
      manualTrimStack.setHiddenIfNeeded(false)
    } else {
      manualTrimLabel.text = nil
      manualTrimStack.setHiddenIfNeeded(true)
    }

    if let highlightBadge = config.highlightBadgeText {
      highlightTrimIconView.tintColor = tintColor
      highlightTrimLabel.text = highlightBadge
      highlightTrimStack.setHiddenIfNeeded(false)
    } else {
      highlightTrimLabel.text = nil
      highlightTrimStack.setHiddenIfNeeded(true)
    }

    if config.clip.isSpedUp && !config.clip.isStaticPhoto {
      speedLabel.text = config.clip.playbackSpeed.displayName
      speedStack.setHiddenIfNeeded(false)
    } else {
      speedLabel.text = nil
      speedStack.setHiddenIfNeeded(true)
    }

    if config.clip.isMuted {
      mutedStack.setHiddenIfNeeded(false)
    } else {
      mutedStack.setHiddenIfNeeded(true)
    }

    if let trimImpact = config.trimImpact {
      trimIconView.image = UIImage(
        systemName: "scissors",
        withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption2)
      )
      trimLabel.text = trimImpact.rowBadgeText
      if trimImpact.showsWarningHighlight {
        trimIconView.tintColor = .systemOrange
        trimLabel.font = .monospacedDigitFont(forTextStyle: .caption1, weight: .semibold)
        trimLabel.textColor = .systemOrange
      } else {
        trimIconView.tintColor = .secondaryLabel
        trimLabel.font = .monospacedDigitFont(forTextStyle: .caption1)
        trimLabel.textColor = .secondaryLabel
      }

      trimStack.setHiddenIfNeeded(false)
    } else {
      trimStack.setHiddenIfNeeded(true)
    }

    accessibilityLabel = Self.makeAccessibilityLabel(for: config)
    invalidateIntrinsicContentSize()
    setNeedsLayout()
  }

  private func updateThumbnailBorderColor() {
    let resolvedColor: UIColor
    if currentConfig.hasWarningHighlight {
      resolvedColor = UIColor.systemOrange.withAlphaComponent(0.85)
    } else {
      resolvedColor = UIColor.separator.withAlphaComponent(0.35)
    }

    thumbnailContainer.layer.borderColor = resolvedColor.resolvedColor(with: traitCollection).cgColor
  }

  private static func makeAccessibilityLabel(for config: ClipRowContentConfiguration) -> String {
    var parts = [
      "Clip \(config.orderIndex)",
      "duration \(config.clip.formattedDuration)",
    ]

    if config.clip.isStaticPhoto {
      parts.append("photo")
    }

    if let captureTime = config.clip.formattedCaptureTime {
      parts.append("recorded at \(captureTime)")
    }

    if config.isOrientationMismatched, let orientation = config.clip.orientation {
      parts.append("\(orientation.displayName), different orientation from first clip")
    } else if config.showsReferenceOrientation, let orientation = config.clip.orientation {
      parts.append("\(orientation.displayName), sets output orientation")
    }

    if let manualTrimBadge = config.clip.formattedManualTrimBadge {
      parts.append("trimmed to \(manualTrimBadge)")
    } else if let highlightBadge = config.highlightBadgeText {
      if config.isAnalyzingHighlight {
        parts.append("finding highlight")
      } else {
        parts.append("highlight \(highlightBadge)")
      }
    }

    if config.clip.isSpedUp && !config.clip.isStaticPhoto {
      parts.append("\(config.clip.playbackSpeed.displayName) speed")
    }

    if config.clip.isMuted {
      parts.append("muted")
    }

    if let trimImpact = config.trimImpact {
      parts.append(trimImpact.rowBadgeText)
    }

    return parts.joined(separator: ", ")
  }
}

// MARK: - Banner Content Configuration

struct BannerAction {
  let title: String
  let systemImage: String
  let isProminent: Bool
  let showsActivityIndicator: Bool
  let isEnabled: Bool
  let handler: () -> Void
}

struct BannerContentConfiguration: UIContentConfiguration {
  let symbolName: String
  let iconColor: UIColor
  let title: String?
  let message: String
  let actions: [BannerAction]

  func makeContentView() -> UIView & UIContentView {
    BannerContentView(configuration: self)
  }

  func updated(for state: UIConfigurationState) -> BannerContentConfiguration {
    self
  }
}

final class BannerContentView: UIView, UIContentView {
  var configuration: UIContentConfiguration {
    didSet {
      if let config = configuration as? BannerContentConfiguration {
        apply(config)
      }
    }
  }

  private let iconView = UIImageView()
  let titleLabel = UILabel()
  let messageLabel = UILabel()
  let actionsStack = UIStackView()
  private let mainStack = UIStackView()

  init(configuration: BannerContentConfiguration) {
    self.configuration = configuration
    super.init(frame: .zero)
    setupViews()
    apply(configuration)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    if traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
      actionsStack.axis = .vertical
      actionsStack.alignment = .leading
    } else {
      actionsStack.axis = .horizontal
      actionsStack.alignment = .center
    }
  }

  private func setupViews() {
    directionalLayoutMargins = NSDirectionalEdgeInsets(
      top: 12,
      leading: 16,
      bottom: 12,
      trailing: 16
    )

    iconView.contentMode = .scaleAspectFit
    iconView.setContentHuggingPriority(.required, for: .horizontal)
    iconView.setContentCompressionResistancePriority(.required, for: .horizontal)
    iconView.isAccessibilityElement = false

    titleLabel.font = .preferredFont(forTextStyle: .subheadline, weight: .semibold)
    titleLabel.adjustsFontForContentSizeCategory = true
    titleLabel.textColor = .label
    titleLabel.requireVerticalSizing()

    messageLabel.font = .preferredFont(forTextStyle: .footnote)
    messageLabel.adjustsFontForContentSizeCategory = true
    messageLabel.numberOfLines = 0
    messageLabel.requireVerticalSizing()

    actionsStack.axis = .horizontal
    actionsStack.alignment = .center
    actionsStack.spacing = 8

    let textStack = UIStackView(arrangedSubviews: [titleLabel, messageLabel, actionsStack])
    textStack.axis = .vertical
    textStack.alignment = .leading
    textStack.spacing = 3
    textStack.setCustomSpacing(10, after: messageLabel)

    mainStack.translatesAutoresizingMaskIntoConstraints = false
    mainStack.axis = .horizontal
    mainStack.spacing = 10
    mainStack.addArrangedSubview(iconView)
    mainStack.addArrangedSubview(textStack)
    addSubview(mainStack)

    let bottomConstraint = mainStack.bottomAnchor.constraint(
      equalTo: layoutMarginsGuide.bottomAnchor
    )
    bottomConstraint.priority = UILayoutPriority(999)

    NSLayoutConstraint.activate([
      mainStack.topAnchor.constraint(equalTo: layoutMarginsGuide.topAnchor),
      bottomConstraint,
      mainStack.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
      mainStack.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
    ])
  }

  private func apply(_ config: BannerContentConfiguration) {
    iconView.tintColor = config.iconColor
    messageLabel.text = config.message

    if let title = config.title {
      iconView.image = UIImage(
        systemName: config.symbolName,
        withConfiguration: UIImage.SymbolConfiguration(textStyle: .callout)
      )
      titleLabel.text = title
      titleLabel.setHiddenIfNeeded(false)
      messageLabel.textColor = .secondaryLabel
      mainStack.alignment = .top
    } else {
      iconView.image = UIImage(
        systemName: config.symbolName,
        withConfiguration: UIImage.SymbolConfiguration(textStyle: .body)
      )
      titleLabel.text = nil
      titleLabel.setHiddenIfNeeded(true)
      messageLabel.textColor = .label
      mainStack.alignment = .center
    }

    for arrangedView in actionsStack.arrangedSubviews {
      actionsStack.removeArrangedSubview(arrangedView)
      arrangedView.removeFromSuperview()
    }

    if config.actions.isEmpty {
      actionsStack.setHiddenIfNeeded(true)
      isAccessibilityElement = true
      if let title = config.title {
        accessibilityLabel = "\(title). \(config.message)"
      } else {
        accessibilityLabel = config.message
      }
    } else {
      actionsStack.setHiddenIfNeeded(false)
      isAccessibilityElement = false
      accessibilityLabel = nil

      for action in config.actions {
        actionsStack.addArrangedSubview(makePillButton(for: action))
      }
    }

    invalidateIntrinsicContentSize()
    setNeedsLayout()
  }

  private func makePillButton(for action: BannerAction) -> UIButton {
    var buttonConfig: UIButton.Configuration
    if action.isProminent {
      buttonConfig = .tinted()
    } else {
      buttonConfig = .gray()
    }

    buttonConfig.cornerStyle = .capsule
    buttonConfig.buttonSize = .small
    buttonConfig.imagePadding = 5
    buttonConfig.contentInsets = NSDirectionalEdgeInsets(
      top: 6,
      leading: 10,
      bottom: 6,
      trailing: 10
    )
    buttonConfig.showsActivityIndicator = action.showsActivityIndicator

    var titleAttributes = AttributeContainer()
    titleAttributes.font = UIFont.preferredFont(forTextStyle: .footnote, weight: .semibold)
    buttonConfig.attributedTitle = AttributedString(action.title, attributes: titleAttributes)

    if !action.showsActivityIndicator {
      buttonConfig.image = UIImage(
        systemName: action.systemImage,
        withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1)
      )
    }

    let button = MinimumHitAreaButton(
      configuration: buttonConfig,
      primaryAction: UIAction { _ in
        action.handler()
      }
    )
    button.isEnabled = action.isEnabled
    return button
  }
}

/// `UIButton` subclass guaranteeing Apple HIG's 44x44pt minimum touch target even for compact
/// capsule action buttons inside list headers or inline banners.
final class MinimumHitAreaButton: UIButton {
  static let minimumHitDimension: CGFloat = 44

  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    let widthExpansion = max(0, Self.minimumHitDimension - bounds.width) / 2
    let heightExpansion = max(0, Self.minimumHitDimension - bounds.height) / 2
    let expandedBounds = bounds.insetBy(dx: -widthExpansion, dy: -heightExpansion)
    return expandedBounds.contains(point)
  }
}
