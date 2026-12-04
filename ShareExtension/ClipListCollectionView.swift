import SwiftUI
import UICompatibility
import UIKit

/// Native `UICollectionView` list for the Montage Share Sheet that provides both
/// always-visible trailing drag handles (`UICellAccessory.reorder(displayed: .always)`)
/// and standard iOS trailing swipe-left-to-remove actions without entering edit mode.
struct ClipListCollectionView: UIViewControllerRepresentable {
  let clipState: ShareClipListState
  let configuration: MergeConfiguration
  let autoTrimOverrideInterval: TrimInterval?
  let errorMessage: String?
  let isInteractionDisabled: Bool
  let isAddingClips: Bool
  let isScrollDisabled: Bool
  let canAddMoreClips: Bool
  let onReorder: ([UUID]) -> Void
  let onRemove: (UUID) -> Void
  let onAddClips: () -> Void
  let onToggleAutoTrimForMerge: () -> Void

  func makeUIViewController(context: Context) -> ClipListCollectionViewController {
    let controller = ClipListCollectionViewController()
    controller.applyState(
      clipState: clipState,
      configuration: configuration,
      autoTrimOverrideInterval: autoTrimOverrideInterval,
      errorMessage: errorMessage,
      isInteractionDisabled: isInteractionDisabled,
      isAddingClips: isAddingClips,
      isScrollDisabled: isScrollDisabled,
      canAddMoreClips: canAddMoreClips,
      onReorder: onReorder,
      onRemove: onRemove,
      onAddClips: onAddClips,
      onToggleAutoTrimForMerge: onToggleAutoTrimForMerge
    )
    return controller
  }

  func updateUIViewController(
    _ uiViewController: ClipListCollectionViewController,
    context: Context
  ) {
    uiViewController.applyState(
      clipState: clipState,
      configuration: configuration,
      autoTrimOverrideInterval: autoTrimOverrideInterval,
      errorMessage: errorMessage,
      isInteractionDisabled: isInteractionDisabled,
      isAddingClips: isAddingClips,
      isScrollDisabled: isScrollDisabled,
      canAddMoreClips: canAddMoreClips,
      onReorder: onReorder,
      onRemove: onRemove,
      onAddClips: onAddClips,
      onToggleAutoTrimForMerge: onToggleAutoTrimForMerge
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
    case warning(ShareSheetWarningBanner.Kind)
    case autoTrimOverride
    case clip(UUID)
  }

  private struct SnapshotState: Equatable {
    var clips: [ClipItem] = []
    var errorMessage: String?
    var warningBanners: [ShareSheetWarningBanner] = []
    var autoTrimOverrideInterval: TrimInterval?
    var orientationAudit: ClipOrientationAudit?
    var trimAudit: ClipTrimAudit?
    var sectionHeaderTitle = "Drag to Reorder"
    var isInteractionDisabled = false
    var isAddingClips = false
    var canAddMoreClips = true
  }

  private var collectionView: UICollectionView!
  private var dataSource: UICollectionViewDiffableDataSource<SectionID, RowID>!

  private var clipState = ShareClipListState()
  private var configuration = MergeConfiguration()
  private var snapshotState = SnapshotState()
  private var onReorder: (([UUID]) -> Void)?
  private var onRemove: ((UUID) -> Void)?
  private var onAddClips: (() -> Void)?
  private var onToggleAutoTrimForMerge: (() -> Void)?
  private var hasAppliedInitialSnapshot = false

  override func viewDidLoad() {
    super.viewDidLoad()

    view.backgroundColor = .systemGroupedBackground

    collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
    collectionView.translatesAutoresizingMaskIntoConstraints = false
    collectionView.backgroundColor = .systemGroupedBackground
    collectionView.alwaysBounceVertical = true
    collectionView.delegate = self
    ListCellBackgroundCompatibility.shared.enableSelfSizingInvalidation(on: collectionView)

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
    clipState: ShareClipListState,
    configuration: MergeConfiguration,
    autoTrimOverrideInterval: TrimInterval?,
    errorMessage: String?,
    isInteractionDisabled: Bool,
    isAddingClips: Bool,
    isScrollDisabled: Bool,
    canAddMoreClips: Bool,
    onReorder: @escaping ([UUID]) -> Void,
    onRemove: @escaping (UUID) -> Void,
    onAddClips: @escaping () -> Void,
    onToggleAutoTrimForMerge: @escaping () -> Void
  ) {
    let previousState = snapshotState
    self.clipState = clipState
    self.configuration = configuration
    self.snapshotState = makeSnapshotState(
      from: clipState,
      configuration: configuration,
      autoTrimOverrideInterval: autoTrimOverrideInterval,
      errorMessage: errorMessage,
      isInteractionDisabled: isInteractionDisabled,
      isAddingClips: isAddingClips,
      canAddMoreClips: canAddMoreClips
    )
    self.onReorder = onReorder
    self.onRemove = onRemove
    self.onAddClips = onAddClips
    self.onToggleAutoTrimForMerge = onToggleAutoTrimForMerge

    guard isViewLoaded else {
      return
    }

    collectionView.isScrollEnabled = !isScrollDisabled

    if !hasAppliedInitialSnapshot || previousState != snapshotState {
      let shouldAnimate = hasAppliedInitialSnapshot
      applySnapshot(animatingDifferences: shouldAnimate)
    }
  }

  private func makeSnapshotState(
    from clipState: ShareClipListState,
    configuration: MergeConfiguration,
    autoTrimOverrideInterval: TrimInterval?,
    errorMessage: String?,
    isInteractionDisabled: Bool,
    isAddingClips: Bool,
    canAddMoreClips: Bool
  ) -> SnapshotState {
    SnapshotState(
      clips: clipState.clips,
      errorMessage: errorMessage,
      warningBanners: clipState.warningBanners(for: configuration),
      autoTrimOverrideInterval: autoTrimOverrideInterval,
      orientationAudit: clipState.orientationAudit,
      trimAudit: clipState.trimAudit(for: configuration),
      sectionHeaderTitle: clipState.sectionHeaderTitle,
      isInteractionDisabled: isInteractionDisabled,
      isAddingClips: isAddingClips,
      canAddMoreClips: canAddMoreClips
    )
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
    guard !snapshotState.isInteractionDisabled else {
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
    guard !snapshotState.isInteractionDisabled else {
      completion?(false)
      return
    }

    guard clipState.removeClip(withID: clipID) != nil else {
      completion?(false)
      return
    }

    snapshotState = makeSnapshotState(
      from: clipState,
      configuration: configuration,
      autoTrimOverrideInterval: snapshotState.autoTrimOverrideInterval,
      errorMessage: clipState.noticeMessage(for: configuration),
      isInteractionDisabled: snapshotState.isInteractionDisabled,
      isAddingClips: snapshotState.isAddingClips,
      canAddMoreClips: clipState.clips.count < ShareExtensionLimits.maxClipCount
    )

    applySnapshot(animatingDifferences: true)
    completion?(true)
    onRemove?(clipID)
  }

  // MARK: - Data Source

  private func configureDataSource() {
    let errorRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, Void> {
      [weak self] cell, _, _ in
      guard let self, let message = self.snapshotState.errorMessage else {
        return
      }

      cell.contentConfiguration = BannerContentConfiguration(
        symbolName: "exclamationmark.triangle.fill",
        iconColor: .systemOrange,
        title: nil,
        message: message,
        actions: []
      )
      cell.backgroundConfiguration = ListCellBackgroundCompatibility.shared.groupedCellBackground(
        for: cell
      )
      cell.accessories = []
      cell.contentView.accessibilityCustomActions = nil
      cell.invalidateIntrinsicContentSize()
    }

    let warningRegistration = UICollectionView.CellRegistration<
      UICollectionViewListCell, ShareSheetWarningBanner.Kind
    > {
      [weak self] cell, _, kind in
      guard
        let self,
        let warning = self.snapshotState.warningBanners.first(where: { $0.kind == kind })
      else {
        return
      }

      let actions: [BannerAction]
      if warning.kind == .heavyTrim {
        let controlsEnabled = !self.snapshotState.isInteractionDisabled
          && !self.snapshotState.isAddingClips
        var heavyTrimActions: [BannerAction] = []
        if self.snapshotState.canAddMoreClips {
          heavyTrimActions.append(
            BannerAction(
              title: "Add Video",
              systemImage: "plus",
              isProminent: true,
              showsActivityIndicator: self.snapshotState.isAddingClips,
              isEnabled: controlsEnabled
            ) { [weak self] in
              self?.onAddClips?()
            }
          )
        }

        heavyTrimActions.append(
          BannerAction(
            title: "Skip Auto-Trim",
            systemImage: "scissors",
            isProminent: false,
            showsActivityIndicator: false,
            isEnabled: controlsEnabled
          ) { [weak self] in
            self?.onToggleAutoTrimForMerge?()
          }
        )
        actions = heavyTrimActions
      } else {
        actions = []
      }

      cell.contentConfiguration = BannerContentConfiguration(
        symbolName: "exclamationmark.triangle.fill",
        iconColor: .systemOrange,
        title: warning.title,
        message: warning.message,
        actions: actions
      )
      var background = ListCellBackgroundCompatibility.shared.groupedCellBackground(for: cell)
      background.backgroundColor = ClipListStyle.warningTintColor
      cell.backgroundConfiguration = background
      cell.accessories = []
      cell.contentView.accessibilityCustomActions = nil
      cell.invalidateIntrinsicContentSize()
    }

    let autoTrimOverrideRegistration = UICollectionView.CellRegistration<
      UICollectionViewListCell, Void
    > {
      [weak self] cell, _, _ in
      guard let self, let interval = self.snapshotState.autoTrimOverrideInterval else {
        return
      }

      let controlsEnabled = !self.snapshotState.isInteractionDisabled
        && !self.snapshotState.isAddingClips
      let actions = [
        BannerAction(
          title: "Enable Auto-Trim",
          systemImage: "scissors",
          isProminent: true,
          showsActivityIndicator: false,
          isEnabled: controlsEnabled
        ) { [weak self] in
          self?.onToggleAutoTrimForMerge?()
        },
      ]

      cell.contentConfiguration = BannerContentConfiguration(
        symbolName: "scissors",
        iconColor: .secondaryLabel,
        title: "Auto-Trim Off for This Merge",
        message:
          "Your \(interval.displayName) Auto-Trim setting is still enabled in the Montage app.",
        actions: actions
      )
      cell.backgroundConfiguration = ListCellBackgroundCompatibility.shared.groupedCellBackground(
        for: cell
      )
      cell.accessories = []
      cell.contentView.accessibilityCustomActions = nil
      cell.invalidateIntrinsicContentSize()
    }

    let clipRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, UUID> {
      [weak self] cell, _, clipID in
      guard let self else {
        return
      }

      guard let index = self.snapshotState.clips.firstIndex(where: { $0.id == clipID }) else {
        return
      }

      let clip = self.snapshotState.clips[index]
      let isMismatched = self.isClipOrientationMismatched(clip)
      let hasMismatches = self.snapshotState.orientationAudit?.hasMismatches ?? false
      let showsReferenceOrientation = index == 0 && hasMismatches
      let trimImpact = self.snapshotState.trimAudit?.impact(for: clip)

      cell.contentConfiguration = ClipRowContentConfiguration(
        orderIndex: index + 1,
        clip: clip,
        isOrientationMismatched: isMismatched,
        showsReferenceOrientation: showsReferenceOrientation,
        trimImpact: trimImpact
      )

      var background = ListCellBackgroundCompatibility.shared.groupedCellBackground(for: cell)
      if isMismatched || trimImpact != nil {
        background.backgroundColor = ClipListStyle.warningTintColor
      }

      cell.backgroundConfiguration = background

      if self.snapshotState.isInteractionDisabled {
        cell.accessories = []
        cell.contentView.accessibilityCustomActions = nil
      } else {
        if self.snapshotState.clips.count >= 2 {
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

      cell.invalidateIntrinsicContentSize()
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
      case .warning(let kind):
        return collectionView.dequeueConfiguredReusableCell(
          using: warningRegistration,
          for: indexPath,
          item: kind
        )
      case .autoTrimOverride:
        return collectionView.dequeueConfiguredReusableCell(
          using: autoTrimOverrideRegistration,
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
      content.text = self?.snapshotState.sectionHeaderTitle ?? "Drag to Reorder"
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
      guard
        let self,
        !self.snapshotState.isInteractionDisabled,
        self.snapshotState.clips.count >= 2
      else {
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

      self.clipState.reorder(to: orderedIDs)
      self.snapshotState = self.makeSnapshotState(
        from: self.clipState,
        configuration: self.configuration,
        autoTrimOverrideInterval: self.snapshotState.autoTrimOverrideInterval,
        errorMessage: self.clipState.noticeMessage(for: self.configuration),
        isInteractionDisabled: self.snapshotState.isInteractionDisabled,
        isAddingClips: self.snapshotState.isAddingClips,
        canAddMoreClips: self.clipState.clips.count < ShareExtensionLimits.maxClipCount
      )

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

    if snapshotState.errorMessage != nil {
      snapshot.appendSections([.error])
      snapshot.appendItems([.error], toSection: .error)
    }

    var warningRows: [RowID] = snapshotState.warningBanners.map { RowID.warning($0.kind) }
    if snapshotState.autoTrimOverrideInterval != nil {
      warningRows.append(.autoTrimOverride)
    }

    if !warningRows.isEmpty {
      snapshot.appendSections([.warning])
      snapshot.appendItems(warningRows, toSection: .warning)
    }

    if !snapshotState.clips.isEmpty {
      snapshot.appendSections([.clips])
      snapshot.appendItems(snapshotState.clips.map { RowID.clip($0.id) }, toSection: .clips)
    }

    let survivingItems = snapshot.itemIdentifiers.filter { previousItemIDs.contains($0) }
    if !survivingItems.isEmpty {
      snapshot.reconfigureItems(survivingItems)
    }

    hasAppliedInitialSnapshot = true
    dataSource.apply(snapshot, animatingDifferences: animatingDifferences) { [weak self] in
      guard let self, !survivingItems.isEmpty else {
        return
      }

      ListCellBackgroundCompatibility.shared.invalidateLayoutIfNeededAfterReconfigure(
        on: self.collectionView
      )
    }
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
    content.text = snapshotState.sectionHeaderTitle
    headerView.contentConfiguration = content
  }

  private func isClipOrientationMismatched(_ clip: ClipItem) -> Bool {
    guard let orientationAudit = snapshotState.orientationAudit else {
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

// MARK: - Shared Constants and Styling Helpers

enum ShareExtensionLimits {
  static let maxClipCount = 30
}

private enum ClipListStyle {
  static let warningTintColor = UIColor.systemOrange.withAlphaComponent(0.10)
}

extension UIFont {
  fileprivate static func monospacedHeadlineFont() -> UIFont {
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

// MARK: - Clip Row Content Configuration

private struct ClipRowContentConfiguration: UIContentConfiguration, Equatable {
  let orderIndex: Int
  let clip: ClipItem
  let isOrientationMismatched: Bool
  let showsReferenceOrientation: Bool
  let trimImpact: ClipTrimImpact?

  var hasWarningHighlight: Bool {
    if isOrientationMismatched || trimImpact != nil {
      return true
    } else {
      return false
    }
  }

  static func == (lhs: ClipRowContentConfiguration, rhs: ClipRowContentConfiguration) -> Bool {
    return lhs.orderIndex == rhs.orderIndex
      && lhs.clip == rhs.clip
      && lhs.isOrientationMismatched == rhs.isOrientationMismatched
      && lhs.showsReferenceOrientation == rhs.showsReferenceOrientation
      && lhs.trimImpact == rhs.trimImpact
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
  private let trimStack = UIStackView()
  private let trimIconView = UIImageView()
  private let trimLabel = UILabel()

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
    durationLabel.setContentCompressionResistancePriority(.required, for: .vertical)
    durationLabel.setContentHuggingPriority(.required, for: .vertical)

    captureTimeLabel.font = .preferredFont(forTextStyle: .footnote)
    captureTimeLabel.adjustsFontForContentSizeCategory = true
    captureTimeLabel.textColor = .secondaryLabel
    captureTimeLabel.setContentCompressionResistancePriority(.required, for: .vertical)
    captureTimeLabel.setContentHuggingPriority(.required, for: .vertical)

    orientationIconView.contentMode = .scaleAspectFit
    orientationIconView.setContentHuggingPriority(.required, for: .horizontal)
    orientationIconView.setContentCompressionResistancePriority(.required, for: .vertical)
    orientationIconView.setContentHuggingPriority(.required, for: .vertical)

    orientationLabel.font = .preferredFont(forTextStyle: .caption1)
    orientationLabel.adjustsFontForContentSizeCategory = true
    orientationLabel.setContentCompressionResistancePriority(.required, for: .vertical)
    orientationLabel.setContentHuggingPriority(.required, for: .vertical)

    orientationStack.axis = .horizontal
    orientationStack.alignment = .center
    orientationStack.spacing = 4
    orientationStack.addArrangedSubview(orientationIconView)
    orientationStack.addArrangedSubview(orientationLabel)

    trimIconView.contentMode = .scaleAspectFit
    trimIconView.setContentHuggingPriority(.required, for: .horizontal)
    trimIconView.setContentCompressionResistancePriority(.required, for: .vertical)
    trimIconView.setContentHuggingPriority(.required, for: .vertical)

    trimLabel.font = .preferredFont(forTextStyle: .caption1)
    trimLabel.adjustsFontForContentSizeCategory = true
    trimLabel.setContentCompressionResistancePriority(.required, for: .vertical)
    trimLabel.setContentHuggingPriority(.required, for: .vertical)

    trimStack.axis = .horizontal
    trimStack.alignment = .center
    trimStack.spacing = 4
    trimStack.addArrangedSubview(trimIconView)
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

    if let trimImpact = config.trimImpact {
      trimIconView.image = UIImage(
        systemName: "scissors",
        withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption2)
      )
      trimIconView.tintColor = .systemOrange
      trimLabel.text = trimImpact.rowBadgeText
      trimLabel.font = .preferredFont(forTextStyle: .caption1, weight: .semibold)
      trimLabel.textColor = .systemOrange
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

    if let captureTime = config.clip.formattedCaptureTime {
      parts.append("recorded at \(captureTime)")
    }

    if config.isOrientationMismatched, let orientation = config.clip.orientation {
      parts.append("\(orientation.displayName), different orientation from first clip")
    } else if config.showsReferenceOrientation, let orientation = config.clip.orientation {
      parts.append("\(orientation.displayName), sets output orientation")
    }

    if let trimImpact = config.trimImpact {
      parts.append(trimImpact.rowBadgeText)
    }

    return parts.joined(separator: ", ")
  }
}

// MARK: - Banner Content Configuration

private struct BannerAction {
  let title: String
  let systemImage: String
  let isProminent: Bool
  let showsActivityIndicator: Bool
  let isEnabled: Bool
  let handler: () -> Void
}

private struct BannerContentConfiguration: UIContentConfiguration {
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

private final class BannerContentView: UIView, UIContentView {
  var configuration: UIContentConfiguration {
    didSet {
      if let config = configuration as? BannerContentConfiguration {
        apply(config)
      }
    }
  }

  private let iconView = UIImageView()
  private let titleLabel = UILabel()
  private let messageLabel = UILabel()
  private let actionsStack = UIStackView()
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
    titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
    titleLabel.setContentHuggingPriority(.required, for: .vertical)

    messageLabel.font = .preferredFont(forTextStyle: .footnote)
    messageLabel.adjustsFontForContentSizeCategory = true
    messageLabel.numberOfLines = 0
    messageLabel.setContentCompressionResistancePriority(.required, for: .vertical)
    messageLabel.setContentHuggingPriority(.required, for: .vertical)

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

    let button = UIButton(
      configuration: buttonConfig,
      primaryAction: UIAction { _ in
        action.handler()
      }
    )
    button.isEnabled = action.isEnabled
    return button
  }
}

extension UIView {
  /// Updates `isHidden` only when the value changes, avoiding `UIStackView` visibility-state
  /// glitches when reconfiguring cells inside animated diffable snapshot updates.
  fileprivate func setHiddenIfNeeded(_ hidden: Bool) {
    if isHidden != hidden {
      isHidden = hidden
    }
  }
}
