# Montage — Feature Ledger & Provenance

Tracks every implemented feature in **Montage** (`com.sareshwala.faraaz.montage`), defaults,
rationale, and files. Keep synchronized with code changes (`AGENTS.md §4`).

---

## Implemented Features (v1.0 Baseline)

### 1. Share Sheet and In-App Clip Ordering, Removal, Mute, Add, Preview, and Merging (`com.sareshwala.faraaz.montage.share` & `Montage`)

- Loaded in the Share Extension via `NSExtensionPrincipalClass` (`ShareViewController`,
  `AGENTS.md §3`) and also presented directly inside the host app via **Select Videos to Merge** in
  `ContentView` (**How It Works** section -> `VideoLibraryPickerView` -> `ShareExtensionView`,
  `origin = host_app`); coordinated by `ShareExtensionViewModel` with token-guarded progress
  callbacks so late export updates cannot overwrite completion/cancellation, refreshes `AppSettings`
  on foreground return (preserving any per-merge Auto-Trim override) so the summary pill, warnings,
  and save action always match the configuration that will export, locks clip mutations
  and save actions while the video picker, montage preview, clip-addition task, or merge/completion
  phase is active, and blocks interactive pull-to-dismiss while merging/saving.
- Accepts 1–30 videos and **Live Photos** from Photos (`NSExtensionActivationSupportsMovieWithMaxCount`
  and `NSExtensionActivationSupportsImageWithMaxCount` = `30` in `ShareExtension/Info.plist`, and
  `PHPickerFilter.any(of: [.videos, .livePhotos])` in `VideoLibraryPickerView`, enforcing the
  combined 30-clip cap after filtering supported media providers so mixed video + Live Photo Share
  Sheet selections never stage more than 30 clips and skipped static photos never consume clip
  capacity). Extracts paired `.mov` resources (`.fullSizePairedVideo` / `.pairedVideo`) from
  `PHLivePhoto` items while skipping flat static photos.
- Displays an inset-grouped `UICollectionView` under **Video Clips** (no section footer; switches to
  **Selected Clip** with drag handles hidden for 1 clip) with always-visible trailing drag handles
  (`UICellAccessory.reorder(displayed: .always)` for 2+ clips), a trailing **+ Add** header button
  (`44x44pt` `MinimumHitAreaButton` whenever below the 30-clip cap, plus an inline **Add Video**
  pill on single-clip minimum-count notices), thumbnails, durations, and a tappable live summary
  preview pill (`▶ N clips · 0:XX`).
- **Swipe-left removal:** Partial swipe + **Remove**, full-swipe removal, and VoiceOver **Remove**
  custom action. Deletes the clip's staged input file immediately, recalculates orientation/trim
  highlights live (`§2`, `§6`), and shows **No Clips Remaining** + **Close** when empty.
- **Press-and-hold preview & Per-Clip Mute:** `UIContextMenuConfiguration` + lightweight looping
  `ClipPreviewViewController` (`AVQueuePlayer` + `AVPlayerLooper` + `AVPlayerLayer`, 1s forward
  buffer, preserving unbaked Slo-Mo speed ramps when present, immediate teardown on dismissal)
  zooming from the thumbnail with instant poster frame, aspect-matched dimensions, **Mute Clip** /
  **Unmute Clip** action (also exposed as a VoiceOver custom action, displaying a neutral `Muted`
  row badge and omitting the clip's audio track from previews and exports), **Remove Clip** action,
  and trailing drag-handle exclusion.
- **Instant whole-montage preview:** Tapping the header summary pill presents `MontagePreviewView`
  (`AVPlayerViewController`, PiP disabled) playing `VideoMergeEngine.makePreviewComposition`
  (`AVComposition` + `AVVideoComposition` + `AVAudioMix` trimmed directly to any Auto-Trim cut point
  so the transport scrubber matches the trimmed runtime) straight from staged files with zero
  temporary export and deterministic player teardown on dismissal.
- **Docked bottom bar:** Non-floating footer strictly below the clip list containing the per-merge
  **Auto-Trim** toggle (`§6`) above **Merge and Save** (2+ clips) or **Trim and Save** (eligible
  single clip, `§6`).
- Cleans up staged input files and terminates the extension request on completion, explicit cancel,
  interactive swipe-down dismissal (including container dismissal while the `PHPicker` or preview
  sheet is presented, backed by `deinit` cleanup), and interrupted clip loads, stages both
  `MontageInput` and `MontageExports` inside the shared App Group container (excluded from iCloud
  backup), and sweeps stale staging/export files on extension load and host launch while protecting
  live in-process session directories (`AGENTS.md §3`).
- **Rationale:** Replaces multi-step iMovie timelines for short clips and mixed video/Live Photo
  moments. Direct host-app selection removes first-launch friction without pre-prompting for Photo
  Library access; always-available `+ Add`, per-clip mute in the context menu, and zero-export
  summary-pill montage previews add high-leverage utility with zero permanent editing clutter while
  staying well inside the ~120 MB extension limit.
- **Files:** `ShareExtension/Info.plist`, `ShareExtension/ShareViewController.swift`,
  `Montage/ContentView.swift`, `Shared/ShareExtensionView.swift`,
  `Shared/ClipListCollectionView.swift`, `Shared/VideoLibraryPickerView.swift`,
  `Shared/MontagePreviewView.swift`, `Shared/ShareExtensionViewModel.swift`,
  `Shared/ClipListRowViews.swift`, `Shared/ClipPreviewViewController.swift`, `Shared/AppSettings.swift`,
  `Shared/ClipItem.swift`, `Shared/VideoMergeEngine.swift`, `Shared/MediaCompatibility.swift`,
  `Shared/UICompatibility.swift`, `ios-shared` (`UICompatibility`),
  `MontageTests/CompatibilityLayerTests.swift`, `MontageTests/MergeConfigurationAndClipTests.swift`,
  `MontageTests/ShareExtensionViewModelTests.swift`, `MontageTests/VideoMergeEngineTests.swift`,
  `MontageUITests/HostAppUITests.swift`, `MontageUITests/PhotosShareSheetUITests.swift`.

### 2. Mixed Orientation Normalization, Slo-Mo Ramps, HDR/SDR Color Fidelity, Loud-Outlier Audio Leveling, & Passthrough Fast Path

- Reads `preferredTransform`, `naturalSize`, and track format descriptions from each `AVAsset`;
  locks composition `renderSize` to Clip 1's oriented dimensions, aspect-fits subsequent clips
  without cropping or rotation, upgrades composition frame rate up to `60` fps when high-frame-rate
  sources are present, and anchors `AVVideoComposition` instruction boundaries to actual inserted
  track ends while extending the final instruction through `composition.duration` so mixed
  video/audio timescale rounding never leaves an uninstructed tail.
- **Slo-Mo speed-ramp preservation:** Resolves PhotoKit `.videoHighFrameRate` `AVComposition`
  time-scaled segments (`TimeScaledSegment`) when unbaked (including unbaked high-frame-rate files
  shared without a `PHPicker` identifier whose raw capture length is shorter than PhotoKit's slowed
  `PHAsset.duration`) and applies segment-by-segment `scaleTimeRange` across video and audio tracks
  so 1x -> slow-motion -> 1x speed ramps and audio sync remain intact.
- **Mixed HDR/SDR color management:** `VideoColorProfile` classifies `HLG` / `PQ` HDR vs. `SDR`
  tracks from `CMFormatDescription` transfer extensions. Prevents mismatched HDR+SDR raw passthrough
  splices; when any clip is HDR and re-encoding is required, exports Rec. 2020 HLG via
  `AVAssetExportPresetHEVCHighestQuality` (`perFrameHDRDisplayMetadataPolicy = .propagate` on
  iOS 17+) and falls back to dynamically tone-mapped Rec. 709 SDR (`.sdrBT709`) on 8-bit H.264
  presets (`AVAssetExportPresetHighestQuality` -> `AVAssetExportPreset1920x1080`).
- **Automatic loud-outlier audio leveling (always on, no setting):** Streams mono 16 kHz Float32
  PCM in fixed 16 KB chunks to measure gated 400 ms window RMS loudness across the kept timeline
  ranges of active unmuted clips (ignoring clips and tails cut off by Auto-Trim). Leaves clips
  within `<= 6.0` dB untouched (`1.0` unity gain, preserving lossless passthrough); when active
  clips diverge by `> 6.0` dB, attenuates clips `> 3.0` dB above the lower-median baseline by at
  most `-6.0` dB via `AVAudioMix` (with 15 ms boundary micro-ramps) so sudden loud clips are tamed
  without letting a single quiet whisper clip muffle normal speech.
- **Passthrough fast path:** When all clips match dimensions, `preferredTransform`, video codec,
  color profile (`SDR` or homogeneous `HDR`), and effective audio presence/codec with
  `TransitionStyle.none`, no Slo-Mo time-scaling, no loud-outlier attenuation, and no Auto-Trim
  cut, preserves source track transform and attempts passthrough before falling back to normalized
  `AVVideoComposition` re-encode presets (`AGENTS.md §3`).
- **Mismatch warning:** `ClipOrientationAudit` compares all clips to Clip 1 (`portrait`,
  `landscape`, `square`). Mismatches trigger a non-blocking **Incompatible Orientations** banner,
  show Clip 1's reference orientation, and highlight mismatched rows (amber tint, orange thumbnail
  border, warning label); updates live on reorder/removal and stacks with Auto-Trim banners while
  keeping **Merge and Save** enabled.
- **Self-sizing reliability:** `ClipListCollectionViewController` uses
  `UICollectionView.selfSizingInvalidation = .enabledIncludingConstraints` (iOS 16+; layout
  invalidation on iOS 15), scopes `reconfigureItems` to rows whose display state changed, and sets
  `.required` vertical priorities on `ClipRowContentView` so stacked badges re-measure immediately.
- **Rationale:** Mixed portrait/landscape, HDR/SDR, Slo-Mo, and outlier-volume clips occur
  constantly in parent camera rolls, while homogeneous same-session clips need no re-encode.
  Engaging re-encode color/time/audio normalization strictly when needed preserves near-instant
  lossless passthrough for normal clip batches while preventing black-bar surprises, washed-out HDR
  highlights, flattened Slo-Mo ramps, and jarring volume spikes.
- **Files:** `Shared/VideoMergeEngine.swift`, `Shared/MediaCompatibility.swift`,
  `Shared/ClipItem.swift`, `Shared/ClipListRowViews.swift`, `Shared/ShareExtensionView.swift`,
  `Shared/ClipListCollectionView.swift`, `ios-shared` (`UICompatibility`),
  `MontageTests/CompatibilityLayerTests.swift`, `MontageTests/MergeConfigurationAndClipTests.swift`,
  `MontageTests/VideoMergeEngineTests.swift`.

### 3. Configurable Clip Transitions (Host App Setting)

- Host-app `Picker` for transition style (`None` [Default], `Cross Dissolve`, `Dip to Black`,
  `Slide`) with fixed `0.5`s duration using A/B `AVMutableCompositionTrack` lanes and audio
  crossfades (holding full-opacity incoming layers beneath `Cross Dissolve` fade-outs when covered
  by the outgoing frame so dissolves do not dip toward black).
- **Rationale:** Adds optional polish without a duration knob, defaulting to instant cuts for speed.
- **Files:** `Shared/AppSettings.swift`, `Shared/VideoMergeEngine.swift`,
  `MontageTests/VideoMergeEngineTests.swift`.

### 4. Automatic Date and Location Preservation (Always On)

- Always copies Clip 1's `creationDate` and `location` onto the saved `PHAssetCreationRequest`
  (resolving `PHAsset` metadata via per-clip timestamp windows plus a duration-scoped filename/size
  fallback that strips only recognized audiovisual extensions, rejects conflicting non-empty
  filenames, and restricts claimed-asset reuse to verified duplicate selections so dotted
  `suggestedName` stems like Photos `trim.<UUID>` clips, Limited Photo Access sibling clips,
  Photos-adjusted dates, mixed timestamp/untimestamped batches, duplicate shared + `PHPicker`
  clips, and save-time permission grants or retries all preserve accurate library metadata); noted
  in the host app's **Settings** section footer rather than toggled.
- **Rationale:** Merging clips days later would otherwise stamp "today" and drop GPS, breaking
  Photos chronology; iOS Photos already supports stripping/editing metadata if needed.
- **Files:** `Shared/ClipItem.swift`, `Shared/VideoMergeEngine.swift`, `Montage/ContentView.swift`,
  `MontageTests/VideoMergeEngineTests.swift`.

### 5. Post-Merge Source Clip Cleanup with Favorites & Album Protection (Host App Setting — Default: OFF)

- Prompts via `PHAssetChangeRequest.deleteAssets(_:)` to delete PhotoKit-resolved source clips that
  contributed media to the saved output *only after* the saved montage is verified (including on the
  first merge immediately after granting Photo Library access at save time, while omitting trailing
  clips completely cut out by Auto-Trim and inaccessible Limited Access `PHPicker` asset identifiers
  that PhotoKit cannot resolve or delete).
- **Favorites & album protection:** `SystemPhotoLibraryController.deleteSourceAssets` and
  `VideoMergeEngine.deletableSourceAssetIdentifiers` inspect `asset.isFavorite` and
  `PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil)` so
  favorited items and items saved in user albums are **never** deleted (skipping the PhotoKit
  deletion prompt completely when all resolved source items are protected); explicitly explained in
  the host app's **Post-Merge Source Cleanup** subtext.
- **Rationale:** Keeps the library tidy after merging while defaulting OFF and strictly protecting
  curated favorites and album items from accidental removal.
- **Files:** `Montage/ContentView.swift`, `Shared/AppSettings.swift`,
  `Shared/ShareExtensionViewModel.swift`, `Shared/VideoMergeEngine.swift`,
  `MontageTests/HostAppPresentationTests.swift`, `MontageTests/ShareExtensionViewModelTests.swift`,
  `MontageTests/VideoMergeEngineTests.swift`.

### 6. Auto-Trim to Fixed Intervals (Host App Setting — Default: OFF)

- Opt-in host-app toggle with inline helper text. Trims merged outputs (and eligible single clips)
  to the nearest completed interval (`5 seconds`, `15 seconds`, or `30 seconds` [Default], honoring
  `autoTrimTolerance` around interval boundaries and sharing exact 600 Hz transition quantization
  between the Share Sheet UI and `VideoMergeEngine`) with a 0.3s audio fade-out (truncating or
  replacing any overlapping transition crossfades so audio ramps remain continuous and
  non-overlapping); clips shorter than one interval are untouched.
- **Row badges (`ClipTrimImpact`):** Affected rows keep their original duration headline and show a
  monospaced-digit scissors badge (`0:XX trimmed`, `< 0:01 trimmed`, or `Removed by Auto-Trim`):
  neutral gray for multi-clip cuts `<= 50%`, amber highlight + badge for cuts `> 50%`, `100%`
  removals, and single-clip trims.
- **Multi-clip warnings (`ClipTrimAudit`):** Accounting for transition overlaps, shows a stacked
  amber **Heavy Auto-Trim** or **Clip Will Be Cut Out** banner when any clip loses `> 50%` (or
  `100%`), reporting exact trimmed duration, before/after output durations, and extra footage needed
  for the next interval alongside a prompt to add clips (via the **Video Clips** header **+ Add**
  button) or turn off Auto-Trim below.
- **Single-clip trim:** When 1 clip exceeds an interval with Auto-Trim ON, shows an amber **Single
  Clip Trim** banner (exact trimmed duration + before/after lengths when different), amber row
  badge, **Selected Clip** header, and **Trim and Save**. Otherwise the save button stays disabled
  with an explanatory notice.
- **Per-merge toggle:** Docked bottom bar always shows an **Auto-Trim** toggle (with configured
  interval, initialized from host setting) above Save so users can disable or opt into Auto-Trim for
  any merge without mutating `AppSettings`.
- **Rationale:** Keeps library videos uniform length without silent destructive tail cuts. Showing
  exact trimmed durations eliminates mental math; docking an always-available per-merge toggle and a
  header **+ Add** button lets users override Auto-Trim or append footage on any merge while keeping
  heavy-trim warning banners free of duplicate action pills.
- **Files:** `Shared/AppSettings.swift`, `Shared/ClipItem.swift`, `Shared/ClipListRowViews.swift`,
  `Shared/VideoMergeEngine.swift`, `Shared/ShareExtensionViewModel.swift`,
  `Shared/ShareExtensionView.swift`, `Shared/ClipListCollectionView.swift`,
  `Shared/VideoLibraryPickerView.swift`, `MontageTests/MergeConfigurationAndClipTests.swift`,
  `MontageTests/CompatibilityLayerTests.swift`, `MontageTests/ShareExtensionViewModelTests.swift`,
  `MontageTests/VideoMergeEngineTests.swift`, `MontageUITests/PhotosShareSheetUITests.swift`.

### 7. Host App Photo Access Status, About, and Other Apps Sections

- No pre-prompt for Photo Library access before saving. `PhotoAccessPresentation` hides **Status**
  for `.notDetermined` / `.authorized` and shows neutral info (+ **Open Settings** for `.limited` /
  `.denied`) when limited, denied, or restricted.
- Host `Form` shows inline `About` (`Privacy Policy`, `Share Montage`, `Bugs or Feature Requests`,
  `Source Code` — all `Color.primary` titles with accent icons) and `Other Apps from the Developer`
  (`Forecash`, `Clean Dial`) below `Settings`. `HostAppPresentationTests` enforces verbatim sync
  between `PrivacyPolicyView.policyText` and `PRIVACY.md`.
- **Rationale:** Satisfies App Store Review Guideline 5.1.1(iv) by deferring Photo access to save
  time without pressuring Limited Access users. Inline About/Other Apps mirror sibling apps without
  extra modal sheets; explicit `Color.primary` avoids SwiftUI hierarchical `.primary` inheriting
  `Button`/`ShareLink` tint inside `Form` so all rows match `NavigationLink`.
- **Files:** `Montage/ContentView.swift`, `Montage/PrivacyPolicyView.swift`, `PRIVACY.md`,
  `Shared/UICompatibility.swift`, `MontageTests/HostAppPresentationTests.swift`, `ios-shared`
  (`OtherApps`, `UICompatibility`).

### 8. Automated Release Versioning & App Store Connect Submission

- Manual `workflow_dispatch` on default branch (`AGENTS.md §2`) with inputs `patch` / `minor` /
  `major` / `resubmit` plus optional `whats_new`, `custom_version`, and `dry_run`.
- Validates ASC secrets (`AGENTS.md §2`), bumps `MARKETING_VERSION` for `Montage` and
  `ShareExtension` in `montage.xcodeproj/project.xcproj`, commits if changed, tags `ios/vX.Y.Z`,
  publishes a GitHub Release, creates/updates the ASC version + What's New notes, polls until Xcode
  Cloud build reaches `VALID`, attaches it, and submits for review.
- `resubmit` verifies an editable/rejected ASC version matching the current version, deletes/recreates
  the GitHub Release and remote annotated tag to retrigger Xcode Cloud, resolves any `REJECTED`
  `reviewSubmissionItem` in `UNRESOLVED_ISSUES`, and resubmits under the same version.
- **Rationale:** Keeps one shared release pipeline across Montage, Clean Dial, and ForeCash with
  synced host/extension versions, exact shipped-version tags, and native Xcode Cloud build numbers.
- **Files:** `.github/workflows/release.yml`, `fsareshwala/ios-shared`
  (`.github/actions/ios-release/action.yml`, `.github/actions/ios-release/asc_release.py`),
  `montage.xcodeproj/project.xcproj`, `montage.xcodeproj/xcshareddata/xcodecloud/manifest.json`.

### 9. Anonymous Usage Analytics & Share Extension App Group Event Relay

- Integrates `FirebaseAnalyticsCore` (no IDFA/AdSupport or ad-conversion SDKs; no ATT prompt;
  `NSPrivacyTracking` is `false`).
- `FirebaseAnalyticsLogger` links only in `Montage`, validates `GoogleService-Info.plist` via
  `FirebaseConfigurationValidator` before `FirebaseApp.configure()`, disables collection in
  `DEBUG` unless `-FIRDebugEnabled` or `-FIRAnalyticsDebugEnabled` is passed, and explicitly
  re-enables collection in `Release` so persisted `DEBUG` state cannot mute production installs.
- `ExtensionAnalyticsLogger` in `ShareExtension` writes atomic `<epochMillis>-<UUID>.json` files to
  `AppSettings.sharedContainerURL/MontageAnalyticsQueue` (`AppGroupAnalyticsQueue`, 500-record cap)
  and schedules `BGAppRefreshTaskRequest` (`com.sareshwala.faraaz.montage.analytics-flush`). Host
  app drains spooled files on launch, `scenePhase` `.active` (restoring the active host
  `screen_view` after replaying any spooled extension `screen_view`, and re-logging `host_settings`
  when returning from pushed sub-screens), and background refresh (deferring foreground-only
  `screen_view` files on disk without scheduling background wakes for `screen_view`-only queues),
  awaits Firebase's serial worker queue before completing non-empty background flushes, and
  reschedules background refreshes only when background-flushable records remain.
- Emits 6 user properties (`pref_clip_order`, `pref_transition_style`, `pref_auto_trim`,
  `pref_trim_interval`, `pref_source_cleanup`, `photo_auth_status`) and 22 custom events covering
  host screens/settings/direct-merge launches/access/About/Other Apps, Share Sheet and in-app merge
  opens/origins/timings/dismissals, warnings (`orientation`, `heavy_trim`, `single_clip_trim`),
  reorder/remove/mute/preview/add-video/per-merge Auto-Trim actions, merge starts/completions/
  failures (preset tier `passthrough` / `highest_quality` / `1080p`, passthrough eligibility,
  fallback, latency, trimmed duration, date/location preservation booleans without
  timestamps/coordinates), source cleanup outcomes, and sanitized error categories.
- Declares unlinked product interaction, coarse location, and app-instance device ID analytics
  (plus `UserDefaults`, `FileTimestamp`, and `SystemBootTime` Required Reason APIs) in
  `Shared/PrivacyInfo.xcprivacy`, alongside `PRIVACY.md`, `PrivacyPolicyView`, and `README.md`.
- **Rationale:** App Store Connect misses Share Extension funnels and passthrough vs. re-encode
  rates. Keeping Firebase out of `ShareExtension.appex` preserves one unified `app_instance_id`,
  adds zero extension memory overhead (`AGENTS.md §3`), and prevents losing events logged right
  before `completeRequest` / `cancelRequest`.
- **Files:** `Shared/AnalyticsService.swift`, `Montage/FirebaseAnalyticsService.swift`,
  `Montage/MontageApp.swift`, `Montage/Info.plist`, `Montage/ContentView.swift`,
  `Montage/PrivacyPolicyView.swift`, `Shared/AppSettings.swift`,
  `Shared/ShareExtensionViewModel.swift`, `Shared/VideoMergeEngine.swift`,
  `Shared/PrivacyInfo.xcprivacy`, `GoogleService-Info.plist`, `PRIVACY.md`, `README.md`,
  `montage.xcodeproj/project.xcproj`, `MontageTests/AnalyticsTests.swift`,
  `MontageTests/HostAppPresentationTests.swift`,
  `MontageTests/ShareExtensionConfigurationTests.swift`.

### 10. Default Clip Order (Host App Setting — Default: `Selection Order`)

- Host-app `Picker` for initial clip ordering (`Selection Order` [Default], `Chronological`).
- When set to `Chronological`, `ClipOrder.sorted(_:)` stably orders initially loaded clips from
  oldest to newest by `creationDate` (breaking equal-timestamp ties by original selection position
  and placing any untimestamped clips afterward in relative selection order), while mid-session
  **+ Add** picks still append to the end so manual drag-reordering is never scrambled.
- **Rationale:** Apple Photos hands `NSItemProvider` items to extensions in tap order, which is
  often reverse-chronological when scrolling up a camera roll; keeping `Selection Order` as the
  default preserves predictable manual tap ordering while giving users one-time opt-in automatic
  chronological sorting.
- **Files:** `Montage/ContentView.swift`, `Shared/AppSettings.swift`,
  `Shared/ShareExtensionViewModel.swift`, `Shared/AnalyticsService.swift`,
  `MontageTests/AppSettingsTests.swift`, `MontageTests/AnalyticsTests.swift`,
  `MontageTests/ShareExtensionViewModelTests.swift`, `MontageUITests/HostAppUITests.swift`.
