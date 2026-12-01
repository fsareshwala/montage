import SwiftUI
import UIKit

/// Native `UICollectionView` list for the Montage Share Sheet that provides both
/// always-visible trailing drag handles (`UICellAccessory.reorder(displayed: .always)`)
/// and standard iOS trailing swipe-left-to-remove actions without entering edit mode.
struct ClipListCollectionView: UIViewControllerRepresentable {
  let clips: [ClipItem]
  let configuration: MergeConfiguration
  let errorMessage: String?
  let warningBanner: ShareSheetWarningBanner?
  let orientationAudit: ClipOrientationAudit?
  let sectionHeaderTitle: String
  let isInteractionDisabled: Bool
  let isScrollDisabled: Bool
  let onReorder: ([UUID]) -> Void
  let onRemove: (UUID) -> Void

  func makeUIViewController(context: Context) -> ClipListCollectionViewController {
    let controller = ClipListCollectionViewController()
    controller.applyState(
      clips: clips,
      configuration: configuration,
      errorMessage: errorMessage,
      warningBanner: warningBanner,
      orientationAudit: orientationAudit,
      sectionHeaderTitle: sectionHeaderTitle,
      isInteractionDisabled: isInteractionDisabled,
      isScrollDisabled: isScrollDisabled,
      onReorder: onReorder,
      onRemove: onRemove
    )
    return controller
  }

  func updateUIViewController(
    _ uiViewController: ClipListCollectionViewController,
    context: Context
  ) {
    uiViewController.applyState(
      clips: clips,
      configuration: configuration,
      errorMessage: errorMessage,
      warningBanner: warningBanner,
      orientationAudit: orientationAudit,
      sectionHeaderTitle: sectionHeaderTitle,
      isInteractionDisabled: isInteractionDisabled,
      isScrollDisabled: isScrollDisabled,
      onReorder: onReorder,
      onRemove: onRemove
    )
  }
}

// MARK: - Collection View Controller

final class ClipListCollectionViewController: UIViewController, UICollectionViewDelegate {
  private enum SectionID: Hashable, Sendable {
    case error
    case warning
    case clips
  }

  private enum RowID: Hashable, Sendable {
    case error
    case warning
    case clip(UUID)
  }

  private var collectionView: UICollectionView!
  private var dataSource: UICollectionViewDiffableDataSource<SectionID, RowID>!

  private var clips: [ClipItem] = []
  private var configuration = MergeConfiguration()
  private var errorMessage: String?
  private var warningBanner: ShareSheetWarningBanner?
  private var orientationAudit: ClipOrientationAudit?
  private var sectionHeaderTitle = "Drag to Reorder"
  private var isInteractionDisabled = false
  private var onReorder: (([UUID]) -> Void)?
  private var onRemove: ((UUID) -> Void)?
  private var hasAppliedInitialSnapshot = false

  override func viewDidLoad() {
    super.viewDidLoad()

    view.backgroundColor = .systemGroupedBackground

    collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
    collectionView.translatesAutoresizingMaskIntoConstraints = false
    collectionView.backgroundColor = .systemGroupedBackground
    collectionView.alwaysBounceVertical = true
    collectionView.delegate = self

    view.addSubview(collectionView)
    NSLayoutConstraint.activate([
      collectionView.topAnchor.constraint(equalTo: view.topAnchor),
      collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
    ])

    setContentScrollView(collectionView, for: .top)
    setContentScrollView(collectionView, for: .bottom)

    configureDataSource()
    applySnapshot(animatingDifferences: false)
  }

  func applyState(
    clips: [ClipItem],
    configuration: MergeConfiguration,
    errorMessage: String?,
    warningBanner: ShareSheetWarningBanner?,
    orientationAudit: ClipOrientationAudit?,
    sectionHeaderTitle: String,
    isInteractionDisabled: Bool,
    isScrollDisabled: Bool,
    onReorder: @escaping ([UUID]) -> Void,
    onRemove: @escaping (UUID) -> Void
  ) {
    let previousClips = self.clips
    let previousError = self.errorMessage
    let previousWarning = self.warningBanner
    let previousAudit = self.orientationAudit
    let previousHeader = self.sectionHeaderTitle
    let previousDisabled = self.isInteractionDisabled

    self.clips = clips
    self.configuration = configuration
    self.errorMessage = errorMessage
    self.warningBanner = warningBanner
    self.orientationAudit = orientationAudit
    self.sectionHeaderTitle = sectionHeaderTitle
    self.isInteractionDisabled = isInteractionDisabled
    self.onReorder = onReorder
    self.onRemove = onRemove

    guard isViewLoaded else {
      return
    }

    collectionView.isScrollEnabled = !isScrollDisabled

    let clipsChanged = previousClips.map(\.id) != clips.map(\.id)
    let errorChanged = previousError != errorMessage
    let warningChanged = previousWarning != warningBanner
    let auditChanged = previousAudit != orientationAudit
    let headerChanged = previousHeader != sectionHeaderTitle
    let disabledChanged = previousDisabled != isInteractionDisabled

    if !hasAppliedInitialSnapshot || clipsChanged || errorChanged || warningChanged || auditChanged
      || headerChanged || disabledChanged
    {
      let shouldAnimate = hasAppliedInitialSnapshot
      applySnapshot(animatingDifferences: shouldAnimate)
    }
  }

  // MARK: - Layout and Swipe Actions

  private func makeLayout() -> UICollectionViewLayout {
    UICollectionViewCompositionalLayout { [weak self] sectionIndex, layoutEnvironment in
      let sectionID = self?.sectionID(at: sectionIndex)
      var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
      config.backgroundColor = .systemGroupedBackground

      if sectionID == .clips {
        config.headerMode = .supplementary
        config.footerMode = .supplementary
        config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
          return self?.makeTrailingSwipeActions(for: indexPath)
        }
      } else {
        config.headerMode = .none
        config.footerMode = .none
      }

      return NSCollectionLayoutSection.list(using: config, layoutEnvironment: layoutEnvironment)
    }
  }

  private func sectionID(at sectionIndex: Int) -> SectionID? {
    guard let dataSource else {
      return nil
    }

    let sections = dataSource.snapshot().sectionIdentifiers
    guard sectionIndex >= 0, sectionIndex < sections.count else {
      return nil
    }

    return sections[sectionIndex]
  }

  private func makeTrailingSwipeActions(for indexPath: IndexPath) -> UISwipeActionsConfiguration? {
    guard !isInteractionDisabled else {
      return nil
    }

    guard let row = dataSource.itemIdentifier(for: indexPath) else {
      return nil
    }

    guard case .clip(let clipID) = row else {
      return nil
    }

    let removeAction = UIContextualAction(style: .destructive, title: "Remove") {
      [weak self] _, _, completion in
      guard let self else {
        completion(false)
        return
      }

      self.performRemoval(of: clipID, completion: completion)
    }
    removeAction.image = UIImage(systemName: "trash")

    let configuration = UISwipeActionsConfiguration(actions: [removeAction])
    configuration.performsFirstActionWithFullSwipe = true
    return configuration
  }

  private func performRemoval(of clipID: UUID, completion: ((Bool) -> Void)?) {
    guard !isInteractionDisabled else {
      completion?(false)
      return
    }

    guard let index = clips.firstIndex(where: { $0.id == clipID }) else {
      completion?(false)
      return
    }

    clips.remove(at: index)
    let state = ShareClipListState(clips: clips)
    orientationAudit = state.orientationAudit
    warningBanner = state.warningBanner(for: configuration)
    errorMessage = state.noticeMessage(for: configuration)
    sectionHeaderTitle = state.sectionHeaderTitle

    applySnapshot(animatingDifferences: true)
    completion?(true)
    onRemove?(clipID)
  }

  // MARK: - Data Source

  private func configureDataSource() {
    let errorRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, Void> {
      [weak self] cell, _, _ in
      guard let self, let message = self.errorMessage else {
        return
      }

      cell.contentConfiguration = ErrorBannerContentConfiguration(message: message)
      cell.backgroundConfiguration = ListCellBackgroundCompatibility.shared.groupedCellBackground(
        for: cell
      )
      cell.accessories = []
      cell.contentView.accessibilityCustomActions = nil
    }

    let warningRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, Void> {
      [weak self] cell, _, _ in
      guard let self, let warning = self.warningBanner else {
        return
      }

      cell.contentConfiguration = WarningBannerContentConfiguration(
        title: warning.title,
        message: warning.message
      )
      var background = ListCellBackgroundCompatibility.shared.groupedCellBackground(for: cell)
      background.backgroundColor = UIColor.systemOrange.withAlphaComponent(0.10)
      cell.backgroundConfiguration = background
      cell.accessories = []
      cell.contentView.accessibilityCustomActions = nil
    }

    let clipRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, UUID> {
      [weak self] cell, _, clipID in
      guard let self else {
        return
      }

      guard let index = self.clips.firstIndex(where: { $0.id == clipID }) else {
        return
      }

      let clip = self.clips[index]
      let isMismatched = self.isClipOrientationMismatched(clip)
      let hasMismatches = self.orientationAudit?.hasMismatches ?? false
      let showsReferenceOrientation = index == 0 && hasMismatches

      cell.contentConfiguration = ClipRowContentConfiguration(
        orderIndex: index + 1,
        clip: clip,
        isOrientationMismatched: isMismatched,
        showsReferenceOrientation: showsReferenceOrientation
      )

      var background = ListCellBackgroundCompatibility.shared.groupedCellBackground(for: cell)
      if isMismatched {
        background.backgroundColor = UIColor.systemOrange.withAlphaComponent(0.10)
      }

      cell.backgroundConfiguration = background

      if self.isInteractionDisabled {
        cell.accessories = []
        cell.contentView.accessibilityCustomActions = nil
      } else {
        if self.clips.count >= 2 {
          cell.accessories = [
            .reorder(
              displayed: .always,
              options: UICellAccessory.ReorderOptions(showsVerticalSeparator: false)
            ),
          ]
        } else {
          cell.accessories = []
        }

        cell.contentView.accessibilityCustomActions = [
          UIAccessibilityCustomAction(name: "Remove") { [weak self] _ in
            guard let self else {
              return false
            }

            self.performRemoval(of: clipID, completion: nil)
            return true
          },
        ]
      }
    }

    dataSource = UICollectionViewDiffableDataSource<SectionID, RowID>(
      collectionView: collectionView
    ) { collectionView, indexPath, row in
      switch row {
      case .error:
        return collectionView.dequeueConfiguredReusableCell(
          using: errorRegistration,
          for: indexPath,
          item: ()
        )
      case .warning:
        return collectionView.dequeueConfiguredReusableCell(
          using: warningRegistration,
          for: indexPath,
          item: ()
        )
      case .clip(let clipID):
        return collectionView.dequeueConfiguredReusableCell(
          using: clipRegistration,
          for: indexPath,
          item: clipID
        )
      }
    }

    let headerRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
      elementKind: UICollectionView.elementKindSectionHeader
    ) { [weak self] supplementaryView, _, _ in
      var content = UIListContentConfiguration.groupedHeader()
      content.text = self?.sectionHeaderTitle ?? "Drag to Reorder"
      supplementaryView.contentConfiguration = content
    }

    let footerRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
      elementKind: UICollectionView.elementKindSectionFooter
    ) { supplementaryView, _, _ in
      var content = UIListContentConfiguration.groupedFooter()
      content.text = "Swipe left on a clip to remove it."
      supplementaryView.contentConfiguration = content
    }

    dataSource.supplementaryViewProvider = { collectionView, elementKind, indexPath in
      if elementKind == UICollectionView.elementKindSectionHeader {
        return collectionView.dequeueConfiguredReusableSupplementary(
          using: headerRegistration,
          for: indexPath
        )
      } else {
        return collectionView.dequeueConfiguredReusableSupplementary(
          using: footerRegistration,
          for: indexPath
        )
      }
    }

    dataSource.reorderingHandlers.canReorderItem = { [weak self] row in
      guard let self, !self.isInteractionDisabled, self.clips.count >= 2 else {
        return false
      }

      if case .clip = row {
        return true
      } else {
        return false
      }
    }

    dataSource.reorderingHandlers.didReorder = { [weak self] transaction in
      guard let self else {
        return
      }

      let orderedIDs: [UUID] = transaction.finalSnapshot
        .itemIdentifiers(inSection: .clips)
        .compactMap { row in
          if case .clip(let id) = row {
            return id
          } else {
            return nil
          }
        }

      var state = ShareClipListState(clips: self.clips)
      state.reorder(to: orderedIDs)
      self.clips = state.clips
      self.orientationAudit = state.orientationAudit
      self.warningBanner = state.warningBanner(for: self.configuration)

      // UIKit invokes `didReorder` while still inside its diffable data source apply queue.
      // Deferring the post-reorder refresh and SwiftUI callback to the next main run-loop turn
      // avoids re-entrant `apply(_:)` calls while still updating orientation warnings and labels.
      DispatchQueue.main.async { [weak self] in
        guard let self else {
          return
        }

        self.applySnapshot(animatingDifferences: true)
        self.onReorder?(orderedIDs)
      }
    }
  }

  private func applySnapshot(animatingDifferences: Bool) {
    guard let dataSource else {
      return
    }

    let previousItemIDs = Set(dataSource.snapshot().itemIdentifiers)

    var snapshot = NSDiffableDataSourceSnapshot<SectionID, RowID>()

    if errorMessage != nil {
      snapshot.appendSections([.error])
      snapshot.appendItems([.error], toSection: .error)
    }

    if warningBanner != nil {
      snapshot.appendSections([.warning])
      snapshot.appendItems([.warning], toSection: .warning)
    }

    if !clips.isEmpty {
      snapshot.appendSections([.clips])
      snapshot.appendItems(clips.map { RowID.clip($0.id) }, toSection: .clips)
    }

    let survivingItems = snapshot.itemIdentifiers.filter { previousItemIDs.contains($0) }
    if !survivingItems.isEmpty {
      snapshot.reconfigureItems(survivingItems)
    }

    hasAppliedInitialSnapshot = true
    dataSource.apply(snapshot, animatingDifferences: animatingDifferences)
    updateClipsSectionHeader()
  }

  private func updateClipsSectionHeader() {
    guard let dataSource else {
      return
    }

    guard let clipsSectionIndex = dataSource.snapshot().sectionIdentifiers.firstIndex(of: .clips)
    else {
      return
    }

    let headerIndexPath = IndexPath(item: 0, section: clipsSectionIndex)
    guard
      let headerView = collectionView.supplementaryView(
        forElementKind: UICollectionView.elementKindSectionHeader,
        at: headerIndexPath
      ) as? UICollectionViewListCell
    else {
      return
    }

    var content = UIListContentConfiguration.groupedHeader()
    content.text = sectionHeaderTitle
    headerView.contentConfiguration = content
  }

  private func isClipOrientationMismatched(_ clip: ClipItem) -> Bool {
    guard let orientationAudit else {
      return false
    }

    return orientationAudit.isMismatched(clip)
  }

  // MARK: - UICollectionViewDelegate

  func collectionView(
    _ collectionView: UICollectionView,
    shouldHighlightItemAt indexPath: IndexPath
  ) -> Bool {
    return false
  }

  func collectionView(
    _ collectionView: UICollectionView,
    shouldSelectItemAt indexPath: IndexPath
  ) -> Bool {
    return false
  }

  func collectionView(
    _ collectionView: UICollectionView,
    targetIndexPathForMoveOfItemFromOriginalIndexPath originalIndexPath: IndexPath,
    toProposedIndexPath proposedIndexPath: IndexPath
  ) -> IndexPath {
    if proposedIndexPath.section == originalIndexPath.section {
      return proposedIndexPath
    }

    if proposedIndexPath.section < originalIndexPath.section {
      return IndexPath(item: 0, section: originalIndexPath.section)
    } else {
      let itemCount = collectionView.numberOfItems(inSection: originalIndexPath.section)
      let lastItem = max(0, itemCount - 1)
      return IndexPath(item: lastItem, section: originalIndexPath.section)
    }
  }
}

// MARK: - Clip Row Content Configuration

private struct ClipRowContentConfiguration: UIContentConfiguration, Equatable {
  let orderIndex: Int
  let clip: ClipItem
  let isOrientationMismatched: Bool
  let showsReferenceOrientation: Bool

  static func == (lhs: ClipRowContentConfiguration, rhs: ClipRowContentConfiguration) -> Bool {
    return lhs.orderIndex == rhs.orderIndex
      && lhs.clip == rhs.clip
      && lhs.isOrientationMismatched == rhs.isOrientationMismatched
      && lhs.showsReferenceOrientation == rhs.showsReferenceOrientation
  }

  func makeContentView() -> UIView & UIContentView {
    ClipRowContentView(configuration: self)
  }

  func updated(for state: UIConfigurationState) -> ClipRowContentConfiguration {
    self
  }
}

private final class ClipRowContentView: UIView, UIContentView {
  var configuration: UIContentConfiguration {
    didSet {
      if let config = configuration as? ClipRowContentConfiguration {
        apply(config)
      }
    }
  }

  private var currentConfig: ClipRowContentConfiguration

  private let thumbnailContainer = UIView()
  private let thumbnailImageView = UIImageView()
  private let placeholderIconView = UIImageView()
  private let durationLabel = UILabel()
  private let captureTimeLabel = UILabel()
  private let orientationStack = UIStackView()
  private let orientationIconView = UIImageView()
  private let orientationLabel = UILabel()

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

    durationLabel.font = Self.monospacedHeadlineFont()
    durationLabel.adjustsFontForContentSizeCategory = true
    durationLabel.textColor = .label

    captureTimeLabel.font = .preferredFont(forTextStyle: .footnote)
    captureTimeLabel.adjustsFontForContentSizeCategory = true
    captureTimeLabel.textColor = .secondaryLabel

    orientationIconView.contentMode = .scaleAspectFit
    orientationIconView.setContentHuggingPriority(.required, for: .horizontal)

    orientationLabel.adjustsFontForContentSizeCategory = true

    orientationStack.axis = .horizontal
    orientationStack.alignment = .center
    orientationStack.spacing = 4
    orientationStack.addArrangedSubview(orientationIconView)
    orientationStack.addArrangedSubview(orientationLabel)

    let textStack = UIStackView(arrangedSubviews: [
      durationLabel,
      captureTimeLabel,
      orientationStack,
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
      thumbnailImageView.isHidden = false
      placeholderIconView.isHidden = true
    } else {
      thumbnailImageView.image = nil
      thumbnailImageView.isHidden = true
      placeholderIconView.isHidden = false
    }

    if config.isOrientationMismatched {
      thumbnailContainer.layer.borderWidth = 1.5
    } else {
      thumbnailContainer.layer.borderWidth = 0.5
    }

    updateThumbnailBorderColor()

    durationLabel.text = config.clip.formattedDuration

    if let captureTime = config.clip.formattedCaptureTime {
      captureTimeLabel.text = captureTime
      captureTimeLabel.isHidden = false
    } else {
      captureTimeLabel.text = nil
      captureTimeLabel.isHidden = true
    }

    if config.isOrientationMismatched, let orientation = config.clip.orientation {
      orientationIconView.image = UIImage(
        systemName: "exclamationmark.triangle.fill",
        withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption2)
      )
      orientationIconView.tintColor = .systemOrange
      orientationLabel.text = orientation.displayName
      orientationLabel.font = Self.preferredFont(forTextStyle: .caption1, weight: .semibold)
      orientationLabel.textColor = .systemOrange
      orientationStack.isHidden = false
    } else if config.showsReferenceOrientation, let orientation = config.clip.orientation {
      orientationIconView.image = UIImage(
        systemName: orientation.symbolName,
        withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption2)
      )
      orientationIconView.tintColor = .secondaryLabel
      orientationLabel.text = orientation.displayName
      orientationLabel.font = .preferredFont(forTextStyle: .caption1)
      orientationLabel.textColor = .secondaryLabel
      orientationStack.isHidden = false
    } else {
      orientationStack.isHidden = true
    }

    accessibilityLabel = Self.makeAccessibilityLabel(for: config)
  }

  private func updateThumbnailBorderColor() {
    let resolvedColor: UIColor
    if currentConfig.isOrientationMismatched {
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

    if let captureTime = config.clip.formattedCaptureTime {
      parts.append("recorded at \(captureTime)")
    }

    if config.isOrientationMismatched, let orientation = config.clip.orientation {
      parts.append("\(orientation.displayName), different orientation from first clip")
    } else if config.showsReferenceOrientation, let orientation = config.clip.orientation {
      parts.append("\(orientation.displayName), sets output orientation")
    }

    return parts.joined(separator: ", ")
  }

  private static func monospacedHeadlineFont() -> UIFont {
    let baseFont = UIFont.preferredFont(forTextStyle: .headline)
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

  fileprivate static func preferredFont(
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

// MARK: - Error Banner Content Configuration

private struct ErrorBannerContentConfiguration: UIContentConfiguration, Equatable {
  let message: String

  func makeContentView() -> UIView & UIContentView {
    ErrorBannerContentView(configuration: self)
  }

  func updated(for state: UIConfigurationState) -> ErrorBannerContentConfiguration {
    self
  }
}

private final class ErrorBannerContentView: UIView, UIContentView {
  var configuration: UIContentConfiguration {
    didSet {
      if let config = configuration as? ErrorBannerContentConfiguration {
        messageLabel.text = config.message
        accessibilityLabel = config.message
      }
    }
  }

  private let iconView = UIImageView()
  private let messageLabel = UILabel()

  init(configuration: ErrorBannerContentConfiguration) {
    self.configuration = configuration
    super.init(frame: .zero)
    setupViews()
    messageLabel.text = configuration.message
    accessibilityLabel = configuration.message
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private func setupViews() {
    directionalLayoutMargins = NSDirectionalEdgeInsets(
      top: 12,
      leading: 16,
      bottom: 12,
      trailing: 16
    )

    iconView.image = UIImage(
      systemName: "exclamationmark.triangle.fill",
      withConfiguration: UIImage.SymbolConfiguration(textStyle: .body)
    )
    iconView.tintColor = .systemOrange
    iconView.contentMode = .scaleAspectFit
    iconView.setContentHuggingPriority(.required, for: .horizontal)
    iconView.setContentCompressionResistancePriority(.required, for: .horizontal)

    messageLabel.font = .preferredFont(forTextStyle: .footnote)
    messageLabel.adjustsFontForContentSizeCategory = true
    messageLabel.textColor = .label
    messageLabel.numberOfLines = 0

    let stack = UIStackView(arrangedSubviews: [iconView, messageLabel])
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.axis = .horizontal
    stack.alignment = .center
    stack.spacing = 10
    addSubview(stack)

    let bottomConstraint = stack.bottomAnchor.constraint(equalTo: layoutMarginsGuide.bottomAnchor)
    bottomConstraint.priority = UILayoutPriority(999)

    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: layoutMarginsGuide.topAnchor),
      bottomConstraint,
      stack.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
    ])

    isAccessibilityElement = true
  }
}

// MARK: - Warning Banner Content Configuration

private struct WarningBannerContentConfiguration: UIContentConfiguration, Equatable {
  let title: String
  let message: String

  func makeContentView() -> UIView & UIContentView {
    WarningBannerContentView(configuration: self)
  }

  func updated(for state: UIConfigurationState) -> WarningBannerContentConfiguration {
    self
  }
}

private final class WarningBannerContentView: UIView, UIContentView {
  var configuration: UIContentConfiguration {
    didSet {
      if let config = configuration as? WarningBannerContentConfiguration {
        apply(config)
      }
    }
  }

  private let iconView = UIImageView()
  private let titleLabel = UILabel()
  private let messageLabel = UILabel()

  init(configuration: WarningBannerContentConfiguration) {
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
      top: 12,
      leading: 16,
      bottom: 12,
      trailing: 16
    )

    iconView.image = UIImage(
      systemName: "exclamationmark.triangle.fill",
      withConfiguration: UIImage.SymbolConfiguration(textStyle: .callout)
    )
    iconView.tintColor = .systemOrange
    iconView.contentMode = .scaleAspectFit
    iconView.setContentHuggingPriority(.required, for: .horizontal)
    iconView.setContentCompressionResistancePriority(.required, for: .horizontal)
    iconView.isAccessibilityElement = false

    titleLabel.font = ClipRowContentView.preferredFont(
      forTextStyle: .subheadline,
      weight: .semibold
    )
    titleLabel.adjustsFontForContentSizeCategory = true
    titleLabel.textColor = .label

    messageLabel.font = .preferredFont(forTextStyle: .footnote)
    messageLabel.adjustsFontForContentSizeCategory = true
    messageLabel.textColor = .secondaryLabel
    messageLabel.numberOfLines = 0

    let textStack = UIStackView(arrangedSubviews: [titleLabel, messageLabel])
    textStack.axis = .vertical
    textStack.alignment = .leading
    textStack.spacing = 3

    let mainStack = UIStackView(arrangedSubviews: [iconView, textStack])
    mainStack.translatesAutoresizingMaskIntoConstraints = false
    mainStack.axis = .horizontal
    mainStack.alignment = .top
    mainStack.spacing = 10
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

    isAccessibilityElement = true
  }

  private func apply(_ config: WarningBannerContentConfiguration) {
    titleLabel.text = config.title
    messageLabel.text = config.message
    accessibilityLabel = "\(config.title). \(config.message)"
  }
}
