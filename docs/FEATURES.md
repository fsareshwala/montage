# Montage — Feature Ledger & Provenance

Repo-root-relative feature specs, defaults, rationale, and file maps (`AGENTS.md §2–§4`).

## Implemented Features

### 1. Share Sheet and In-App Clip Ordering, Removal, Mute, Add, Preview, and Merging

- Runs as the Photos Share Extension (`AGENTS.md §3`) and in-app via **Select Videos to Merge**
  (**How It Works** -> `VideoLibraryPickerView` -> `ShareExtensionView`, `origin = host_app`).
  `ShareExtensionViewModel` token-guards progress callbacks, reloads `AppSettings` and resolves
  newly authorized PhotoKit / Slo-Mo metadata on foreground return (preserving active preset—or
  resetting to `None` if deleted—and per-merge **Merge Options** overrides while clearing stale
  photo-access-denied banners), gates mutations/Save during picker, audio-import, highlight-analysis
  (`isAnalyzingHighlights`, suppressing single-clip notices until scored), preview, clip-add, or
  merge/completion phases, blocks pull-to-dismiss while merging/saving, and auto-dismisses `1.1s`
  after **Saved to Photos**.
- Accepts 1–30 videos, **Live Photos**, and **static photos** (`§11`;
  `NSExtensionActivationSupportsMovieWithMaxCount` /
  `NSExtensionActivationSupportsImageWithMaxCount` = `30`;
  `PHPickerFilter.any(of: [.videos, .livePhotos, .images])`), extracting `PHLivePhoto` paired `.mov`
  resources (`.fullSizePairedVideo` / `.pairedVideo`, with authorized `PHAsset` fallback), turning
  static images into `4.0`-second Ken Burns slides (`§11`), and enforcing the 30-clip cap
  post-filter.
- Inset-grouped `UICollectionView` under **Video Clips** (no list footer; **Selected Clip** without
  drag handles for 1 clip) with `UICellAccessory.reorder(displayed: .always)` (2+ clips), trailing
  `+ Add` header button (`44x44pt` `MinimumHitAreaButton` under 30 clips, plus inline **Add Video**
  pill on single-clip notices), thumbnails, durations, capture-time subtitles, tappable summary pill
  (`▶ N clips · 0:XX`), and a docked non-floating footer pairing **Merge Options**
  (`slider.horizontal.3` `Menu` with numeric active badge: **Highlight Mode**, **Background Music**,
  **Date and Location Stamps**, per-merge **Auto-Trim**) beside **Merge and Save** (2+ clips) or
  **Trim and Save** (1 clip via Auto-Trim `§6`, manual trim, or video Highlight Mode `§11`), with a
  **Preset** row above `[Merge Options] + [Save]` only when `!savedPresets.isEmpty`.
- **Removal:** Partial-swipe **Remove**, full-swipe, context-menu **Remove Clip**, or VoiceOver
  **Remove** deletes the staged file immediately, updates `§2`/`§6` warnings live, and shows
  **No Clips Remaining** (**No Videos Found** on empty load) + **Close** when empty.
- **Context-menu preview, trim, & mute:** `UIContextMenuConfiguration` (excluding drag handles)
  zooms from the thumbnail into a `.dark`-trait poster + aspect-matched looping
  `ClipPreviewViewController` (`AVQueuePlayer` + `AVPlayerLooper` + `AVPlayerLayer`, `1.0s` buffer,
  unbaked Slo-Mo ramps `§2`, Ken Burns photo motion `§11`, loop-scoped to active manual or Highlight
  Mode trim, immediate teardown on dismiss), with **Trim Clip…** (`ClipTrimView` sheet: dual-handle
  scrubber on shared vertical center axis and `ClipTrimTrack` coordinate space, `<= 8` `120x120`
  thumbnails, `1.0s` min kept duration, tenths readouts, VoiceOver `0.5s` steps, coalesced seeks,
  **Reset Trim**; kept duration becomes row headline with `0:XX–0:YY` scissors badge), **Reset Trim**
  (when manually trimmed), and **Mute Clip** / **Unmute Clip** (also VoiceOver; `Muted` badge, omits
  clip audio in previews/exports). Photo rows show `Photo` and omit Trim/Mute (`§11`).
- **Whole-montage preview:** Summary pill presents `.dark`-canvas `MontagePreviewView`
  (`AVPlayerViewController`, PiP disabled) playing `VideoMergeEngine.makePreviewComposition`
  (`AVComposition` + `AVVideoComposition` + `AVAudioMix` with active trims, Ken Burns, Blurred
  Background Fill or black bars, Date and Location Stamps, auto-ducked Background Music, and
  `forwardPlaybackEndTime` cut to Auto-Trim, looping to `.zero` on end)—zero temp export,
  uninterrupted full-screen transitions, teardown-before-rebuild when foreground changes alter
  `PreviewInputs` (even in full-screen, leaving unchanged returns untouched and exiting full-screen
  to **Preview Unavailable** on build errors without stale `.task` rebuilds), and deterministic
  teardown on dismiss.
- **Staging & cleanup:** Stages `MontageInput` / `MontageExports` (`AGENTS.md §3`, backup-excluded),
  grapheme-bounding stems (`<= 64` UTF-16 / `<= 120` UTF-8, below `NAME_MAX` / `PATH_MAX`),
  stripping leading stem dots, validating extensions as recognized audiovisual containers (appending
  `.mov` to `.hidden`, `2026.12.19`, or `clip.v1` while preserving `.avi` / `.ts` on fallback
  basenames and full `ClipItem.filename`), deleting staged files on completion, cancel, interrupted
  load, or host/window dismissal (`deinit`-backed), and refreshing `60s` lock-free
  `.montage-session-heartbeat` markers across processes.
- **Rationale:** In-app launching removes Share Sheet discovery friction without upfront Photo
  permission prompts; context-menu actions, `+ Add`, and zero-export previews avoid timeline clutter
  within the extension RAM ceiling (`AGENTS.md §3`).
- **Files:** `ShareExtension/` (`Info.plist`, `ShareViewController.swift`),
  `Montage/ContentView.swift`, `Shared/` (`ShareExtensionView.swift`, `ClipListCollectionView.swift`,
  `VideoLibraryPickerView.swift`, `AudioFilePickerView.swift`, `MontagePreviewView.swift`,
  `ClipTrimView.swift`, `ShareExtensionViewModel.swift`, `ClipListRowViews.swift`,
  `ClipPreviewViewController.swift`, `AppSettings.swift`, `MergePreset.swift`,
  `BackgroundMusicBed.swift`, `SmartHighlightAnalyzer.swift`, `ClipItem.swift`,
  `VideoMergeEngine.swift`, `MediaCompatibility.swift`, `UICompatibility.swift`), `ios-shared`
  (`UICompatibility`), `MontageTests/` (`CompatibilityLayerTests.swift`,
  `MergeConfigurationAndClipTests.swift`, `ShareExtensionViewModelTests.swift`,
  `VideoMergeEngineTests.swift`), `MontageUITests/` (`HostAppUITests.swift`,
  `PhotosShareSheetUITests.swift`).

### 2. Mixed Orientation Normalization, Slo-Mo Ramps, HDR/SDR Color Fidelity, Loud-Outlier Audio Leveling, & Passthrough Fast Path

- Reads `preferredTransform`, `naturalSize`, and format descriptions per `AVAsset`; locks
  `renderSize` to Clip 1's even oriented dimensions, aspect-fits later clips without crop/rotation,
  quantizes frame rate up to `60` fps (`{24, 25, 30, 50, 60}`, `600` Hz timescale) across clips in
  the active Auto-Trim window (`§6`), and extends the final `AVVideoComposition` instruction through
  `composition.duration`.
- **Blurred background fill (Host App Setting — Default: ON):** When `blurredBackgroundFillEnabled`
  is ON and any kept clip leaves letterbox/pillarbox bars on Clip 1's canvas,
  `BlurredFillVideoCompositor` renders a `<= 320px`, `0.78`-dimmed Gaussian-blurred aspect-fill
  backdrop behind the sharp foreground across cuts, transitions, `HDR` (`Rec. 2020 HLG`) / `SDR`
  (`Rec. 709`), and live previews (`AGENTS.md §3`); homogeneous merges and Auto-Trim-excluded
  mismatches bypass it, and toggling OFF renders black bars.
- **Slo-Mo speed ramps:** Resolves unbaked PhotoKit `.videoHighFrameRate` (`>= 90` fps)
  `AVComposition` segments (`TimeScaledSegment`)—including shared HFR files without a `PHPicker` ID
  whose raw capture is shorter than `PHAsset.duration`—clamps/slices segments to active video track
  and trim ranges across `ClipItem` (remapping existing manual/highlight trims into target playback
  time on unlock), and applies synced `scaleTimeRange` to video and audio. Save-time or foreground
  photo-access grants reconcile unlocked Slo-Mo durations into `ShareClipListState` before export so
  newly triggered `§6` warnings pause for review.
- **HDR/SDR color:** `VideoColorProfile` classifies `HLG` / `PQ` `HDR` vs. `SDR` via
  `CMFormatDescription` transfer extensions across kept Auto-Trim clips (`§6`); mixed HDR+SDR blocks
  passthrough, exporting Rec. 2020 HLG via `AVAssetExportPresetHEVCHighestQuality`
  (`perFrameHDRDisplayMetadataPolicy = .propagate`, `iOS 17+`) and tone-mapping to Rec. 709
  (`.sdrBT709`) on 8-bit H.264 fallbacks (`AGENTS.md §3`).
- **Loud-outlier audio leveling (always on):** Streams mono 16 kHz Float32 PCM (16 KB chunks, up to
  `60s`/clip) for gated 400 ms RMS loudness across kept unmuted clips; spreads `<= 6.0` dB stay at
  `1.0` gain, while spreads `> 6.0` dB attenuate clips `> 3.0` dB above the lower-median baseline by
  up to `-6.0` dB via `AVAudioMix` (15 ms boundary micro-ramps).
- **Date and location stamps (Host App Setting — Default: OFF, plus per-merge override `§1`):** When
  `dateAndLocationStampsEnabled` is ON, `ClipStampRenderer` overlays each clip's abbreviated capture
  date and/or reverse-geocoded place name (`ReverseGeocoderCompatibility`:
  `MKReverseGeocodingRequest` on iOS 26+, `CLGeocoder` on iOS 15–25; 128-entry `0.01°` grid cache,
  `2.5s` timeout) in a bottom-left translucent white-text pill at `1.0` pixel scale (32-entry cache,
  skipping clips with neither) through `BlurredFillVideoCompositor` while keeping black bars when
  `blurredBackgroundFillEnabled` is OFF.
- **Passthrough fast path:** Requires 2+ video clips with matching dimensions, `preferredTransform`,
  video codec, `VideoColorProfile`, and audio presence/codec alongside `TransitionStyle.none`, no
  static photos, no Slo-Mo scaling, no manual/highlight trim, no custom compositor (blurred fill,
  stamps, or Ken Burns), no Background Music, no outlier attenuation, and no Auto-Trim cut;
  preserves track transform and falls back per `AGENTS.md §3`.
- **Mismatch warning & self-sizing:** `ClipOrientationAudit` compares clips against Clip 1
  (`portrait`, `landscape`, `square`), showing a non-blocking **Incompatible Orientations** banner
  (naming blurred background vs. black bars) and amber row highlights stacking with `§6` banners.
  `ClipListCollectionViewController` enables
  `UICollectionView.selfSizingInvalidation = .enabledIncludingConstraints` (`iOS 16+`), restricts
  `reconfigureItems` to changed rows + layout invalidation, and sets `.required` vertical priorities
  on `ClipRowContentView`.
- **Rationale:** Normalizes mixed camera-roll formats on demand while keeping homogeneous merges
  lossless, and anchors loudness to the lower median so one quiet clip never muffles normal speech.
- **Files:** `Shared/` (`BlurredFillVideoCompositor.swift`, `VideoMergeEngine.swift`,
  `MediaCompatibility.swift`, `ClipItem.swift`, `ClipPreviewViewController.swift`,
  `ClipListRowViews.swift`, `ShareExtensionView.swift`, `ShareExtensionViewModel.swift`,
  `ClipListCollectionView.swift`, `AppSettings.swift`), `Montage/ContentView.swift`, `ios-shared`
  (`UICompatibility`), `MontageTests/` (`CompatibilityLayerTests.swift`,
  `MergeConfigurationAndClipTests.swift`, `ShareExtensionViewModelTests.swift`,
  `VideoMergeEngineTests.swift`, `AppSettingsTests.swift`, `HostAppPresentationTests.swift`,
  `AnalyticsTests.swift`), `MontageUITests/HostAppUITests.swift`.

### 3. Configurable Clip Transitions (Host App Setting)

- Host `Picker`: `None` [Default], `Cross Dissolve`, `Dip to Black`, `Slide` (`0.5`s fixed duration,
  capped at `0.45 * min(clipA, clipB)` and quantized at `600` Hz on A/B `AVMutableCompositionTrack`
  lanes with audio crossfades and `BlurredFillVideoCompositor` support; holds covered incoming
  layers at `1.0` opacity under `Cross Dissolve` fade-outs to prevent dark dips).
- **Rationale:** Optional polish without a duration knob, defaulting to instant cuts for speed.
- **Files:** `Montage/ContentView.swift`, `Shared/` (`AppSettings.swift`,
  `BlurredFillVideoCompositor.swift`, `VideoMergeEngine.swift`),
  `MontageTests/VideoMergeEngineTests.swift`, `MontageUITests/HostAppUITests.swift`.

### 4. Automatic Date and Location Preservation (Always On)

- Copies Clip 1's `creationDate` and `location` onto `PHAssetCreationRequest`, filesystem
  attributes, and `.mov` QuickTime metadata (`VideoMergeEngine.makeQuickTimeExportMetadata`:
  `.quickTimeMetadataCreationDate`, `.quickTimeMetadataLocationISO6709`, including Shortcuts `§11`;
  noted in **Settings** footer without a toggle). Matches `PHAsset`s via `PHPicker` IDs, ±30s date
  windows, or independent duration-scoped `.video`, `.photoLive`, and `.image`
  (`!mediaSubtypes.contains(.photoLive)`, backed by ImageIO EXIF/TIFF/GPS extraction in
  `StaticPhotoVideoExtractor`) fallback queries (`250`-item cap each) in descending confidence order
  with timestamp, duration, and aspect-ratio tie-breaking—preventing Live Photo eviction, burst
  swaps, or loose neighbor steals, rejecting conflicting names while keeping unnamed Live Photos
  eligible, and reusing claimed assets only for verified duplicates (forbidding unnamed Limited
  Access duplicates while allowing `<= 1.0`s Full Access duplicates, `trim.<UUID>` `suggestedName`
  stems, Photos-adjusted dates, mixed timestamp batches, and save-time permission grants).
- **Rationale:** Merging days later would otherwise stamp "today" and drop GPS; Photos natively
  supports editing/stripping metadata afterward.
- **Files:** `Shared/` (`ClipItem.swift`, `MediaCompatibility.swift`, `VideoMergeEngine.swift`),
  `Montage/ContentView.swift`, `MontageTests/` (`CompatibilityLayerTests.swift`,
  `VideoMergeEngineTests.swift`).

### 5. Post-Merge Source Clip Cleanup with Favorites & Album Protection (Host App Setting — Default: OFF)

- After verifying the saved montage (never in headless Shortcuts `§11`),
  `SystemPhotoLibraryController.deleteSourceAssets` and
  `VideoMergeEngine.deletableSourceAssetIdentifiers` call `PHAssetChangeRequest.deleteAssets(_:)`
  only for resolved contributing sources—excluding 100%-trimmed trailing Auto-Trim clips (`§6`),
  unresolvable Limited Access `PHPicker` IDs, `asset.isFavorite`, and
  `PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil)` items
  (skipping the prompt when all sources are protected).
- **Rationale:** Tidies camera rolls opt-in without risking curated favorites or album items.
- **Files:** `Montage/ContentView.swift`, `Shared/` (`AppSettings.swift`,
  `ShareExtensionViewModel.swift`, `VideoMergeEngine.swift`), `MontageTests/`
  (`HostAppPresentationTests.swift`, `ShareExtensionViewModelTests.swift`,
  `VideoMergeEngineTests.swift`).

### 6. Auto-Trim to Fixed Intervals (Host App Setting — Default: OFF)

- Opt-in host toggle (plus per-merge **Auto-Trim** override in **Merge Options** `§1`) trimming
  outputs to the nearest completed interval (`5 seconds`, `15 seconds`, `30 seconds` [Default], via
  `autoTrimTolerance` and shared `600` Hz transition quantization across UI and `VideoMergeEngine`)
  with a `0.3s` audio fade-out; clips `< 1` interval are untouched.
- **Row badges & warnings:** `ClipTrimImpact` adds a monospaced scissors badge (`0:XX trimmed`,
  `< 0:01 trimmed`, or `Removed by Auto-Trim`: gray for multi-clip cuts `<= 50%`, amber highlight +
  badge for `> 50%`, `100%` removals, and single-clip trims). `ClipTrimAudit` stacks an amber
  **Heavy Auto-Trim** or **Clip Will Be Cut Out** / **Clips Will Be Cut Out** banner when any clip
  loses `> 50%` / `100%`, reporting trimmed, before/after, and extra footage needed for the next
  interval while pointing to `+ Add` or **Merge Options**.
- **Single-clip trim:** Enables **Trim and Save** (**Single Clip Trim** banner) when 1 clip exceeds
  an interval with Auto-Trim ON—or is an unresolved HFR source under `.notDetermined` / newly
  granted access whose potential Slo-Mo stretch (`9.0x` max) reaches the interval (`§2`)—and
  otherwise shows an explanatory notice unless manual (`§1`) or video Highlight Mode (`§11`) trim is
  active.
- **Rationale:** Produces uniform clip lengths without silent tail cuts, mental math, or duplicate
  banner action pills.
- **Files:** `Montage/ContentView.swift`, `Shared/` (`AppSettings.swift`, `ClipItem.swift`,
  `ClipListRowViews.swift`, `VideoMergeEngine.swift`, `ShareExtensionViewModel.swift`,
  `ShareExtensionView.swift`, `ClipListCollectionView.swift`, `VideoLibraryPickerView.swift`),
  `MontageTests/` (`MergeConfigurationAndClipTests.swift`, `CompatibilityLayerTests.swift`,
  `ShareExtensionViewModelTests.swift`, `VideoMergeEngineTests.swift`),
  `MontageUITests/HostAppUITests.swift`, `MontageUITests/PhotosShareSheetUITests.swift`.

### 7. Host App Photo Access Status, Rating Prompt, About, and Other Apps Sections

- Defers Photo Library permission until Save; `PhotoAccessPresentation` hides **Status** for
  `.notDetermined` / `.authorized` and shows guidance (+ **Open Settings** for `.limited` /
  `.denied`, lock badge for `.restricted`) otherwise.
- **Milestone rating card (`RatingPromptCardView` & `RatingPromptStore` via `ios-shared`
  `AppRating`):** `ShareExtensionViewModel.startMerge` increments `completedMergeCount` in App Group
  `UserDefaults`; once `completedMergeCount >= 3` and `!isRatingPromptDismissed`, `ContentView`
  displays a dismissible card above **How It Works** (**Rate on App Store** opens
  `HostAppContent.writeReviewURL` from `DeveloperAppInfo.writeReviewURL` (`?action=write-review`),
  dismisses, and logs `.ratingPromptAction(action: .rateTapped, ...)`; **Not Now** / `xmark`
  dismisses and logs `.ratingPromptAction(action: .dismissed, ...)`).
- Host `Form` includes `About` (`Privacy Policy`, `Rate on the App Store` ->
  `HostAppContent.writeReviewURL` + dismisses `RatingPromptStore` + logs
  `.aboutActionTapped(.rateApp)`, `Share Montage` -> `HostAppContent.appStoreURL` from
  `DeveloperAppInfo.montage`, `Bugs or Feature Requests`, `Source Code` — explicit `Color.primary`
  titles with accent icons) and `Other Apps from the Developer` (`Forecash`, `Clean Dial`).
  `PrivacyPolicyView.policyText` (verbatim-synced with `PRIVACY.md` in `HostAppPresentationTests`)
  covers on-device processing, App Group staging/presets/rating flags (`§1`, `§7`, `§11`),
  `PHPicker` vs. save-time PhotoKit matching & `§5` protections, MIT source, `§9` telemetry/relay +
  Google Privacy Policy, and external links.
- **Rationale:** Satisfies App Store Guideline 5.1.1(iv) without pressuring Limited Access users,
  prevents SwiftUI `.primary` from inheriting `Button` / `ShareLink` tint vs. `NavigationLink` in
  `Form`, and avoids Share Extension `requestReview` / URL sandbox blocks and StoreKit throttling
  while preserving the `1.1s` Share Sheet auto-dismiss.
- **Files:** `Montage/` (`ContentView.swift`, `PrivacyPolicyView.swift`), `Shared/`
  (`AppSettings.swift`, `ShareExtensionViewModel.swift`, `AnalyticsService.swift`,
  `UICompatibility.swift`), `PRIVACY.md`, `MontageTests/` (`AppSettingsTests.swift`,
  `HostAppPresentationTests.swift`, `ShareExtensionViewModelTests.swift`, `AnalyticsTests.swift`),
  `MontageUITests/HostAppUITests.swift`, `ios-shared` (`AppRating`, `OtherApps`, `UICompatibility`).

### 8. Automated Release Versioning & App Store Connect Submission

- Manual `workflow_dispatch` (`AGENTS.md §2`: `patch` / `minor` / `major` / `resubmit`, optional
  `whats_new`, `custom_version`, `dry_run`) validates ASC secrets, syncs `MARKETING_VERSION` across
  `Montage` and `ShareExtension`, commits if changed, tags `ios/vX.Y.Z`, publishes a GitHub Release,
  creates/updates the ASC version + What's New, awaits Xcode Cloud build `VALID`, attaches it, and
  submits for review; `resubmit` verifies an editable/rejected ASC version, recreates the release +
  annotated tag to retrigger Xcode Cloud, resolves `REJECTED` `reviewSubmissionItem`s in
  `UNRESOLVED_ISSUES`, and resubmits.
- **Rationale:** Shares one release pipeline across Montage, Clean Dial, and ForeCash with synced
  target versions and Xcode Cloud build numbers.
- **Files:** `.github/workflows/release.yml`, `fsareshwala/ios-shared`
  (`.github/actions/ios-release/action.yml`, `.github/actions/ios-release/asc_release.py`),
  `montage.xcodeproj/project.xcproj`, `montage.xcodeproj/xcshareddata/xcodecloud/manifest.json`.

### 9. Anonymous Usage Analytics & Share Extension App Check Relay

- Links `FirebaseAnalyticsCore` and `FirebaseAppCheck` (`AppAttestProvider` with
  `com.apple.developer.devicecheck.appattest-environment = production` on device;
  `AppCheckDebugProvider` on Simulator) only in `Montage` (no IDFA/AdSupport, ad SDKs, or ATT;
  `NSPrivacyTracking` = `false`): `FirebaseAnalyticsLogger` installs
  `MontageAppCheckProviderFactory` before `FirebaseApp.configure()`, validates
  `GoogleService-Info.plist` via `FirebaseConfigurationValidator`, enables `DEBUG` collection only
  with `-FIRDebugEnabled` / `-FIRAnalyticsDebugEnabled`, and forces `Release` collection ON.
- `AnalyticsRelayCredentialPublisher` writes the 7-day App Check token,
  `Analytics.appInstanceID()`, foreground-stamped `Analytics.sessionID` (`30m` timeout, brief
  post-launch retry), and `GOOGLE_APP_ID` to App Group `UserDefaults` (`analyticsRelay.*`), clearing
  stale project keys or disabled-`DEBUG` tokens.
- `ExtensionAnalyticsLogger` (`ShareExtension` and inactive-host `ShortcutMergeRunner`) posts
  batches (`<= 25` events + staged `user_properties`) over ephemeral `URLSession`
  (`AnalyticsRelayDispatcher`) inside `performExpiringActivity` (`4s` timeout) to
  `https://us-central1-montage-91827.cloudfunctions.net/collect` (`relay/`, `MP_API_SECRET` in
  Secret Manager; deployed via `relay/release.sh` enforcing Node tests, Swift/JS schema parity,
  `no-cloud-run-request-logs` excluding `run.googleapis.com%2Frequests`, 1-day Artifact Registry
  cleanup, and `405`/`401` smoke checks). The relay verifies `X-Firebase-AppCheck`, enforces
  allowlists (29 events, 9 user properties—parity-tested against `relay.js` bundled in
  `MontageTests` for Xcode Cloud runners without source checkouts—plus `[-71h, +5m]` timestamps and
  `120` events/min per `app_instance_id`), logs no bodies/IDs/tokens/IPs, and truncates IPs in
  memory (`/24` IPv4, `/48` IPv6) for coarse GA4 country geolocation.
- Offline, missing/expired credentials, failed/timed-out requests, or expiring extensions fall back
  without duplication to `AppGroupAnalyticsQueue` (`MontageAnalyticsQueue`, 500-record cap) and
  schedule `BGAppRefreshTaskRequest` (`com.sareshwala.faraaz.montage.analytics-flush`) for
  non-`screen_view` records; `Montage` drains on launch, `scenePhase` `.active` (restoring active
  host `screen_view`), and background refresh (keeping `screen_view` on disk and awaiting Firebase's
  worker barrier).
- Emits 9 user properties (`pref_clip_order`, `pref_transition_style`, `pref_blurred_fill`,
  `pref_stamps_enabled`, `pref_auto_trim`, `pref_trim_interval`, `pref_highlight_mode`,
  `pref_source_cleanup`, `photo_auth_status`) and 29 events spanning host
  settings/picker/access/rating/links/presets/Shortcuts, sheet opens/origins/timings/dismissals
  (`static_photo_count`, `highlight_mode`), warnings (`orientation`, `heavy_trim`,
  `single_clip_trim`), curation/trims/previews/Presets/Highlight Mode/Background Music/Auto-Trim,
  merge starts/outcomes (`passthrough` / `highest_quality` / `1080p`, fallback, latency, trimmed
  duration, blurred fill, stamps, manual trim count, `used_preset`, date/location booleans without
  timestamps/GPS), source cleanup, and sanitized error categories. `Shared/PrivacyInfo.xcprivacy`
  declares unlinked analytics (`ProductInteraction`, `CoarseLocation`, `DeviceID`,
  `PerformanceData`, `OtherDiagnosticData`) and Required Reason APIs (`UserDefaults`,
  `FileTimestamp`, `SystemBootTime`), mirrored in `PRIVACY.md`, `PrivacyPolicyView`, and
  `README.md`.
- **Rationale:** Preserves same-day active-user, session, and Share Extension funnel attribution on
  one `app_instance_id` without shipping `api_secret` in the app, linking Firebase into
  `ShareExtension.appex`, or dropping offline/suspended events (`AGENTS.md §3`).
- **Files:** `Shared/` (`AnalyticsRelay.swift`, `AnalyticsService.swift`, `AppSettings.swift`,
  `ShareExtensionViewModel.swift`, `VideoMergeEngine.swift`, `PrivacyInfo.xcprivacy`), `Montage/`
  (`AnalyticsRelayCredentialPublisher.swift`, `FirebaseAnalyticsService.swift`, `MontageApp.swift`,
  `Montage.entitlements`, `Info.plist`, `ContentView.swift`, `PrivacyPolicyView.swift`), `relay/`
  (`firebase.json`, `.firebaserc`, `README.md`, `release.sh`, `functions/`),
  `GoogleService-Info.plist`, `PRIVACY.md`, `README.md`, `montage.xcodeproj/project.xcproj`,
  `MontageTests/` (`AnalyticsTests.swift`, `HostAppPresentationTests.swift`,
  `ShareExtensionConfigurationTests.swift`).

### 10. Default Clip Order (Host App Setting — Default: `Selection Order`)

- Host `Picker`: `Selection Order` [Default] or `Chronological` (`ClipOrder.sorted(_:)`), stably
  sorting initial clips oldest-to-newest by `creationDate` (selection-index tie-break; untimestamped
  clips appended in order), appending mid-session `+ Add` picks at the end, and re-sorting from
  canonical selection ranks when switching Share Sheet presets (`§11`).
- **Rationale:** Photos supplies `NSItemProvider` items in tap order (often reverse-chronological
  when scrolling up); opt-in sorting restores timeline order without overriding default tap order.
- **Files:** `Montage/ContentView.swift`, `Shared/` (`AppSettings.swift`,
  `ShareExtensionViewModel.swift`, `AnalyticsService.swift`), `MontageTests/`
  (`AppSettingsTests.swift`, `AnalyticsTests.swift`, `ShareExtensionViewModelTests.swift`),
  `MontageUITests/HostAppUITests.swift`.

### 11. Static Photos with Ken Burns Motion, Smart Highlight Mode, Background Music with Auto-Ducking, Saved Merge Presets, & Native Apple Shortcuts

- **Static photos with Ken Burns (`4.0`-second default slide, always enabled):**
  `VideoLibraryPickerView` uses `.any(of: [.videos, .livePhotos, .images])`.
  `StaticPhotoVideoExtractor` downsamples via ImageIO in `autoreleasepool` (`<= 240px` thumbnail,
  `<= 512px` Vision frame, `<= 1920px` even carrier), extracts EXIF/TIFF/GPS metadata, runs
  `VisionPhotoSubjectAnalyzer` (`VNDetectFaceRectanglesRequest` ->
  `VNGenerateAttentionBasedSaliencyImageRequest` -> center fallback), and writes a silent 4-frame
  H.264 `.mov` carrier (`AGENTS.md §3`). `KenBurnsMotionSpec` alternates smooth zoom-in / zoom-out
  (`1.01`–`1.09x`) in `BlurredFillVideoCompositor` (`containsTweening = true`) across exports and
  previews; single static photos require `>= 2` items to save (`§1`).
- **Smart Highlight Mode (`HighlightMode`: `Off` [Default], `3 seconds`, `5 seconds`, `10 seconds`):**
  - Host **Settings** inline full-row `Menu` (`SettingPickerRow`, ordered: Default Clip Order ->
    Transition Style -> Highlight Mode -> Date and Location Stamps -> Blurred Background Fill ->
    Auto-Trim to Fixed Intervals -> Trim Interval -> Post-Merge Source Cleanup) plus per-merge
    **Merge Options** submenu (`§1`).
  - `SmartHighlightAnalyzer` scores clips sequentially within the ~120 MB budget (caching
    `ClipHighlightProfile` per clip in session and invalidating on Slo-Mo unlock): up to `24`
    `160x160` frames in `autoreleasepool` (`VNDetectFaceCaptureQualityRequest` ->
    `VNDetectFaceRectanglesRequest` -> `VNGenerateAttentionBasedSaliencyImageRequest` + luminance,
    plus `VNTranslationalImageRegistrationRequest` stability) combined (`0.48`/`0.22`/`0.30`, or
    `0.68`/`0.32` when muted/silent) with 16 kHz mono Float32 PCM (`4096`-sample chunks, max `120s`)
    RMS loudness + `SoundAnalysis` (`SNClassifySoundRequest` `.version1`) boosts for laughter,
    cheering, applause, singing, speech, children, shouts, and music.
  - `ClipHighlightProfile.bestWindow(targetDuration:)` scans `0.25s` steps with a `0.72` penalty on
    the first/last `0.75s` (when slack `>= 2.0s`) and a center tie-breaker; static photos shorten to
    `3.0s` only for `3 seconds` (staying `4.0s` otherwise). `manualTrimRange` overrides
    `highlightTrimRange` (**Reset Trim** restores the highlight); pending video rows show `sparkles`
    `Finding highlight…`, clips already `<=` target show `0:00–0:XX`, Auto-Trim tail cuts adjust the
    displayed highlight end alongside `0:XX trimmed`, and `Removed by Auto-Trim` rows hide the
    highlight badge.
- **Background Music with Auto-Ducking (`BackgroundMusicSelection`: `None` [Default], 4 moods, or
  custom file):**
  - Per-merge **Merge Options** submenu (`§1`; persistable in presets, no standalone Host default):
    `None`, 4 procedural 16s mono 32 kHz PCM16 `.wav` moods (*Warm Acoustic*, *Sunny Upbeat*,
    *Gentle Piano*, *Calm Ambient*) synthesized once by `BackgroundMusicLibrary` into
    backup-excluded `MontageMusicCache` (`25 ms` loop-edge crossfade), or **Choose Audio File…**
    (`AudioFilePickerView` / `UIDocumentPickerViewController` for `UTType.audio` ->
    `StagedAudioFileImporter` into heartbeat-protected `MontageInput/Music-<UUID>/`, validating
    `>= 0.25s` audio tracks, pruning `-Inbox` copies, and deleting on replace/complete/dismiss).
  - `BackgroundMusicVocalDetector` streams foreground audio (16 kHz mono Float32 PCM, max
    `120s`/clip + `SNClassifySoundRequest` `.version1`, triggering at `>= -22 dBFS` loudness or
    `>= -40 dBFS` gated speech/laughter/cheering), and `BackgroundMusicDuckingPlanner` builds
    non-overlapping `AVAudioMix` ramps (`0.25s` fade-in, `0.25s` pre-roll duck `0.22` -> `0.065`,
    `0.75s` hold, `1.0s` gap bridge, `0.60s` release, `1.5s` end fade-out; `0.35` on silent/photo
    montages).
- **Saved Merge Presets (`MergePreset` & `PresetAudioStore`):**
  - Captures sanitized name (`<= 40` chars), Clip Order, Transition Style, Highlight Mode,
    Background Music, Date and Location Stamps, Blurred Background Fill, Auto-Trim + Trim Interval,
    and Post-Merge Source Cleanup. Managed in Host App **Merge Presets** (**New Preset** / tap /
    swipe / context-menu -> `PresetEditorView`); `PresetAudioStore` copies custom audio into
    backup-excluded `MontagePresetAudio/` by safe relative filename (pruning discarded drafts or
    unreferenced files and falling back to `.none` if missing).
  - Share Sheet **Preset** row (`§1`) applies all preset fields and resets every per-merge control +
    canonical selection order to Host defaults when set to **None**.
- **Native Apple Shortcuts (`AppIntents` — `Merge Media`):**
  - Headless `MergeMediaIntent` (`iOS 16+`, `MontageShortcutsProvider` `"Create Montage"` phrases on
    `iOS 17+` in `Montage/MontageShortcuts.swift`, never in `ShareExtension`) accepting
    `[IntentFile]` (URLs or `ShortcutData-<UUID>` data; videos, `.pvt` Live Photo bundles, static
    photos; read-only PhotoKit metadata/Slo-Mo enrichment when already authorized) plus optional
    `ShortcutPresetEntity` and per-run overrides (`Preset or App Default` preserves preset custom
    music). Runs `VideoMergeEngine.runHeadlessShortcutMerge(...)`, embeds Clip 1's QuickTime
    date/GPS (`§4`), deletes temp inputs, and returns `Montage.mov` (`IntentFile`,
    `removedOnCompletion = true`) with zero Photo Library writes or source deletions.
- **Rationale:** Lets parents mix still photos, surface best moments, add auto-ducked music, reuse
  presets, and automate merges via Shortcuts without manual timelines or Share Extension clutter.
- **Files:** `Montage/` (`PresetEditorView.swift`, `MontageShortcuts.swift`, `ContentView.swift`,
  `PrivacyPolicyView.swift`), `Shared/` (`AppSettings.swift`, `MergePreset.swift`,
  `VideoLibraryPickerView.swift`, `AudioFilePickerView.swift`, `BackgroundMusicBed.swift`,
  `ClipItem.swift`, `SmartHighlightAnalyzer.swift`, `MediaCompatibility.swift`,
  `BlurredFillVideoCompositor.swift`, `ClipPreviewViewController.swift`, `MontagePreviewView.swift`,
  `ClipListRowViews.swift`, `ClipTrimView.swift`, `VideoMergeEngine.swift`,
  `ShareExtensionViewModel.swift`, `ShareExtensionView.swift`, `ClipListCollectionView.swift`,
  `AnalyticsService.swift`), `PRIVACY.md`, `README.md`, `MontageTests/`
  (`SmartHighlightAnalyzerTests.swift`, `BackgroundMusicTests.swift`, `MergePresetTests.swift`,
  `ShortcutMergeTests.swift`, `CompatibilityLayerTests.swift`, `VideoMergeEngineTests.swift`,
  `ShareExtensionViewModelTests.swift`, `AppSettingsTests.swift`, `HostAppPresentationTests.swift`,
  `AnalyticsTests.swift`).
