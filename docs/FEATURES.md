# Montage — Feature Ledger & Provenance

This document tracks every implemented feature in **Montage**
(`com.sareshwala.faraaz.montage`), its default configuration, and the user intent behind it. AI
agents must keep this file synchronized with code changes.

---

## Implemented Features (v1.0 Baseline)

### 1. Share Sheet Clip Ordering, Removal, Merging, and Single-Clip Trimming (`com.sareshwala.faraaz.montage.share`)

- **Behavior:** Loaded directly via `NSExtensionPrincipalClass` (`ShareViewController`, without a
  storyboard) and coordinated by `ShareExtensionViewModel` (with token-guarded merge progress
  callbacks so late export updates cannot overwrite completion or cancellation states). Accepts
  1–30 videos from the iOS Photos Share Sheet (reading the maximum count from
  `ShareExtension/Info.plist`), displays a compact reorderable list (`UICollectionView`
  inset-grouped list under the **Video Clips** section header with no section footer and
  `UICellAccessory.reorder(displayed: .always)` for 2+ clips) with immediate
  trailing drag handles, standard iOS trailing swipe-left-to-remove actions (supporting partial
  swipe + **Remove** tap, full-swipe removal, and a VoiceOver **Remove** custom action), press-and-hold
  video previews (`UIContextMenuConfiguration` + lightweight looping `ClipPreviewViewController`
  zooming from the clip thumbnail with an instant poster frame, aspect-matched dimensions, a
  **Remove Clip** action, and reorder-handle exclusion), thumbnail
  previews, clip durations, live summary pill updates, and a docked (non-floating) bottom bar
  anchored strictly below the clip list containing a per-merge **Auto-Trim** toggle (defaulting to
  the host-app setting without mutating it) above **Merge and Save** (for 2+ clips) or **Trim and
  Save** (for an eligible single clip). Removing a clip deletes
  its temporary input copy immediately without affecting sibling clips, recalculates orientation
  mismatch and heavy-trim highlights live, and displays a **No Clips Remaining** empty state with a
  **Close** action if all clips are removed. Stale temporary exports and Share Sheet staging
  directories left behind by abrupt extension termination are swept automatically on load and host
  app launch (`VideoMergeEngine.cleanupStaleTemporaryFiles`). When 1 clip is selected (or remains
  after removal) and **Auto-Trim to Fixed Intervals** is enabled with excess footage past the last
  completed interval, Montage displays a prominent amber **Single Clip Trim** warning banner
  explaining how much extra footage past the configured interval will be trimmed off (showing the
  exact trimmed duration, plus before/after durations when they differ), highlights the clip row
  with a matching amber `0:XX trimmed` scissors badge, hides drag handles, updates the section
  header to **Selected Clip**, and enables **Trim and Save**. When 1 clip cannot be trimmed
  (Auto-Trim is disabled, the clip is shorter than one interval, or it already matches an interval
  mark), the action button stays disabled with an explanatory notice.
- **Provenance & Rationale:** Created to replace multi-step iMovie timelines when combining 10–30s
  kid activity clips, and extended so users who enable **Auto-Trim to Fixed Intervals** can also
  share a single long clip to trim off trailing footage without opening a timeline editor, with an
  explicit warning so the destructive tail trim is never a surprise. Standard iOS swipe-left removal
  lets users drop an accidental or mismatched clip directly in the Share Sheet while preserving
  always-visible trailing drag handles without entering edit mode or re-selecting videos in Photos.
  The multi-clip section header was renamed from **Drag to Reorder** to **Video Clips** and the
  "Swipe left on a clip to remove it." section footer was removed to keep the Share Sheet clean and
  avoid explaining standard iOS drag and swipe gestures already conveyed by native UI conventions.
  The bottom section was changed from a floating overlay to a docked footer strictly below the clip
  list so the last clip's drag handle and swipe-left controls are never obscured. Press-and-hold
  clip previews let users quickly verify which video is which when static thumbnails look similar—
  using a lightweight `AVQueuePlayer` + `AVPlayerLooper` + `AVPlayerLayer` with a 1-second forward
  buffer and immediate teardown on dismissal to stay safely within the ~120 MB Share Extension
  memory ceiling while ignoring presses on the trailing drag handle so reordering stays effortless.
  Persistent global settings remain omitted from the Share Sheet to keep the export flow fast and
  distraction-free.
- **Key Files:** `ShareExtension/Info.plist`, `ShareExtension/ShareViewController.swift`,
  `ShareExtension/ShareExtensionView.swift`, `ShareExtension/ClipListCollectionView.swift`,
  `ShareExtension/VideoLibraryPickerView.swift`, `Shared/ShareExtensionViewModel.swift`,
  `Shared/ClipListRowViews.swift`, `Shared/ClipPreviewViewController.swift`, `Shared/AppSettings.swift`,
  `Shared/ClipItem.swift`, `Shared/VideoMergeEngine.swift`, `Shared/MediaCompatibility.swift`,
  `Shared/UICompatibility.swift`, `ios-shared` (`UICompatibility` Swift Package),
  `MontageTests/CompatibilityLayerTests.swift`, `MontageTests/MergeConfigurationAndClipTests.swift`,
  `MontageTests/ShareExtensionViewModelTests.swift`, `MontageUITests/PhotosShareSheetUITests.swift`.

### 2. Mixed Orientation Normalization, Passthrough Fast Path, & Share Sheet Mismatch Warning (`VideoMergeEngine`, `ShareExtensionView`)

- **Behavior:** Reads `preferredTransform`, `naturalSize`, and track format descriptions from each
  `AVAsset`, locks composition `renderSize` to the first clip's oriented dimensions, and
  scales/centers subsequent clips to fit without cropping or sideways rotation. When all clips share
  matching dimensions, `preferredTransform`, video codec, and audio presence/codec with instant cuts
  (`TransitionStyle.none`) and no Auto-Trim cut, `VideoMergeEngine` preserves the source track
  transform and attempts a lossless `AVAssetExportPresetPassthrough` export first for near-instant,
  low-memory merging, automatically falling back to `AVAssetExportPresetHighestQuality` and
  `AVAssetExportPreset1920x1080` with the normalized `AVVideoComposition` on any failure. On the
  Share Sheet reordering screen, `ClipOrientationAudit` evaluates all clips against the first clip's
  orientation (`portrait`, `landscape`, or `square`). When any subsequent clip does not match the
  first clip, a non-blocking **Incompatible Orientations** warning banner explains the output
  orientation and black-bar impact, Clip 1 displays its reference orientation, and each mismatched row
  is highlighted with a subtle amber tint, orange thumbnail border, and warning orientation label.
  Highlights and banner copy update live as clips are reordered or removed, stack alongside any
  Auto-Trim warning banners, and **Merge and Save** remains enabled.
  `ClipListCollectionViewController` enables constraint-aware self-sizing invalidation
  (`UICollectionView.selfSizingInvalidation = .enabledIncludingConstraints` on iOS 16+, layout
  invalidation fallback on iOS 15), scopes `reconfigureItems` to rows whose rendered display state
  changed, and uses `.required` vertical label/icon priorities on `ClipRowContentView` so stacked
  orientation and trim badges always re-measure immediately after diffable updates without needing a
  drag lift.
- **Provenance & Rationale:** Merging portrait and landscape clips together produces letterboxing or
  pillarboxing that looks jarring, even when aspect-normalized, whereas homogeneous camera clips
  with instant cuts do not need a full video re-encode. Combining a lossless passthrough fast path
  with live mismatch warnings keeps typical merges instantaneous and well inside Share Extension
  memory limits while helping users notice accidental orientation mismatches before saving.
- **Key Files:** `Shared/VideoMergeEngine.swift`, `Shared/MediaCompatibility.swift`,
  `Shared/ClipItem.swift`, `Shared/ClipListRowViews.swift`, `ShareExtension/ShareExtensionView.swift`,
  `ShareExtension/ClipListCollectionView.swift`, `ios-shared` (`UICompatibility`),
  `MontageTests/CompatibilityLayerTests.swift`, `MontageTests/MergeConfigurationAndClipTests.swift`,
  `MontageTests/VideoMergeEngineTests.swift`.

### 3. Configurable Clip Transitions (Host App Setting)

- **Behavior:** `Picker` control in Host App for transition style (`None` [Default],
  `Cross Dissolve`, `Dip to Black`, `Slide`) using a fixed `0.5`-second transition duration with
  A/B `AVMutableCompositionTrack` lanes and audio crossfades.
- **Provenance & Rationale:** Allows subtle polish between clips while keeping settings minimal
  (no duration knob) and defaulting to instant cuts for fastest export speed.
- **Key Files:** `Shared/AppSettings.swift`, `Shared/VideoMergeEngine.swift`.

### 4. Automatic Date and Location Preservation (Always On)

- **Behavior:** Always copies `creationDate` and `location` from the first clip onto the newly
  created `PHAssetCreationRequest` when saving to Photos. Explained succinctly in the
  **Settings** section footer in the host app rather than exposed as a toggle.
- **Provenance & Rationale:** Merging clips days later normally stamps the montage with "today's"
  date and drops GPS coordinates, breaking chronological order in Photos. Because users almost
  always want original date and location preserved—and iOS Photos already lets users strip location
  when sharing or edit date/location in Info—removing the toggle keeps the host app settings screen
  focused on genuinely personal preferences.
- **Key Files:** `Shared/VideoMergeEngine.swift`, `Montage/ContentView.swift`.

### 5. Post-Merge Source Clip Cleanup (Host App Setting — Default: OFF)

- **Behavior:** Prompts the user via `PHAssetChangeRequest.deleteAssets(_:)` to delete the
  individual source clips _only after_ the merged montage is verified saved.
- **Provenance & Rationale:** Keeps the Photos library tidy by removing redundant 15-second
  fragments once the montage succeeds, while defaulting OFF to prevent accidental data loss.
- **Key Files:** `Shared/AppSettings.swift`, `Shared/VideoMergeEngine.swift`.

### 6. Auto-Trim to Fixed Intervals (Host App Setting — Default: OFF)

- **Behavior:** Opt-in toggle with explanatory description inline beneath the title and toggle. When
  enabled, trims the end of merged montages (and single shared clips that exceed one completed
  interval) down to the nearest completed interval (`5 seconds` [`0:05`, `0:10`, `0:15`...],
  `15 seconds` [`0:15`, `0:30`, `0:45`, `1:00`...], or `30 seconds` [Default: `0:30`, `1:00`,
  `1:30`...]) with a 0.3s audio fade-out. Videos shorter than one interval are untouched, and single
  clips display an amber **Single Clip Trim** warning banner and `0:XX trimmed` row badge in the
  Share Sheet before trimming. Whenever Auto-Trim cuts tail footage from any clip (`ClipTrimImpact`),
  the affected clip row keeps its original duration headline and displays a monospaced-digit
  scissors badge below showing the exact trimmed duration (`0:XX trimmed`, or `< 0:01 trimmed` for
  sub-half-second cuts, or `Removed by Auto-Trim` when 100% cut out): normal multi-clip cuts
  (`<= 50%` of the clip) use a neutral secondary gray badge without row tinting or a warning banner,
  while heavy multi-clip cuts (`> 50%` or `100%` removed) and single-clip trims use amber warning
  badges and row highlights. On multi-clip merges, `ClipTrimAudit` evaluates per-clip tail trimming
  (accounting for transition overlaps) and displays a stacked amber **Heavy Auto-Trim** or **Clip
  Will Be Cut Out** warning banner whenever any clip will lose more than 50% of its duration
  (including 100% removal), stating the exact duration trimmed off the last surviving clip alongside
  the before/after output durations and minimum extra footage needed to reach the next interval mark,
  and provides an inline **Add Video** pill button (via out-of-process `PHPickerViewController`)
  while suggesting that the user turn off Auto-Trim below. The docked bottom section always
  displays a per-merge **Auto-Trim** toggle (showing the configured interval and initialized from
  the host-app setting) right above **Merge and Save** / **Trim and Save** so users can disable (or
  enable) Auto-Trim on any merge without mutating their saved host-app preference.
- **Provenance & Rationale:** Personal workflow preference so saved videos share uniform lengths in
  the library—both when combining multiple clips and when trimming a single slightly-over-length
  clip. Strictly opt-in (default OFF) in host-app settings with clear helper text, explicit
  single-clip warnings, and per-clip heavy-trim/removal safeguards. Moving the per-merge Auto-Trim
  control from a conditional warning-banner pill and override card into an always-available toggle
  docked above the primary Save button lets users disable (or opt into) Auto-Trim on *any* merge—not
  only when heavy trimming triggers—while simplifying the warning banner to a single **Add Video**
  action and freeing up the bottom of the clip list from floating-button overlap.
  Showing the exact trimmed duration (`0:XX trimmed`) directly on the affected clip row (in neutral
  gray for routine `<= 50%` trims and amber for `> 50%` / single-clip trims) and in warning banners
  eliminates mental math—users no longer have to sum individual clip lengths and subtract the header
  pill duration or convert percentages to seconds themselves.
- **Key Files:** `Shared/AppSettings.swift`, `Shared/ClipItem.swift`,
  `Shared/ClipListRowViews.swift`, `Shared/VideoMergeEngine.swift`,
  `Shared/ShareExtensionViewModel.swift`, `ShareExtension/ShareExtensionView.swift`,
  `ShareExtension/ClipListCollectionView.swift`, `ShareExtension/VideoLibraryPickerView.swift`,
  `MontageTests/MergeConfigurationAndClipTests.swift`,
  `MontageTests/CompatibilityLayerTests.swift`, `MontageTests/ShareExtensionViewModelTests.swift`,
  `MontageUITests/PhotosShareSheetUITests.swift`.

### 7. Host App Privacy-Compliant Photo Access Status, About, and Other Apps Sections

- **Behavior:** The host app does not pre-prompt for Photo Library access before the user saves a
  video. `PhotoAccessPresentation` hides the **Status** section when authorization is
  `.notDetermined` or `.authorized` and only surfaces neutral informational copy (with **Open
  Settings** for `.limited` / `.denied`) when access is limited, denied, or restricted. Directly
  underneath `Settings`, the host app `Form` displays inline `About` (`Privacy Policy`,
  `Share Montage`, `Report a Bug`, and `Source Code`, all styled with `Color.primary` titles and
  accent-tinted icons to match `NavigationLink` and native iOS Settings rows) and `Other Apps from
  the Developer` (`Forecash` and `Clean Dial`) sections. `HostAppPresentationTests` verifies that
  `PrivacyPolicyView.policyText` stays verbatim in sync with `PRIVACY.md`.
- **Provenance & Rationale:** Satisfies App Store Review Guideline 5.1.1(iv) by deferring the system
  Photo Library permission prompt to the moment of saving in the Share Extension and never
  pressuring users who choose Limited Access to upgrade. Inline About and Other Apps sections mirror
  the developer's other open-source iOS apps for transparency, easy issue reporting, and cross-app
  discovery without requiring a separate modal sheet. Using explicit `Color.primary` (instead of
  hierarchical `.primary`, which inherits `Button`/`ShareLink` tint inside a `Form`) keeps all About
  row titles visually consistent with `Privacy Policy` and Apple HIG navigation-row conventions.
- **Key Files:** `Montage/ContentView.swift`, `Montage/PrivacyPolicyView.swift`, `PRIVACY.md`,
  `Shared/UICompatibility.swift`, `MontageTests/HostAppPresentationTests.swift`,
  `ios-shared` (`OtherApps` and `UICompatibility` Swift Package libraries).

### 8. Automated Release Versioning & App Store Connect Submission

- **Behavior:** `.github/workflows/release.yml` delegates to the shared composite action
  `fsareshwala/ios-shared/.github/actions/ios-release@master` to provide a one-click
  `workflow_dispatch` trigger on the repository's default branch (`patch` / `minor` / `major` /
  `resubmit`, optional `whats_new`, optional `custom_version`, and optional `dry_run`). After
  validating App Store Connect API credentials (`ASC_ISSUER_ID`, `ASC_KEY_ID`, `ASC_PRIVATE_KEY`),
  it updates `MARKETING_VERSION` for both `Montage` and `ShareExtension` in
  `montage.xcodeproj/project.xcproj`, commits when the version changes, tags `ios/vX.Y.Z`,
  publishes a GitHub Release, creates/updates the matching iOS App Store Connect version and What's
  New notes, polls until the tag-triggered Xcode Cloud build finishes processing (`VALID`), attaches
  the build, and submits the version for App Review. In `resubmit` mode (used when responding to an
  App Store rejection), preflight verifies an editable/rejected version matching the current version
  exists in App Store Connect, deletes any existing GitHub Release and remote tag before recreating
  the annotated tag so Xcode Cloud receives a fresh tag-creation event, resolves any `REJECTED`
  `reviewSubmissionItem` in an `UNRESOLVED_ISSUES` submission, and resubmits the new build under the
  same version.
- **Provenance & Rationale:** Eliminates manual version creation, build attachment, and review
  submission in App Store Connect while keeping one shared release implementation across Montage,
  Clean Dial, and ForeCash, ensuring the shipped version tag points to what actually shipped,
  keeping the host app and Share Extension versions synchronized, and letting Xcode Cloud handle
  build numbering natively.
- **Key Files:** `.github/workflows/release.yml`,
  `fsareshwala/ios-shared` (`.github/actions/ios-release/action.yml`,
  `.github/actions/ios-release/asc_release.py`), `montage.xcodeproj/project.xcproj`,
  `montage.xcodeproj/xcshareddata/xcodecloud/manifest.json`.

### 9. Anonymous Usage Analytics & Share Extension App Group Event Relay

- **Behavior:** Integrates Google Analytics for Firebase via `FirebaseAnalyticsCore` (omitting
  IDFA/AdSupport and on-device ad conversion libraries so no ATT tracking prompt is required and
  `NSPrivacyTracking` remains `false`). `FirebaseAnalyticsLogger` links exclusively into the
  `Montage` host app target, validates `GoogleService-Info.plist` via
  `FirebaseConfigurationValidator` before calling `FirebaseApp.configure()`, and disables analytics
  collection in `DEBUG` builds unless `-FIRDebugEnabled` or `-FIRAnalyticsDebugEnabled` is passed
  for Firebase Console DebugView testing. Inside `ShareExtension`, `ExtensionAnalyticsLogger`
  writes strongly-typed events and user properties atomically as individual `<epochMillis>-<UUID>.json`
  files inside `AppSettings.sharedContainerURL/MontageAnalyticsQueue` (`AppGroupAnalyticsQueue`,
  capped at 500 records) and submits a `BGAppRefreshTaskRequest`
  (`com.sareshwala.faraaz.montage.analytics-flush`). The host app drains spooled Share Extension
  records into Firebase Analytics on launch, whenever `scenePhase` becomes `.active`, and during
  background app refresh wakes. Emits anonymous user properties (`pref_transition_style`,
  `pref_auto_trim`, `pref_trim_interval`, `pref_source_cleanup`, `photo_auth_status`) and 19
  anonymous custom events covering host-app screen views, user-initiated setting changes, photo
  access banners and system Settings handoffs, About/Other Apps taps, Share Sheet opening modes and
  load timings, warning banner impressions (`orientation`, `heavy_trim`, `single_clip_trim`),
  reordering and clip removal (including whether actions resolved orientation or heavy-trim
  warnings), adding filler videos via `PHPickerViewController`, per-merge Auto-Trim overrides,
  Share Sheet dismissals, merge/trim starts, export completions (including export preset tier
  `passthrough` / `highest_quality` / `1080p`, passthrough eligibility, fallback usage, export
  latency, trimmed duration, and boolean flags for preserved date/location without sending actual
  timestamps or coordinates), post-merge source clip cleanup outcomes, and sanitized error
  categories. `Shared/PrivacyInfo.xcprivacy`, `PRIVACY.md`, `PrivacyPolicyView`, and `README.md`
  declare anonymous unlinked product interaction, coarse location, and app-instance device ID
  analytics collection.
- **Provenance & Rationale:** App Store Connect only captures opt-in host-app foreground sessions
  and provides zero visibility into Share Extension usage, feature adoption, warning effectiveness,
  or lossless passthrough vs. re-encode export rates. Keeping `FirebaseAnalyticsCore` out of
  `ShareExtension.appex` and relaying via a lock-free per-file App Group spool preserves a single
  unified `app_instance_id` per user, adds zero SDK memory overhead to the strict ~120 MB Share
  Extension limit, and guarantees events logged right before `completeRequest` / `cancelRequest`
  are never lost when iOS terminates the extension process.
- **Key Files:** `Shared/AnalyticsService.swift`, `Montage/FirebaseAnalyticsService.swift`,
  `Montage/MontageApp.swift`, `Montage/Info.plist`, `Montage/ContentView.swift`,
  `Montage/PrivacyPolicyView.swift`, `Shared/AppSettings.swift`,
  `Shared/ShareExtensionViewModel.swift`, `Shared/VideoMergeEngine.swift`,
  `Shared/PrivacyInfo.xcprivacy`, `GoogleService-Info.plist`, `PRIVACY.md`, `README.md`,
  `montage.xcodeproj/project.xcproj`, `MontageTests/AnalyticsTests.swift`,
  `MontageTests/HostAppPresentationTests.swift`,
  `MontageTests/ShareExtensionConfigurationTests.swift`.
