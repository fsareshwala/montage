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

  private struct ClipRowDisplayState: Equatable {
    let configuration: ClipRowContentConfiguration
    let showsReorderAccessory: Bool
    let isInteractionDisabled: Bool
  }

  private struct WarningBannerDisplayState: Equatable {
    let banner: ShareSheetWarningBanner
    let isInteractionDisabled: Bool
    let isAddingClips: Bool
    let canAddMoreClips: Bool
  }

  private struct AutoTrimOverrideDisplayState: Equatable {
    let interval: TrimInterval
    let isInteractionDisabled: Bool
    let isAddingClips: Bool
  }

  private var collectionView: UICollectionView!
  private var dataSource: UICollectionViewDiffableDataSource<SectionID, RowID>!

  private var clipState = ShareClipListState()
  private var configuration = MergeConfiguration()
  private var snapshotState = SnapshotState()
  private var lastAppliedSnapshotState: SnapshotState?
  private var onReorder: (([UUID]) -> Void)?
  private var onRemove: ((UUID) -> Void)?
  private var onAddClips: (() -> Void)?
  private var onToggleAutoTrimForMerge: (() -> Void)?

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

  func apply(_ props: ClipListCollectionView) {
    let previousState = snapshotState
    self.clipState = props.clipState
    self.configuration = props.configuration
    self.snapshotState = makeSnapshotState(
      from: props.clipState,
      configuration: props.configuration,
      autoTrimOverrideInterval: props.autoTrimOverrideInterval,
      errorMessage: props.errorMessage,
      isInteractionDisabled: props.isInteractionDisabled,
      isAddingClips: props.isAddingClips,
      canAddMoreClips: props.canAddMoreClips
    )
    self.onReorder = props.onReorder
    self.onRemove = props.onRemove
    self.onAddClips = props.onAddClips
    self.onToggleAutoTrimForMerge = props.onToggleAutoTrimForMerge

    guard isViewLoaded else {
      return
    }

    collectionView.isScrollEnabled = !props.isScrollDisabled

    if lastAppliedSnapshotState == nil || previousState != snapshotState {
      let shouldAnimate = lastAppliedSnapshotState != nil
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

      let content = BannerContentConfiguration(
        symbolName: "exclamationmark.triangle.fill",
        iconColor: .systemOrange,
        title: nil,
        message: message,
        actions: []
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

      let content = BannerContentConfiguration(
        symbolName: "exclamationmark.triangle.fill",
        iconColor: .systemOrange,
        title: warning.title,
        message: warning.message,
        actions: actions
      )
      self.configureBannerCell(cell, content: content, tinted: true)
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

      let content = BannerContentConfiguration(
        symbolName: "scissors",
        iconColor: .secondaryLabel,
        title: "Auto-Trim Off for This Merge",
        message:
          "Your \(interval.displayName) Auto-Trim setting is still enabled in the Montage app.",
        actions: actions
      )
      self.configureBannerCell(cell, content: content, tinted: false)
    }

    let clipRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, UUID> {
      [weak self] cell, _, clipID in
      guard
        let self,
        let displayState = self.clipDisplayState(for: clipID, in: self.snapshotState)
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
    let previousState = lastAppliedSnapshotState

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

    let changedItems = snapshot.itemIdentifiers.filter { row in
      guard previousItemIDs.contains(row) else {
        return false
      }

      return shouldReconfigureRow(row, from: previousState, to: snapshotState)
    }
    if !changedItems.isEmpty {
      snapshot.reconfigureItems(changedItems)
    }

    lastAppliedSnapshotState = snapshotState
    dataSource.apply(snapshot, animatingDifferences: animatingDifferences) { [weak self] in
      guard let self, !changedItems.isEmpty else {
        return
      }

      ListCellBackgroundCompatibility.shared.invalidateLayoutIfNeededAfterReconfigure(
        on: self.collectionView
      )
    }
    updateClipsSectionHeader()
  }

  private func shouldReconfigureRow(
    _ row: RowID,
    from previousState: SnapshotState?,
    to currentState: SnapshotState
  ) -> Bool {
    guard let previousState else {
      return true
    }

    switch row {
    case .error:
      return previousState.errorMessage != currentState.errorMessage
    case .warning(let kind):
      return warningDisplayState(for: kind, in: previousState)
        != warningDisplayState(for: kind, in: currentState)
    case .autoTrimOverride:
      return autoTrimOverrideDisplayState(in: previousState)
        != autoTrimOverrideDisplayState(in: currentState)
    case .clip(let clipID):
      return clipDisplayState(for: clipID, in: previousState)
        != clipDisplayState(for: clipID, in: currentState)
    }
  }

  private func clipDisplayState(
    for clipID: UUID,
    in state: SnapshotState
  ) -> ClipRowDisplayState? {
    guard let index = state.clips.firstIndex(where: { $0.id == clipID }) else {
      return nil
    }

    let clip = state.clips[index]
    let isMismatched = state.orientationAudit?.isMismatched(clip) ?? false
    let hasMismatches = state.orientationAudit?.hasMismatches ?? false
    let showsReferenceOrientation = index == 0 && hasMismatches
    let trimImpact = state.trimAudit?.impact(for: clip)

    let configuration = ClipRowContentConfiguration(
      orderIndex: index + 1,
      clip: clip,
      isOrientationMismatched: isMismatched,
      showsReferenceOrientation: showsReferenceOrientation,
      trimImpact: trimImpact
    )
    return ClipRowDisplayState(
      configuration: configuration,
      showsReorderAccessory: state.clips.count >= 2,
      isInteractionDisabled: state.isInteractionDisabled
    )
  }

  private func warningDisplayState(
    for kind: ShareSheetWarningBanner.Kind,
    in state: SnapshotState
  ) -> WarningBannerDisplayState? {
    guard let banner = state.warningBanners.first(where: { $0.kind == kind }) else {
      return nil
    }

    return WarningBannerDisplayState(
      banner: banner,
      isInteractionDisabled: state.isInteractionDisabled,
      isAddingClips: state.isAddingClips,
      canAddMoreClips: state.canAddMoreClips
    )
  }

  private func autoTrimOverrideDisplayState(
    in state: SnapshotState
  ) -> AutoTrimOverrideDisplayState? {
    guard let interval = state.autoTrimOverrideInterval else {
      return nil
    }

    return AutoTrimOverrideDisplayState(
      interval: interval,
      isInteractionDisabled: state.isInteractionDisabled,
      isAddingClips: state.isAddingClips
    )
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
