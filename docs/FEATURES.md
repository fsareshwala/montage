# Montage — Feature Ledger & Provenance

Tracks implemented features, defaults, rationale, and files (`AGENTS.md §2–§4`). Paths are
repo-root-relative.

---

## Implemented Features (v1.0 Baseline)

### 1. Share Sheet and In-App Clip Ordering, Removal, Mute, Add, Preview, and Merging

- Runs as the Photos Share Extension (`AGENTS.md §3`) and in-app via **Select Videos to Merge**
  (**How It Works** -> `VideoLibraryPickerView` -> `ShareExtensionView`, `origin = host_app`).
  `ShareExtensionViewModel` token-guards progress callbacks against late overwrites, reloads
  `AppSettings` on foreground return (preserving manual per-merge Auto-Trim overrides) so previewed
  state matches Save, disables mutations/Save during active picker, preview, clip-add, or
  merge/completion phases, and blocks interactive pull-to-dismiss while merging/saving.
- Accepts 1–30 videos and **Live Photos** (`NSExtensionActivationSupportsMovieWithMaxCount` and
  `NSExtensionActivationSupportsImageWithMaxCount` = `30`;
  `PHPickerFilter.any(of: [.videos, .livePhotos])`), enforcing the 30-clip cap after filtering
  supported providers so mixed selections never stage >30 clips and skipped static images never
  consume capacity. Extracts paired `.mov` resources (`.fullSizePairedVideo` / `.pairedVideo`) from
  `PHLivePhoto` items and skips flat static photos.
- Inset-grouped `UICollectionView` under **Video Clips** (no footer; **Selected Clip** without drag
  handles for 1 clip) with `UICellAccessory.reorder(displayed: .always)` for 2+ clips, trailing
  **+ Add** header button (`44x44pt` `MinimumHitAreaButton` below the 30-clip cap, plus inline
  **Add Video** pill on single-clip minimum-count notices), thumbnails, durations, and tappable
  summary preview pill (`▶ N clips · 0:XX`).
- **Swipe-left removal:** Partial swipe + **Remove**, full-swipe, and VoiceOver **Remove** action;
  deletes staged input file immediately, updates `§2`/`§6` highlights live, and shows
  **No Clips Remaining** + **Close** when empty.
- **Press-and-hold preview & Per-Clip Mute:** `UIContextMenuConfiguration` + looping
  `ClipPreviewViewController` (`AVQueuePlayer` + `AVPlayerLooper` + `AVPlayerLayer`, 1s forward
  buffer, preserving unbaked Slo-Mo speed ramps, immediate teardown on dismissal) zooming from the
  thumbnail with instant poster frame, aspect-matched bounds, **Mute Clip** / **Unmute Clip** (also
  a VoiceOver action; shows neutral `Muted` badge and omits clip audio in previews/exports),
  **Remove Clip**, and drag-handle exclusion.
- **Instant whole-montage preview:** Tapping the summary pill presents `MontagePreviewView`
  (`AVPlayerViewController`, PiP disabled) playing `VideoMergeEngine.makePreviewComposition`
  (`AVComposition` + `AVVideoComposition` + `AVAudioMix` trimmed to any Auto-Trim cut point so the
  scrubber matches trimmed runtime; `forwardPlaybackEndTime` set) from staged files with zero temp
  export, uninterrupted full-screen transitions, and deterministic teardown on sheet dismissal.
- **Docked bottom bar:** Non-floating footer below the list with per-merge **Auto-Trim** toggle
  (`§6`) above **Merge and Save** (2+ clips) or **Trim and Save** (eligible single clip, `§6`).
- Stages `MontageInput` and `MontageExports` in the App Group container (excluded from iCloud
  backup), cleans staged files and finishes the extension request on completion, cancel,
  swipe-down/container dismissal (even with `PHPicker` or preview presented, backed by `deinit`),
  and interrupted loads, and sweeps stale files on extension/host launch while protecting live
  session directories (`AGENTS.md §3`).
- **Rationale:** Replaces timeline editors for short clip/Live Photo batches; in-app launching
  avoids first-run friction without pre-prompting for Photo access, and context-menu mute, `+ Add`,
  and zero-export previews stay inside the extension memory ceiling (`AGENTS.md §3`).
- **Files:** `ShareExtension/` (`Info.plist`, `ShareViewController.swift`),
  `Montage/ContentView.swift`, `Shared/` (`ShareExtensionView.swift`,
  `ClipListCollectionView.swift`, `VideoLibraryPickerView.swift`, `MontagePreviewView.swift`,
  `ShareExtensionViewModel.swift`, `ClipListRowViews.swift`, `ClipPreviewViewController.swift`,
  `AppSettings.swift`, `ClipItem.swift`, `VideoMergeEngine.swift`, `MediaCompatibility.swift`,
  `UICompatibility.swift`), `ios-shared` (`UICompatibility`), `MontageTests/`
  (`CompatibilityLayerTests.swift`, `MergeConfigurationAndClipTests.swift`,
  `ShareExtensionViewModelTests.swift`, `VideoMergeEngineTests.swift`), `MontageUITests/`
  (`HostAppUITests.swift`, `PhotosShareSheetUITests.swift`).

### 2. Mixed Orientation Normalization, Slo-Mo Ramps, HDR/SDR Color Fidelity, Loud-Outlier Audio Leveling, & Passthrough Fast Path

- Reads `preferredTransform`, `naturalSize`, and format descriptions per `AVAsset`; locks
  `renderSize` to Clip 1's oriented dimensions, aspect-fits remaining clips without crop/rotation,
  raises frame rate up to `60` fps for HFR sources, and anchors `AVVideoComposition` instructions to
  inserted track ends while extending the last instruction through `composition.duration`.
- **Slo-Mo speed-ramp preservation:** Resolves unbaked PhotoKit `.videoHighFrameRate`
  `AVComposition` segments (`TimeScaledSegment`)—including unbaked HFR files shared without a
  `PHPicker` ID whose raw capture length is shorter than slowed `PHAsset.duration`—and applies
  segment-by-segment `scaleTimeRange` across video and audio tracks to preserve 1x -> slow-mo -> 1x
  ramps and audio sync. When Photo Library access is first granted at Save time, newly unlocked
  Slo-Mo durations reconcile into `ShareClipListState` before export so newly triggered Auto-Trim
  warnings or single-clip boundary notices surface instead of exporting unpreviewed cuts.
- **Mixed HDR/SDR color management:** `VideoColorProfile` classifies `HLG` / `PQ` HDR vs. `SDR` from
  `CMFormatDescription` transfer extensions, blocking mismatched HDR+SDR passthrough splices.
  Re-encodes with any HDR clip export Rec. 2020 HLG via `AVAssetExportPresetHEVCHighestQuality`
  (`perFrameHDRDisplayMetadataPolicy = .propagate` on iOS 17+) and tone-map to Rec. 709 SDR
  (`.sdrBT709`) on 8-bit H.264 fallbacks (`AGENTS.md §3`).
- **Automatic loud-outlier audio leveling (always on):** Streams mono 16 kHz Float32 PCM in 16 KB
  chunks to measure gated 400 ms RMS loudness over the kept Auto-Trim ranges of active unmuted
  clips. Leaves batches within `<= 6.0` dB at `1.0` unity gain (preserving passthrough); when spread
  exceeds `> 6.0` dB, attenuates clips `> 3.0` dB above the lower-median baseline by at most
  `-6.0` dB via `AVAudioMix` (with 15 ms boundary micro-ramps).
- **Passthrough fast path:** Requires matching dimensions, `preferredTransform`, video codec, color
  profile (`SDR` or homogeneous `HDR`), and audio presence/codec with `TransitionStyle.none`, no
  Slo-Mo scaling, no outlier attenuation, and no Auto-Trim cut; preserves track transform and falls
  back to normalized re-encode presets (`AGENTS.md §3`).
- **Mismatch warning:** `ClipOrientationAudit` compares clips against Clip 1 (`portrait`,
  `landscape`, `square`), showing a non-blocking **Incompatible Orientations** banner and row
  highlights (amber tint, orange thumbnail border, warning label) that update live on
  reorder/removal and stack with Auto-Trim banners without disabling Save.
- **Self-sizing reliability:** `ClipListCollectionViewController` uses
  `UICollectionView.selfSizingInvalidation = .enabledIncludingConstraints` (iOS 16+; layout
  invalidation on iOS 15), limits `reconfigureItems` to changed rows, and uses `.required` vertical
  priorities on `ClipRowContentView`.
- **Rationale:** Camera rolls mix orientations, HDR/SDR, Slo-Mo, and volume spikes (where a single
  quiet clip must not muffle normal speech), while same-session clips need no re-encode; engaging
  normalization strictly on demand keeps homogeneous merges instant and lossless.
- **Files:** `Shared/` (`VideoMergeEngine.swift`, `MediaCompatibility.swift`, `ClipItem.swift`,
  `ClipListRowViews.swift`, `ShareExtensionView.swift`, `ClipListCollectionView.swift`),
  `ios-shared` (`UICompatibility`), `MontageTests/` (`CompatibilityLayerTests.swift`,
  `MergeConfigurationAndClipTests.swift`, `VideoMergeEngineTests.swift`).

### 3. Configurable Clip Transitions (Host App Setting)

- Host `Picker`: `None` [Default], `Cross Dissolve`, `Dip to Black`, `Slide` (`0.5`s fixed duration
  on A/B `AVMutableCompositionTrack` lanes with audio crossfades; holds incoming layers at full
  opacity beneath `Cross Dissolve` fade-outs when covered by the outgoing frame to prevent dark
  dips).
- **Rationale:** Optional polish without a duration knob, defaulting to instant cuts for speed.
- **Files:** `Shared/` (`AppSettings.swift`, `VideoMergeEngine.swift`),
  `MontageTests/VideoMergeEngineTests.swift`.

### 4. Automatic Date and Location Preservation (Always On)

- Copies Clip 1's `creationDate` and `location` onto `PHAssetCreationRequest` (matching `PHAsset`s
  via ±30s timestamp windows plus a duration-scoped filename/dimension fallback that strips only
  audiovisual extensions, rejects conflicting filenames, and limits claimed-asset reuse to verified
  duplicates—covering dotted `suggestedName` stems like `trim.<UUID>`, Limited Access siblings,
  Photos-adjusted dates, mixed timestamp/untimestamped batches, shared + `PHPicker` duplicates, and
  save-time permission grants/retries); stated in the **Settings** footer rather than toggled.
- **Rationale:** Merging days later would otherwise stamp "today" and drop GPS; Photos natively
  supports stripping/editing metadata afterward.
- **Files:** `Shared/` (`ClipItem.swift`, `VideoMergeEngine.swift`), `Montage/ContentView.swift`,
  `MontageTests/VideoMergeEngineTests.swift`.

### 5. Post-Merge Source Clip Cleanup with Favorites & Album Protection (Host App Setting — Default: OFF)

- Calls `PHAssetChangeRequest.deleteAssets(_:)` for resolved source clips that contributed media to
  the output *only after* verifying the saved montage (including right after save-time permission
  grants, while excluding trailing clips completely cut out by Auto-Trim and unresolvable Limited
  Access `PHPicker` IDs).
- **Favorites & album protection:** `SystemPhotoLibraryController.deleteSourceAssets` and
  `VideoMergeEngine.deletableSourceAssetIdentifiers` check `asset.isFavorite` and
  `PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil)` to never
  delete favorited or user-album items (skipping the prompt when all sources are protected); noted
  in **Post-Merge Source Cleanup** subtext.
- **Rationale:** Tidies camera rolls opt-in without risking curated favorites or album items.
- **Files:** `Montage/ContentView.swift`, `Shared/` (`AppSettings.swift`,
  `ShareExtensionViewModel.swift`, `VideoMergeEngine.swift`), `MontageTests/`
  (`HostAppPresentationTests.swift`, `ShareExtensionViewModelTests.swift`,
  `VideoMergeEngineTests.swift`).

### 6. Auto-Trim to Fixed Intervals (Host App Setting — Default: OFF)

- Opt-in host toggle trimming merged outputs (and eligible single clips) to the nearest completed
  interval (`5 seconds`, `15 seconds`, `30 seconds` [Default], using `autoTrimTolerance` at
  boundaries and shared 600 Hz transition quantization across UI and `VideoMergeEngine`) with a 0.3s
  audio fade-out (truncating/replacing overlapping transition crossfades); clips `< 1` interval are
  untouched.
- **Row badges (`ClipTrimImpact`):** Keeps original duration headline and adds a monospaced scissors
  badge (`0:XX trimmed`, `< 0:01 trimmed`, or `Removed by Auto-Trim`): gray for multi-clip cuts
  `<= 50%`, amber highlight + badge for cuts `> 50%`, `100%` removals, and single-clip trims.
- **Multi-clip warnings (`ClipTrimAudit`):** Shows a stacked amber **Heavy Auto-Trim** or
  **Clip Will Be Cut Out** banner when any clip loses `> 50%` / `100%` (accounting for transition
  overlaps), stating exact trimmed, before/after, and extra footage needed for the next interval and
  pointing to header **+ Add** or the Auto-Trim toggle.
- **Single-clip trim:** When 1 clip exceeds an interval with Auto-Trim ON (or is an unbaked HFR
  source while Photo Library access is `.notDetermined` whose potential Slo-Mo stretch reaches the
  interval), shows **Single Clip Trim** banner (once resolved, with trimmed + before/after lengths),
  amber badge, **Selected Clip** header, and **Trim and Save**; otherwise disables Save with an
  explanatory notice.
- **Per-merge toggle:** Docked footer **Auto-Trim** toggle (showing configured interval, initialized
  from host setting) overrides Auto-Trim per merge without mutating `AppSettings`.
- **Rationale:** Produces uniform clip lengths without silent tail cuts or mental math while keeping
  warning banners free of duplicate action pills.
- **Files:** `Shared/` (`AppSettings.swift`, `ClipItem.swift`, `ClipListRowViews.swift`,
  `VideoMergeEngine.swift`, `ShareExtensionViewModel.swift`, `ShareExtensionView.swift`,
  `ClipListCollectionView.swift`, `VideoLibraryPickerView.swift`), `MontageTests/`
  (`MergeConfigurationAndClipTests.swift`, `CompatibilityLayerTests.swift`,
  `ShareExtensionViewModelTests.swift`, `VideoMergeEngineTests.swift`),
  `MontageUITests/PhotosShareSheetUITests.swift`.

### 7. Host App Photo Access Status, About, and Other Apps Sections

- Defers Photo Library permission until Save. `PhotoAccessPresentation` hides **Status** for
  `.notDetermined` / `.authorized` and shows neutral guidance (+ **Open Settings** for `.limited` /
  `.denied`) otherwise.
- Host `Form` includes inline `About` (`Privacy Policy`, `Share Montage`,
  `Bugs or Feature Requests`, `Source Code` — explicit `Color.primary` titles with accent icons) and
  `Other Apps from the Developer` (`Forecash`, `Clean Dial`). `PRIVACY.md` and `PrivacyPolicyView`
  define on-device processing and temporary App Group storage/cleanup, `PHPicker` vs. save-time
  PhotoKit asset matching (including Slo-Mo/Live Photo iCloud Photos downloads and Favorite/album
  cleanup protection), MIT open-source verification, exact `FirebaseAnalyticsCore` telemetry,
  app-instance ID, and IP-derived region semantics, Google's Privacy Policy link, and GitHub Issues
  contact. `HostAppPresentationTests` enforces verbatim sync between `PrivacyPolicyView.policyText`
  and `PRIVACY.md`.
- **Rationale:** Meets App Store Guideline 5.1.1(iv) without pressuring Limited Access users;
  explicit `Color.primary` prevents SwiftUI hierarchical `.primary` from inheriting `Button` /
  `ShareLink` tint inside `Form` so rows match `NavigationLink`.
- **Files:** `Montage/` (`ContentView.swift`, `PrivacyPolicyView.swift`), `PRIVACY.md`,
  `Shared/UICompatibility.swift`, `MontageTests/HostAppPresentationTests.swift`, `ios-shared`
  (`OtherApps`, `UICompatibility`).

### 8. Automated Release Versioning & App Store Connect Submission

- Manual `workflow_dispatch` (`AGENTS.md §2`) with `patch` / `minor` / `major` / `resubmit` plus
  optional `whats_new`, `custom_version`, and `dry_run`.
- Validates ASC secrets, bumps `MARKETING_VERSION` for `Montage` and `ShareExtension`, commits if
  changed, tags `ios/vX.Y.Z`, publishes a GitHub Release, creates/updates the ASC version + What's
  New, waits for Xcode Cloud build `VALID`, attaches it, and submits for review.
- `resubmit` verifies an editable/rejected matching ASC version, recreates the GitHub Release and
  annotated tag to retrigger Xcode Cloud, resolves `REJECTED` `reviewSubmissionItem`s in
  `UNRESOLVED_ISSUES`, and resubmits under the same version.
- **Rationale:** Shares one release pipeline across Montage, Clean Dial, and ForeCash with synced
  target versions and Xcode Cloud build numbers.
- **Files:** `.github/workflows/release.yml`, `fsareshwala/ios-shared`
  (`.github/actions/ios-release/action.yml`, `.github/actions/ios-release/asc_release.py`),
  `montage.xcodeproj/project.xcproj`, `montage.xcodeproj/xcshareddata/xcodecloud/manifest.json`.

### 9. Anonymous Usage Analytics & Share Extension App Group Event Relay

- `FirebaseAnalyticsCore` only (no IDFA/AdSupport, ad SDKs, or ATT; `NSPrivacyTracking` = `false`).
- `FirebaseAnalyticsLogger` links only in `Montage`, validates `GoogleService-Info.plist` via
  `FirebaseConfigurationValidator` before `FirebaseApp.configure()`, disables `DEBUG` collection
  unless `-FIRDebugEnabled` / `-FIRAnalyticsDebugEnabled` is passed, and explicitly re-enables in
  `Release`.
- `ExtensionAnalyticsLogger` in `ShareExtension` writes atomic `<epochMillis>-<UUID>.json` files to
  `AppSettings.sharedContainerURL/MontageAnalyticsQueue` (`AppGroupAnalyticsQueue`, 500-record cap)
  and schedules `BGAppRefreshTaskRequest` (`com.sareshwala.faraaz.montage.analytics-flush`). Host
  drains on foreground launch, `scenePhase` `.active` (restoring active host `screen_view` after
  replaying extension `screen_view`s, and re-logging `host_settings` on sub-screen pop), and
  background refresh (leaving foreground-only `screen_view` files on disk without scheduling wakes
  for `screen_view`-only queues, awaiting Firebase's worker queue, and rescheduling only when
  background-flushable files remain).
- Emits 6 user properties (`pref_clip_order`, `pref_transition_style`, `pref_auto_trim`,
  `pref_trim_interval`, `pref_source_cleanup`, `photo_auth_status`) and 22 events across host
  screens/settings/direct-merge/access/About/Other Apps, merge sheet opens/origins/timings/
  dismissals, warnings (`orientation`, `heavy_trim`, `single_clip_trim`), clip curation/preview/
  Auto-Trim actions, merge starts/completions/failures (preset tiers `passthrough` /
  `highest_quality` / `1080p`, passthrough eligibility/fallback, latency, trimmed duration,
  date/location preservation booleans without timestamps/coordinates), source cleanup outcomes, and
  sanitized error categories.
- Declares unlinked interaction, coarse location, app-instance device ID, performance, and
  diagnostic analytics (`ProductInteraction`, `CoarseLocation`, `DeviceID`, `PerformanceData`,
  `OtherDiagnosticData`) plus `UserDefaults`, `FileTimestamp`, and `SystemBootTime` Required Reason
  APIs in `Shared/PrivacyInfo.xcprivacy` (mirrored in `PRIVACY.md`, `PrivacyPolicyView`,
  `README.md`).
- **Rationale:** Captures Share Extension funnels and passthrough rates missed by App Store Connect
  while keeping Firebase out of `ShareExtension.appex` for one `app_instance_id`, zero extension RAM
  overhead (`AGENTS.md §3`), and no lost events before `completeRequest` / `cancelRequest`.
- **Files:** `Shared/` (`AnalyticsService.swift`, `AppSettings.swift`,
  `ShareExtensionViewModel.swift`, `VideoMergeEngine.swift`, `PrivacyInfo.xcprivacy`), `Montage/`
  (`FirebaseAnalyticsService.swift`, `MontageApp.swift`, `Info.plist`, `ContentView.swift`,
  `PrivacyPolicyView.swift`), `GoogleService-Info.plist`, `PRIVACY.md`, `README.md`,
  `montage.xcodeproj/project.xcproj`, `MontageTests/` (`AnalyticsTests.swift`,
  `HostAppPresentationTests.swift`, `ShareExtensionConfigurationTests.swift`).

### 10. Default Clip Order (Host App Setting — Default: `Selection Order`)

- Host `Picker`: `Selection Order` [Default] or `Chronological`.
- `Chronological` (`ClipOrder.sorted(_:)`) stably sorts initially loaded clips oldest-to-newest by
  `creationDate` (tie-breaking by selection index; untimestamped clips appended in relative order),
  while mid-session **+ Add** picks append at the end to preserve manual reordering.
- **Rationale:** Photos delivers `NSItemProvider` items in tap order (often reverse-chronological
  when scrolling up); opt-in sorting fixes camera-roll order without surprising default tap order.
- **Files:** `Montage/ContentView.swift`, `Shared/` (`AppSettings.swift`,
  `ShareExtensionViewModel.swift`, `AnalyticsService.swift`), `MontageTests/`
  (`AppSettingsTests.swift`, `AnalyticsTests.swift`, `ShareExtensionViewModelTests.swift`),
  `MontageUITests/HostAppUITests.swift`.
