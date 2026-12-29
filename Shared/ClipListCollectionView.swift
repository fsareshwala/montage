import SwiftUI
import UICompatibility
import UIKit

/// Native `UICollectionView` list for the Montage Share Sheet that provides both
/// always-visible trailing drag handles (`UICellAccessory.reorder(displayed: .always)`)
/// and standard iOS trailing swipe-left-to-remove actions without entering edit mode.
struct ClipListCollectionView: UIViewControllerRepresentable {
  let clipState: ShareClipListState
  let configuration: MergeConfiguration
  var analyzingHighlightClipIDs: Set<UUID> = []
  let errorMessage: String?
  let isInteractionDisabled: Bool
  let isAddingClips: Bool
  let isScrollDisabled: Bool
  let canAddMoreClips: Bool
  let onReorder: ([UUID]) -> Void
  let onRemove: (UUID) -> Void
  let onToggleMute: (UUID) -> Void
  let onAddClips: () -> Void
  var onTrimClip: (UUID) -> Void = { _ in }
  var onResetTrimClip: (UUID) -> Void = { _ in }
  var onSetPlaybackSpeed: (UUID, ClipSpeed) -> Void = { _, _ in }

  func makeUIViewController(context: Context) -> ClipListCollectionViewController {
    let controller = ClipListCollectionViewController()
    controller.apply(self)
    return controller
  }

  func updateUIViewController(
    _ uiViewController: ClipListCollectionViewController,
    context: Context
  ) {
    uiViewController.apply(self)
  }
}

// MARK: - Collection View Controller

final class ClipListCollectionViewController: UIViewController, UICollectionViewDelegate {
  private var collectionView: UICollectionView!
  private var dataSource: UICollectionViewDiffableDataSource<ClipListSectionID, ClipListRowID>!

  private var clipState = ShareClipListState()
  private var configuration = MergeConfiguration()
  private var analyzingHighlightClipIDs: Set<UUID> = []
  private var snapshotState = ClipListSnapshotState()
  private var lastAppliedSnapshotState: ClipListSnapshotState?
  private var onReorder: (([UUID]) -> Void)?
  private var onRemove: ((UUID) -> Void)?
  private var onToggleMute: ((UUID) -> Void)?
  private var onAddClips: (() -> Void)?
  private var onTrimClip: ((UUID) -> Void)?
  private var onResetTrimClip: ((UUID) -> Void)?
  private var onSetPlaybackSpeed: ((UUID, ClipSpeed) -> Void)?
  private weak var activePreviewController: ClipPreviewViewController?
  private let previewControllersByConfiguration =
    NSMapTable<UIContextMenuConfiguration, ClipPreviewViewController>.weakToWeakObjects()

  var currentPreviewController: ClipPreviewViewController? {
    activePreviewController
  }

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

    configureDataSource()
    applySnapshot(animatingDifferences: false)
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    activePreviewController?.stopAndReleasePlayer()
  }

  func apply(_ props: ClipListCollectionView) {
    self.clipState = props.clipState
    self.configuration = props.configuration
    self.analyzingHighlightClipIDs = props.analyzingHighlightClipIDs
    self.snapshotState = ClipListSnapshotState(
      clipState: props.clipState,
      configuration: props.configuration,
      analyzingHighlightClipIDs: props.analyzingHighlightClipIDs,
      errorMessage: props.errorMessage,
      isInteractionDisabled: props.isInteractionDisabled,
      isAddingClips: props.isAddingClips,
      canAddMoreClips: props.canAddMoreClips
    )
    self.onReorder = props.onReorder
    self.onRemove = props.onRemove
    self.onToggleMute = props.onToggleMute
    self.onAddClips = props.onAddClips
    self.onTrimClip = props.onTrimClip
    self.onResetTrimClip = props.onResetTrimClip
    self.onSetPlaybackSpeed = props.onSetPlaybackSpeed

    guard isViewLoaded else {
      return
    }

    collectionView.isScrollEnabled = !props.isScrollDisabled
    if props.isInteractionDisabled {
      activePreviewController?.stopAndReleasePlayer()
    }

    if lastAppliedSnapshotState != snapshotState {
      let shouldAnimate = lastAppliedSnapshotState != nil
      applySnapshot(animatingDifferences: shouldAnimate)
    }
  }

  // MARK: - Layout and Swipe Actions

  private func makeLayout() -> UICollectionViewLayout {
    UICollectionViewCompositionalLayout { [weak self] sectionIndex, layoutEnvironment in
      let sectionID = self?.sectionID(at: sectionIndex)
      var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
      config.backgroundColor = .systemGroupedBackground

      config.footerMode = .none
      if sectionID == .clips {
        config.headerMode = .supplementary
        config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
          return self?.makeTrailingSwipeActions(for: indexPath)
        }
      } else {
        config.headerMode = .none
      }

      return NSCollectionLayoutSection.list(using: config, layoutEnvironment: layoutEnvironment)
    }
  }

  private func sectionID(at sectionIndex: Int) -> ClipListSectionID? {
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

    analyzingHighlightClipIDs.remove(clipID)
    snapshotState = ClipListSnapshotState(
      clipState: clipState,
      configuration: configuration,
      analyzingHighlightClipIDs: analyzingHighlightClipIDs,
      errorMessage: clipState.noticeMessage(for: configuration),
      isInteractionDisabled: snapshotState.isInteractionDisabled,
      isAddingClips: snapshotState.isAddingClips,
      canAddMoreClips: clipState.clips.count < ShareExtensionLimits.maxClipCount
    )

    applySnapshot(animatingDifferences: true)
    completion?(true)
    onRemove?(clipID)
  }

  private func performToggleMute(for clipID: UUID) {
    guard !snapshotState.isInteractionDisabled else {
      return
    }

    guard clipState.toggleMute(forClipWithID: clipID) != nil else {
      return
    }

    snapshotState = ClipListSnapshotState(
      clipState: clipState,
      configuration: configuration,
      analyzingHighlightClipIDs: analyzingHighlightClipIDs,
      errorMessage: snapshotState.errorMessage,
      isInteractionDisabled: snapshotState.isInteractionDisabled,
      isAddingClips: snapshotState.isAddingClips,
      canAddMoreClips: snapshotState.canAddMoreClips
    )
    applySnapshot(animatingDifferences: true)
    onToggleMute?(clipID)
  }

  private func performResetTrim(for clipID: UUID) {
    guard !snapshotState.isInteractionDisabled else {
      return
    }

    guard clipState.setManualTrim(nil, forClipWithID: clipID) != nil else {
      return
    }

    snapshotState = ClipListSnapshotState(
      clipState: clipState,
      configuration: configuration,
      analyzingHighlightClipIDs: analyzingHighlightClipIDs,
      errorMessage: clipState.noticeMessage(for: configuration),
      isInteractionDisabled: snapshotState.isInteractionDisabled,
      isAddingClips: snapshotState.isAddingClips,
      canAddMoreClips: snapshotState.canAddMoreClips
    )
    applySnapshot(animatingDifferences: true)
    onResetTrimClip?(clipID)
  }

  private func performSetPlaybackSpeed(_ speed: ClipSpeed, for clipID: UUID) {
    guard !snapshotState.isInteractionDisabled else {
      return
    }

    guard clipState.setPlaybackSpeed(speed, forClipWithID: clipID) != nil else {
      return
    }

    snapshotState = ClipListSnapshotState(
      clipState: clipState,
      configuration: configuration,
      analyzingHighlightClipIDs: analyzingHighlightClipIDs,
      errorMessage: clipState.noticeMessage(for: configuration),
      isInteractionDisabled: snapshotState.isInteractionDisabled,
      isAddingClips: snapshotState.isAddingClips,
      canAddMoreClips: snapshotState.canAddMoreClips
    )
    applySnapshot(animatingDifferences: true)
    onSetPlaybackSpeed?(clipID, speed)
  }

  // MARK: - Data Source

  private func configureBannerCell(
    _ cell: UICollectionViewListCell,
    content: BannerContentConfiguration,
    tinted: Bool
  ) {
    cell.contentConfiguration = content
    var background = ListCellBackgroundCompatibility.shared.groupedCellBackground(for: cell)
    if tinted {
      background.backgroundColor = ClipListStyle.warningTintColor
    }

    cell.backgroundConfiguration = background
    cell.accessories = []
    cell.contentView.accessibilityCustomActions = nil
    cell.invalidateIntrinsicContentSize()
  }

  private func configureDataSource() {
    let errorRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, Void> {
      [weak self] cell, _, _ in
      guard let self, let message = self.snapshotState.errorMessage else {
        return
      }

      let actions: [BannerAction]
      if self.snapshotState.isSingleClipNotice && self.snapshotState.canAddMoreClips {
        let controlsEnabled =
          !self.snapshotState.isInteractionDisabled && !self.snapshotState.isAddingClips
        actions = [
          BannerAction(
            title: "Add Video",
            systemImage: "plus",
            isProminent: true,
            showsActivityIndicator: self.snapshotState.isAddingClips,
            isEnabled: controlsEnabled
          ) { [weak self] in
            self?.onAddClips?()
          },
        ]
      } else {
        actions = []
      }

      let content = BannerContentConfiguration(
        symbolName: "exclamationmark.triangle.fill",
        iconColor: .systemOrange,
        title: nil,
        message: message,
        actions: actions
      )
      self.configureBannerCell(cell, content: content, tinted: false)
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

      let content = BannerContentConfiguration(
        symbolName: "exclamationmark.triangle.fill",
        iconColor: .systemOrange,
        title: warning.title,
        message: warning.message,
        actions: []
      )
      self.configureBannerCell(cell, content: content, tinted: true)
    }

    let clipRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, UUID> {
      [weak self] cell, _, clipID in
      guard
        let self,
        let displayState = self.snapshotState.clipDisplayState(for: clipID)
      else {
        return
      }

      cell.contentConfiguration = displayState.configuration

      var background = ListCellBackgroundCompatibility.shared.groupedCellBackground(for: cell)
      if displayState.configuration.hasWarningHighlight {
        background.backgroundColor = ClipListStyle.warningTintColor
      }

      cell.backgroundConfiguration = background

      if displayState.isInteractionDisabled {
        cell.accessories = []
        cell.contentView.accessibilityCustomActions = nil
      } else {
        if displayState.showsReorderAccessory {
          cell.accessories = [
            .reorder(
              displayed: .always,
              options: UICellAccessory.ReorderOptions(showsVerticalSeparator: false)
            ),
          ]
        } else {
          cell.accessories = []
        }

        let muteActionTitle: String
        if displayState.configuration.clip.isMuted {
          muteActionTitle = "Unmute"
        } else {
          muteActionTitle = "Mute"
        }

        var customActions: [UIAccessibilityCustomAction] = []
        if displayState.configuration.clip.canManualTrim {
          customActions.append(
            UIAccessibilityCustomAction(name: "Trim Clip") { [weak self] _ in
              guard let self else {
                return false
              }

              self.onTrimClip?(clipID)
              return true
            }
          )
        }

        if displayState.configuration.clip.canResetTrim(
          for: displayState.configuration.highlightMode
        ) {
          customActions.append(
            UIAccessibilityCustomAction(name: "Reset Trim") { [weak self] _ in
              guard let self else {
                return false
              }

              self.performResetTrim(for: clipID)
              return true
            }
          )
        }

        if !displayState.configuration.clip.isStaticPhoto {
          for speed in ClipSpeed.allCases where speed != displayState.configuration.clip.playbackSpeed {
            customActions.append(
              UIAccessibilityCustomAction(name: "Speed \(speed.displayName)") { [weak self] _ in
                guard let self else {
                  return false
                }

                self.performSetPlaybackSpeed(speed, for: clipID)
                return true
              }
            )
          }

          customActions.append(
            UIAccessibilityCustomAction(name: muteActionTitle) { [weak self] _ in
              guard let self else {
                return false
              }

              self.performToggleMute(for: clipID)
              return true
            }
          )
        }
        customActions.append(
          UIAccessibilityCustomAction(name: "Remove") { [weak self] _ in
            guard let self else {
              return false
            }

            self.performRemoval(of: clipID, completion: nil)
            return true
          }
        )
        cell.contentView.accessibilityCustomActions = customActions
      }

      cell.invalidateIntrinsicContentSize()
    }

    dataSource = UICollectionViewDiffableDataSource<ClipListSectionID, ClipListRowID>(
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
      self?.configureClipsSectionHeader(supplementaryView)
    }

    dataSource.supplementaryViewProvider = { collectionView, elementKind, indexPath in
      guard elementKind == UICollectionView.elementKindSectionHeader else {
        return nil
      }

      return collectionView.dequeueConfiguredReusableSupplementary(
        using: headerRegistration,
        for: indexPath
      )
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

      guard !self.snapshotState.isInteractionDisabled else {
        DispatchQueue.main.async { [weak self] in
          self?.applySnapshot(animatingDifferences: true)
        }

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
      self.snapshotState = ClipListSnapshotState(
        clipState: self.clipState,
        configuration: self.configuration,
        analyzingHighlightClipIDs: self.analyzingHighlightClipIDs,
        errorMessage: self.clipState.noticeMessage(for: self.configuration),
        isInteractionDisabled: self.snapshotState.isInteractionDisabled,
        isAddingClips: self.snapshotState.isAddingClips,
        canAddMoreClips: self.snapshotState.canAddMoreClips
      )
      self.onReorder?(orderedIDs)

      // UIKit invokes `didReorder` while still inside its diffable data source apply queue.
      // Synchronously forwarding `onReorder` keeps `ShareExtensionViewModel` aligned with the
      // visual order immediately, while deferring the post-reorder snapshot refresh updates row
      // badges and warnings on the next turn if SwiftUI has not already re-applied it.
      DispatchQueue.main.async { [weak self] in
        guard let self else {
          return
        }

        if self.lastAppliedSnapshotState != self.snapshotState {
          self.applySnapshot(animatingDifferences: true)
        }
      }
    }
  }

  private func applySnapshot(animatingDifferences: Bool) {
    guard let dataSource else {
      return
    }

    let previousItemIDs = Set(dataSource.snapshot().itemIdentifiers)
    let previousState = lastAppliedSnapshotState

    var snapshot = NSDiffableDataSourceSnapshot<ClipListSectionID, ClipListRowID>()

    if snapshotState.errorMessage != nil {
      snapshot.appendSections([.error])
      snapshot.appendItems([.error], toSection: .error)
    }

    let warningRows: [ClipListRowID] = snapshotState.warningBanners.map {
      ClipListRowID.warning($0.kind)
    }

    if !warningRows.isEmpty {
      snapshot.appendSections([.warning])
      snapshot.appendItems(warningRows, toSection: .warning)
    }

    if !snapshotState.clips.isEmpty {
      snapshot.appendSections([.clips])
      snapshot.appendItems(snapshotState.clips.map { ClipListRowID.clip($0.id) }, toSection: .clips)
    }

    let changedItems = snapshotState.reconfiguredRows(
      comparedTo: previousState,
      previousRowIDs: previousItemIDs
    )
    if !changedItems.isEmpty {
      snapshot.reconfigureItems(changedItems)
    }

    lastAppliedSnapshotState = snapshotState
    dataSource.apply(snapshot, animatingDifferences: animatingDifferences) { [weak self] in
      guard let self, !changedItems.isEmpty else {
        return
      }

      self.collectionView.collectionViewLayout.invalidateLayout()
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

    configureClipsSectionHeader(headerView)
  }

  func configureClipsSectionHeader(_ headerView: UICollectionViewListCell) {
    var content = UIListContentConfiguration.groupedHeader()
    content.text = snapshotState.sectionHeaderTitle
    headerView.contentConfiguration = content

    guard snapshotState.canAddMoreClips else {
      headerView.accessories = []
      return
    }

    var buttonConfig = UIButton.Configuration.plain()
    buttonConfig.buttonSize = .small
    buttonConfig.imagePadding = 3
    buttonConfig.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 2)
    buttonConfig.showsActivityIndicator = snapshotState.isAddingClips

    var titleAttributes = AttributeContainer()
    titleAttributes.font = UIFont.preferredFont(forTextStyle: .footnote, weight: .semibold)
    buttonConfig.attributedTitle = AttributedString("Add", attributes: titleAttributes)

    if !snapshotState.isAddingClips {
      buttonConfig.image = UIImage(
        systemName: "plus",
        withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1, scale: .medium)
      )
    }

    let addButton = MinimumHitAreaButton(
      configuration: buttonConfig,
      primaryAction: UIAction { [weak self] _ in
        self?.onAddClips?()
      }
    )
    addButton.isEnabled = !snapshotState.isInteractionDisabled && !snapshotState.isAddingClips
    addButton.accessibilityLabel = "Add Clips"
    addButton.accessibilityIdentifier = "clipsHeader.addButton"

    let accessoryConfig = UICellAccessory.CustomViewConfiguration(
      customView: addButton,
      placement: .trailing(displayed: .always),
      reservedLayoutWidth: .actual
    )
    headerView.accessories = [.customView(configuration: accessoryConfig)]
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

  @available(iOS 16, *)
  func collectionView(
    _ collectionView: UICollectionView,
    contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
    point: CGPoint
  ) -> UIContextMenuConfiguration? {
    guard indexPaths.count == 1, let indexPath = indexPaths.first else {
      return nil
    }

    return makeContextMenuConfiguration(for: indexPath, at: point, in: collectionView)
  }

  func collectionView(
    _ collectionView: UICollectionView,
    contextMenuConfigurationForItemAt indexPath: IndexPath,
    point: CGPoint
  ) -> UIContextMenuConfiguration? {
    return makeContextMenuConfiguration(for: indexPath, at: point, in: collectionView)
  }

  @available(iOS 16, *)
  func collectionView(
    _ collectionView: UICollectionView,
    contextMenuConfiguration configuration: UIContextMenuConfiguration,
    highlightPreviewForItemAt indexPath: IndexPath
  ) -> UITargetedPreview? {
    return makeTargetedThumbnailPreview(for: indexPath, in: collectionView)
  }

  @available(iOS 16, *)
  func collectionView(
    _ collectionView: UICollectionView,
    contextMenuConfiguration configuration: UIContextMenuConfiguration,
    dismissalPreviewForItemAt indexPath: IndexPath
  ) -> UITargetedPreview? {
    return makeTargetedThumbnailPreview(for: configuration, in: collectionView)
  }

  func collectionView(
    _ collectionView: UICollectionView,
    previewForHighlightingContextMenuWithConfiguration configuration: UIContextMenuConfiguration
  ) -> UITargetedPreview? {
    return makeTargetedThumbnailPreview(for: configuration, in: collectionView)
  }

  func collectionView(
    _ collectionView: UICollectionView,
    previewForDismissingContextMenuWithConfiguration configuration: UIContextMenuConfiguration
  ) -> UITargetedPreview? {
    return makeTargetedThumbnailPreview(for: configuration, in: collectionView)
  }

  func collectionView(
    _ collectionView: UICollectionView,
    willEndContextMenuInteraction configuration: UIContextMenuConfiguration,
    animator: (any UIContextMenuInteractionAnimating)?
  ) {
    let mappedController = previewControllersByConfiguration.object(forKey: configuration)
    let dismissingController: ClipPreviewViewController?
    if let mappedController {
      dismissingController = mappedController
    } else if let active = activePreviewController,
      let dismissedClipID = configuration.identifier as? String,
      active.clip.id.uuidString == dismissedClipID
    {
      dismissingController = active
    } else {
      dismissingController = nil
    }

    previewControllersByConfiguration.removeObject(forKey: configuration)
    dismissingController?.stopAndReleasePlayer()
    if animator == nil,
      let dismissingController,
      activePreviewController === dismissingController
    {
      activePreviewController = nil
    }

    animator?.addCompletion { [weak self, weak dismissingController] in
      dismissingController?.stopAndReleasePlayer()
      if let self,
        let dismissingController,
        self.activePreviewController === dismissingController
      {
        self.activePreviewController = nil
      }
    }
  }

  // MARK: - Press-and-Hold Video Preview

  private func makeContextMenuConfiguration(
    for indexPath: IndexPath,
    at point: CGPoint,
    in collectionView: UICollectionView
  ) -> UIContextMenuConfiguration? {
    guard !snapshotState.isInteractionDisabled else {
      return nil
    }

    guard let row = dataSource.itemIdentifier(for: indexPath), case .clip(let clipID) = row else {
      return nil
    }

    guard let clip = snapshotState.clips.first(where: { $0.id == clipID }) else {
      return nil
    }

    // Do not intercept presses on the trailing reorder drag handle so reordering stays immediate.
    if let cell = collectionView.cellForItem(at: indexPath) {
      let pointInContent = collectionView.convert(point, to: cell.contentView)
      guard cell.contentView.bounds.contains(pointInContent) else {
        return nil
      }
    }

    weak var configurationRef: UIContextMenuConfiguration?
    let configuration = UIContextMenuConfiguration(
      identifier: clipID.uuidString as NSString,
      previewProvider: { [weak self] in
        guard let self else {
          return nil
        }

        return self.instantiatePreviewController(for: configurationRef, clip: clip)
      },
      actionProvider: { [weak self] _ in
        guard let self else {
          return nil
        }

        return self.makeContextMenu(for: clip)
      }
    )
    configurationRef = configuration
    return configuration
  }

  func instantiatePreviewController(
    for configuration: UIContextMenuConfiguration?,
    clip: ClipItem
  ) -> ClipPreviewViewController {
    if let previousPreview = activePreviewController {
      previousPreview.stopAndReleasePlayer()
    }

    let previewController = ClipPreviewViewController(
      clip: clip,
      containerSize: view.bounds.size
    )
    activePreviewController = previewController
    if let configuration {
      previewControllersByConfiguration.setObject(
        previewController,
        forKey: configuration
      )
    }

    return previewController
  }

  func makeContextMenu(for clip: ClipItem) -> UIMenu {
    let removeAction = UIAction(
      title: "Remove Clip",
      image: UIImage(systemName: "trash"),
      attributes: .destructive
    ) { [weak self] _ in
      self?.performRemoval(of: clip.id, completion: nil)
    }

    if clip.isStaticPhoto {
      return UIMenu(children: [removeAction])
    }

    let trimAttributes: UIMenuElement.Attributes
    if clip.canManualTrim {
      trimAttributes = []
    } else {
      trimAttributes = [.disabled]
    }

    let trimAction = UIAction(
      title: "Trim Clip…",
      image: UIImage(systemName: "scissors"),
      attributes: trimAttributes
    ) { [weak self] _ in
      self?.onTrimClip?(clip.id)
    }

    let muteTitle: String
    let muteSymbol: String
    if clip.isMuted {
      muteTitle = "Unmute Clip"
      muteSymbol = "speaker.wave.2"
    } else {
      muteTitle = "Mute Clip"
      muteSymbol = "speaker.slash"
    }

    let muteAction = UIAction(
      title: muteTitle,
      image: UIImage(systemName: muteSymbol)
    ) { [weak self] _ in
      self?.performToggleMute(for: clip.id)
    }

    var actions: [UIMenuElement] = [trimAction]
    if clip.canResetTrim(for: configuration.highlightMode) {
      let resetTrimAction = UIAction(
        title: "Reset Trim",
        image: UIImage(systemName: "arrow.counterclockwise")
      ) { [weak self] _ in
        self?.performResetTrim(for: clip.id)
      }
      actions.append(resetTrimAction)
    }

    let speedMenuTitle: String
    if clip.isSpedUp {
      speedMenuTitle = "Speed (\(clip.playbackSpeed.displayName))"
    } else {
      speedMenuTitle = "Speed"
    }

    let speedActions: [UIAction] = ClipSpeed.allCases.map { speed in
      let state: UIMenuElement.State
      if clip.playbackSpeed == speed {
        state = .on
      } else {
        state = .off
      }

      return UIAction(title: speed.displayName, state: state) { [weak self] _ in
        self?.performSetPlaybackSpeed(speed, for: clip.id)
      }
    }
    let speedMenu = UIMenu(
      title: speedMenuTitle,
      image: UIImage(systemName: SystemSymbolCompatibility.shared.playbackSpeed),
      children: speedActions
    )
    actions.append(speedMenu)
    actions.append(muteAction)
    actions.append(removeAction)
    return UIMenu(children: actions)
  }

  private func makeTargetedThumbnailPreview(
    for configuration: UIContextMenuConfiguration,
    in collectionView: UICollectionView
  ) -> UITargetedPreview? {
    guard
      let idString = configuration.identifier as? String,
      let clipID = UUID(uuidString: idString),
      let indexPath = dataSource.indexPath(for: .clip(clipID))
    else {
      return nil
    }

    return makeTargetedThumbnailPreview(for: indexPath, in: collectionView)
  }

  private func makeTargetedThumbnailPreview(
    for indexPath: IndexPath,
    in collectionView: UICollectionView
  ) -> UITargetedPreview? {
    guard
      let cell = collectionView.cellForItem(at: indexPath),
      cell.window != nil
    else {
      return nil
    }

    let rowView: ClipRowContentView?
    if let direct = cell.contentView as? ClipRowContentView {
      rowView = direct
    } else {
      rowView =
        cell.contentView.subviews.first(where: { $0 is ClipRowContentView }) as? ClipRowContentView
    }

    guard
      let thumbnailContainer = rowView?.thumbnailContainer,
      thumbnailContainer.window != nil
    else {
      return nil
    }

    let parameters = UIPreviewParameters()
    parameters.backgroundColor = .clear
    parameters.visiblePath = UIBezierPath(
      roundedRect: thumbnailContainer.bounds,
      cornerRadius: 8
    )
    return UITargetedPreview(view: thumbnailContainer, parameters: parameters)
  }
}
