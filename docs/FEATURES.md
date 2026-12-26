# Montage — Feature Ledger & Provenance

Tracks implemented features, defaults, rationale, and repo-root-relative files (`AGENTS.md §2–§4`).

## Implemented Features

### 1. Share Sheet and In-App Clip Ordering, Removal, Mute, Add, Preview, and Merging

- Runs as the Photos Share Extension (`AGENTS.md §3`) and in-app via **Select Videos to Merge**
  (**How It Works** -> `VideoLibraryPickerView` -> `ShareExtensionView`, `origin = host_app`).
  `ShareExtensionViewModel` token-guards progress callbacks, reloads `AppSettings` and resolves
  newly authorized PhotoKit / Slo-Mo metadata on foreground return (preserving active preset
  selection and per-merge **Merge Options** overrides across Highlight Mode, Background Music, Date
  and Location Stamps, and Auto-Trim while clearing stale photo-access-denied banners) so preview
  matches Save, disables mutations/Save during picker, preview, clip-add, or merge/completion
  phases, and blocks pull-to-dismiss while merging/saving.
- Accepts 1–30 videos, **Live Photos**, and **static photos** (`§11`;
  `NSExtensionActivationSupportsMovieWithMaxCount` /
  `NSExtensionActivationSupportsImageWithMaxCount` = `30`;
  `PHPickerFilter.any(of: [.videos, .livePhotos, .images])`), extracting `PHLivePhoto` paired
  `.mov` resources (`.fullSizePairedVideo` / `.pairedVideo`), turning static images into
  `4.0`-second Ken Burns slides (`§11`), and enforcing the 30-clip cap post-filter.
- Inset-grouped `UICollectionView` under **Video Clips** (no list footer; **Selected Clip** without
  drag handles for 1 clip) with `UICellAccessory.reorder(displayed: .always)` (2+ clips), trailing
  **+ Add** header button (`44x44pt` `MinimumHitAreaButton` under 30 clips, plus inline
  **Add Video** pill on single-clip minimum-count notices), thumbnails, durations, tappable summary
  pill (`▶ N clips · 0:XX`), and a minimal docked non-floating footer pairing a compact
  **Merge Options** (`slider.horizontal.3`) pull-down menu button (housing **Highlight Mode**,
  **Background Music**, **Date and Location Stamps**, and per-merge **Auto-Trim**, with a numeric
  badge for active options) inline beside **Merge and Save** (2+ clips) or **Trim and Save**
  (eligible 1 clip, `§6`), with a single **Preset** picker row rendered above the button row only
  when saved presets exist.
- **Removal:** Partial-swipe **Remove**, full-swipe, or VoiceOver **Remove** deletes the staged file
  immediately, updates `§2`/`§6` warnings live, and shows **No Clips Remaining** + **Close** when
  empty.
- **Context-menu preview, trim, & mute:** `UIContextMenuConfiguration` (excluding drag handles)
  zooms from the thumbnail with an instant poster frame and aspect-matched looping
  `ClipPreviewViewController` (`AVQueuePlayer` + `AVPlayerLooper` + `AVPlayerLayer`, 1s buffer,
  unbaked Slo-Mo ramps `§2`, loop-scoped to the active trim range—manual trim or Highlight Mode
  window—and immediate teardown on dismiss), plus **Trim Clip…** (presents `ClipTrimView` modal
  sheet with dual-handle filmstrip scrubber whose left/right handles share the filmstrip and
  selection borders' vertical center axis and named track coordinate space, `<= 8` `120x120`
  thumbnails, `1.0s` minimum kept duration, coalesced frame scrubbing, and **Reset Trim**; kept
  duration becomes the row headline
  with a `0:XX–0:YY` scissors badge and single manually or highlight-trimmed video clips enable
  **Trim and Save** regardless of Auto-Trim, while photo rows display a `Photo` badge and omit
  Trim/Mute actions `§11`), **Reset Trim** (when manually trimmed), **Mute Clip** / **Unmute Clip**
  (also on VoiceOver; neutral `Muted` badge, omits clip audio in previews/exports), and
  **Remove Clip**.
- **Whole-montage preview:** Summary pill presents `MontagePreviewView` (`AVPlayerViewController`,
  PiP disabled) playing `VideoMergeEngine.makePreviewComposition` (`AVComposition` +
  `AVVideoComposition` + `AVAudioMix` reflecting active manual/highlight trims, Ken Burns photo
  motion, Blurred Background Fill or black bars, Date and Location Stamps, and auto-ducked
  Background Music, cut to any Auto-Trim endpoint with `forwardPlaybackEndTime` set so the scrubber
  matches trimmed runtime) directly from staged files—zero temp export, uninterrupted full-screen
  transitions, live teardown-before-rebuild when foreground settings or newly resolved Slo-Mo
  metadata change preview inputs (including while expanded to full-screen, leaving unchanged
  foreground returns uninterrupted, and exiting full-screen to **Preview Unavailable** on build
  errors without stale `.task` rebuilds while remaining recoverable on subsequent updates), and
  deterministic teardown on sheet dismiss.
- Stages `MontageInput` / `MontageExports` in the App Group container (`AGENTS.md §3`, iCloud-backup
  excluded, grapheme-bounding on-disk staging stems and extensions well below APFS `NAME_MAX` /
  `PATH_MAX`, stripping leading dots from staged stems, validating staged extensions as recognized
  audiovisual containers so hidden extensionless files like `.hidden` and dotted non-media names
  like `2026.12.19` or `clip.v1` append `.mov`, and preserving leading-dot extension-only container
  suffixes like `.avi` / `.ts` on fallback basenames while keeping full `ClipItem.filename`
  metadata), cleans staged files and finalizes
  the session/extension request on completion, cancel, interrupted load, or swipe-down/container
  dismissal (even over presented `PHPicker` or previews, backed by `deinit`), and protects live
  sessions across both processes during launch sweeps via lock-free on-disk session heartbeats.
- **Rationale:** In-app launching removes Share Sheet discovery friction without upfront Photo
  permission prompts, while context-menu mute, `+ Add`, and zero-export previews avoid timeline UI
  clutter and fit the extension RAM ceiling (`AGENTS.md §3`).
- **Files:** `ShareExtension/` (`Info.plist`, `ShareViewController.swift`),
  `Montage/ContentView.swift`, `Shared/` (`ShareExtensionView.swift`,
  `ClipListCollectionView.swift`, `VideoLibraryPickerView.swift`, `AudioFilePickerView.swift`,
  `MontagePreviewView.swift`, `ClipTrimView.swift`, `ShareExtensionViewModel.swift`,
  `ClipListRowViews.swift`, `ClipPreviewViewController.swift`, `AppSettings.swift`,
  `MergePreset.swift`, `BackgroundMusicBed.swift`, `SmartHighlightAnalyzer.swift`, `ClipItem.swift`,
  `VideoMergeEngine.swift`, `MediaCompatibility.swift`, `UICompatibility.swift`), `ios-shared`
  (`UICompatibility`), `MontageTests/` (`CompatibilityLayerTests.swift`,
  `MergeConfigurationAndClipTests.swift`, `ShareExtensionViewModelTests.swift`,
  `VideoMergeEngineTests.swift`), `MontageUITests/` (`HostAppUITests.swift`,
  `PhotosShareSheetUITests.swift`).

### 2. Mixed Orientation Normalization, Slo-Mo Ramps, HDR/SDR Color Fidelity, Loud-Outlier Audio Leveling, & Passthrough Fast Path

- Reads `preferredTransform`, `naturalSize`, and format descriptions per `AVAsset`; locks
  `renderSize` to Clip 1's oriented dimensions, aspect-fits later clips without crop/rotation,
  scales frame rate up to `60` fps across clips included in the active Auto-Trim window (`§6`), and
  anchors `AVVideoComposition` instructions to inserted track ends (extending the final instruction
  through `composition.duration`).
- **Blurred background fill (Host App Setting — Default: ON):** When `blurredBackgroundFillEnabled`
  is ON and any clip included in the active Auto-Trim window leaves letterbox/pillarbox bars on
  Clip 1's canvas, `BlurredFillVideoCompositor` renders a downscaled (`<= 320px` max dimension),
  dimmed (`0.78`), Gaussian-blurred aspect-fill copy behind the sharp centered foreground across
  instant cuts, all transition styles, HDR (`Rec. 2020 HLG`) / SDR (`Rec. 709`) exports, and live
  previews while staying inside the extension RAM ceiling (`AGENTS.md §3`). Homogeneous merges and
  Auto-Trim-excluded mismatches bypass the custom compositor completely so lossless passthrough
  remains untouched. Users can toggle it OFF in Host App Settings to fall back to black bars.
- **Slo-Mo speed ramps:** Resolves unbaked PhotoKit `.videoHighFrameRate` `AVComposition` segments
  (`TimeScaledSegment`)—including shared HFR files without a `PHPicker` ID whose raw capture is
  shorter than slowed `PHAsset.duration`—clamps segment ranges and target durations to the active
  video track range across `ClipItem`, previews, transitions, and Auto-Trim gating, and applies
  per-segment `scaleTimeRange` to video and audio to preserve 1x -> slow-mo -> 1x ramps in sync.
  First-time Save or mid-session Settings photo-access grants reconcile unlocked Slo-Mo durations
  into `ShareClipListState` before export so newly triggered `§6` Auto-Trim warnings or single-clip
  boundary notices surface instead of exporting unpreviewed cuts.
- **HDR/SDR color:** `VideoColorProfile` classifies `HLG` / `PQ` HDR vs. `SDR` via
  `CMFormatDescription` transfer extensions across clips included in the active Auto-Trim window
  (`§6`, so 100%-excluded trailing HDR/HFR clips never force HDR or 60fps onto SDR/30fps montages),
  blocking mixed HDR+SDR passthrough; re-encodes with HDR export Rec. 2020 HLG via
  `AVAssetExportPresetHEVCHighestQuality` (`perFrameHDRDisplayMetadataPolicy = .propagate`, iOS 17+)
  and tone-map to Rec. 709 (`.sdrBT709`) on 8-bit H.264 fallbacks (`AGENTS.md §3`).
- **Loud-outlier audio leveling (always on):** Streams mono 16 kHz Float32 PCM (16 KB chunks) to
  measure gated 400 ms RMS loudness across kept Auto-Trim ranges of unmuted clips. Batches within
  `<= 6.0` dB stay at `1.0` unity gain (preserving passthrough); spreads `> 6.0` dB attenuate clips
  `> 3.0` dB above the lower-median baseline by up to `-6.0` dB via `AVAudioMix` (15 ms boundary
  micro-ramps).
- **Date and location stamps (Host App Setting — Default: OFF, plus per-merge override):** When
  `dateAndLocationStampsEnabled` is ON (configured persistently in Host App Settings, via a saved
  preset, or toggled per merge inside the Share Sheet's docked **Merge Options** menu `§1` without
  mutating Host App Settings), `ClipStampRenderer` renders each clip's formatted capture date and
  optional reverse-geocoded place name (`ReverseGeocoderCompatibility` using
  `MKReverseGeocodingRequest` on iOS 26+ and `CLGeocoder` on iOS 15–25 with a bounded `0.01°`
  coordinate-grid cache and `2.5s` timeout) inside a subtle rounded translucent white-text pill in
  the bottom-left corner at `1.0` pixel scale (falling back to date-only or location-only when one
  is absent, and skipping clips with neither). Renders through the shared
  `BlurredFillVideoCompositor` path while keeping black bars intact when
  `blurredBackgroundFillEnabled` is OFF.
- **Passthrough fast path:** Requires matching dimensions, `preferredTransform`, video codec, color
  profile (`SDR` or uniform `HDR`), and audio presence/codec across 2+ video clips alongside
  `TransitionStyle.none`, no static photo slides, no Slo-Mo scaling, no manual or Highlight Mode
  per-clip trim, no custom compositor pass (active Blurred Background Fill or rendered date/location
  stamps), no Background Music bed, no outlier attenuation, and no Auto-Trim cut; preserves track
  transform and otherwise falls back per `AGENTS.md §3`.
- **Mismatch warning:** `ClipOrientationAudit` compares clips against Clip 1 (`portrait`,
  `landscape`, `square`), showing a non-blocking **Incompatible Orientations** banner (describing
  a blurred background or black bars per the active setting) and row highlights (amber tint, orange
  thumbnail border, warning label) that update live on reorder/removal and stack with `§6` banners
  without disabling Save.
- **Self-sizing:** `ClipListCollectionViewController` enables
  `UICollectionView.selfSizingInvalidation = .enabledIncludingConstraints` (iOS 16+), invalidates
  collection view layout after reconfiguring changed rows so nested subtitle stack visibility
  changes resize cells immediately across iOS versions, restricts `reconfigureItems` to changed
  rows, and sets `.required` vertical priorities on `ClipRowContentView`.
- **Rationale:** Normalizes mixed camera-roll formats on demand while keeping same-session merges
  lossless, and anchors loudness to the lower median so a single quiet clip never muffles normal
  speech.
- **Files:** `Shared/` (`BlurredFillVideoCompositor.swift`, `VideoMergeEngine.swift`,
  `MediaCompatibility.swift`, `ClipItem.swift`, `ClipPreviewViewController.swift`,
  `ClipListRowViews.swift`, `ShareExtensionView.swift`, `ShareExtensionViewModel.swift`,
  `ClipListCollectionView.swift`, `AppSettings.swift`), `Montage/ContentView.swift`, `ios-shared`
  (`UICompatibility`), `MontageTests/` (`CompatibilityLayerTests.swift`,
  `MergeConfigurationAndClipTests.swift`, `ShareExtensionViewModelTests.swift`,
  `VideoMergeEngineTests.swift`, `AppSettingsTests.swift`, `HostAppPresentationTests.swift`,
  `AnalyticsTests.swift`), `MontageUITests/HostAppUITests.swift`.

### 3. Configurable Clip Transitions (Host App Setting)

- Host `Picker`: `None` [Default], `Cross Dissolve`, `Dip to Black`, `Slide` (`0.5`s fixed duration
  on A/B `AVMutableCompositionTrack` lanes with audio crossfades; holds covered incoming layers at
  full opacity under `Cross Dissolve` fade-outs to prevent dark dips).
- **Rationale:** Optional polish without a duration knob, defaulting to instant cuts for speed.
- **Files:** `Shared/` (`AppSettings.swift`, `VideoMergeEngine.swift`),
  `MontageTests/VideoMergeEngineTests.swift`.

### 4. Automatic Date and Location Preservation (Always On)

- Copies Clip 1's `creationDate` and `location` onto `PHAssetCreationRequest`, matching `PHAsset`s
  within ±30s or via independent duration-scoped `.video`, `.photoLive`, and `.image`
  (`!mediaSubtypes.contains(.photoLive)`, backed by ImageIO EXIF/GPS extraction in
  `StaticPhotoVideoExtractor`) filename/dimension fallback queries in descending match confidence
  order with precision timestamp, duration, and aspect-ratio tie-breaking (so large Live Photo
  libraries never evict short videos from the candidate cap, chronological unnamed burst Live Photos
  or videos never swap assets, looser unnamed neighbors never steal a sibling's `PHAsset` before
  filename- or exact-timestamp-matched clips, conflicting names are rejected while unnamed Live
  Photo resources stay eligible, and claimed assets are reused only for verified duplicates—forbidding
  unnamed duplicate claims under Limited Access while permitting `<= 1.0`s QuickTime-rounded Full
  Access duplicates alongside dotted `suggestedName` stems like `trim.<UUID>`, Photos-adjusted
  dates, mixed timestamp/untimestamped batches, shared + `PHPicker` duplicates, and save-time
  permission grants/retries). `VideoMergeEngine.makeQuickTimeExportMetadata` also embeds Clip 1's
  `.quickTimeMetadataCreationDate` and `.quickTimeMetadataLocationISO6709` directly inside
  exported `.mov` files so both Photos saves and headless Apple Shortcuts exports (`§11`) carry the
  original date and GPS metadata; noted in the **Settings** footer without a toggle.
- **Rationale:** Merging days later would otherwise stamp "today" and drop GPS; Photos natively
  supports editing/stripping metadata afterward.
- **Files:** `Shared/` (`ClipItem.swift`, `MediaCompatibility.swift`, `VideoMergeEngine.swift`),
  `Montage/ContentView.swift`, `MontageTests/` (`CompatibilityLayerTests.swift`,
  `VideoMergeEngineTests.swift`).

### 5. Post-Merge Source Clip Cleanup with Favorites & Album Protection (Host App Setting — Default: OFF)

- After verifying the saved montage (including right after save-time permission grants),
  `SystemPhotoLibraryController.deleteSourceAssets` and
  `VideoMergeEngine.deletableSourceAssetIdentifiers` call `PHAssetChangeRequest.deleteAssets(_:)`
  only for resolved contributing sources—excluding trailing clips cut out by Auto-Trim (`§6`),
  unresolvable Limited Access `PHPicker` IDs, `asset.isFavorite`, and
  `PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil)` items
  (skipping the prompt when all sources are protected; noted in **Post-Merge Source Cleanup**
  subtext).
- **Rationale:** Tidies camera rolls opt-in without risking curated favorites or album items.
- **Files:** `Montage/ContentView.swift`, `Shared/` (`AppSettings.swift`,
  `ShareExtensionViewModel.swift`, `VideoMergeEngine.swift`), `MontageTests/`
  (`HostAppPresentationTests.swift`, `ShareExtensionViewModelTests.swift`,
  `VideoMergeEngineTests.swift`).

### 6. Auto-Trim to Fixed Intervals (Host App Setting — Default: OFF)

- Opt-in host toggle trimming merged outputs (and eligible single clips) to the nearest completed
  interval (`5 seconds`, `15 seconds`, `30 seconds` [Default], via `autoTrimTolerance` at boundaries
  and shared 600 Hz transition quantization across UI and `VideoMergeEngine`) with a 0.3s audio
  fade-out (truncating/replacing overlapping crossfades); clips `< 1` interval are untouched.
- **Row badges (`ClipTrimImpact`):** Keeps original duration headline and adds a monospaced scissors
  badge (`0:XX trimmed`, `< 0:01 trimmed`, or `Removed by Auto-Trim`): gray for multi-clip cuts
  `<= 50%`, amber highlight + badge for cuts `> 50%`, `100%` removals, and single-clip trims.
- **Multi-clip warnings (`ClipTrimAudit`):** Stacked amber **Heavy Auto-Trim** or
  **Clip Will Be Cut Out** banner when any clip loses `> 50%` / `100%` (including transition
  overlaps), stating trimmed, before/after, and extra footage needed for the next interval while
  pointing to header **+ Add** or **Auto-Trim** in **Merge Options**.
- **Single-clip trim:** Enables **Trim and Save** when 1 clip exceeds an interval with Auto-Trim
  ON—or is an unbaked HFR source awaiting PhotoKit Slo-Mo resolution (under `.notDetermined` or
  newly granted mid-session photo access) whose potential Slo-Mo stretch reaches the interval
  (`§2`)—showing **Single Clip Trim** (trimmed + before/after lengths once resolved); otherwise
  disables Save with an explanatory notice unless the single video clip has an active manual trim
  (`§1`) or Highlight Mode cut (`§11`), which enables **Trim and Save** directly.
- **Per-merge toggle:** The **Auto-Trim** toggle inside the docked **Merge Options** menu (`§1`,
  showing the configured interval) initializes from `AppSettings` and overrides it per merge without
  persisting.
- **Rationale:** Produces uniform clip lengths without silent tail cuts or mental math while keeping
  warning banners free of duplicate action pills.
- **Files:** `Shared/` (`AppSettings.swift`, `ClipItem.swift`, `ClipListRowViews.swift`,
  `VideoMergeEngine.swift`, `ShareExtensionViewModel.swift`, `ShareExtensionView.swift`,
  `ClipListCollectionView.swift`, `VideoLibraryPickerView.swift`), `MontageTests/`
  (`MergeConfigurationAndClipTests.swift`, `CompatibilityLayerTests.swift`,
  `ShareExtensionViewModelTests.swift`, `VideoMergeEngineTests.swift`),
  `MontageUITests/PhotosShareSheetUITests.swift`.

### 7. Host App Photo Access Status, Rating Prompt, About, and Other Apps Sections

- Defers Photo Library permission until Save. `PhotoAccessPresentation` hides **Status** for
  `.notDetermined` / `.authorized` and shows neutral guidance (+ **Open Settings** for `.limited` /
  `.denied`) otherwise.
- **Milestone App Store rating card (`RatingPromptCardView` & `RatingPromptStore` via `ios-shared`
  `AppRating`):** Every completed merge or single-clip trim (`ShareExtensionViewModel.startMerge`)
  increments `completedMergeCount` in the shared App Group `UserDefaults` via `AppSettings`. Once
  `completedMergeCount >= 3` and `!isRatingPromptDismissed`, `ContentView` displays a dismissible
  inline `RatingPromptCardView` Rich Card above **How It Works** (**Rate on App Store** opens
  `HostAppContent.writeReviewURL` derived from `DeveloperAppInfo.writeReviewURL`, marks the prompt
  dismissed, and logs `.ratingPromptAction(action: .rateTapped, ...)`; **Not Now** / `xmark` marks
  the prompt dismissed and logs `.ratingPromptAction(action: .dismissed, ...)`).
- Host `Form` includes `About` (`Privacy Policy`, `Rate on the App Store` opening
  `HostAppContent.writeReviewURL` (`?action=write-review`) while marking `RatingPromptStore`
  dismissed and logging `.aboutActionTapped(.rateApp)`, `Share Montage` sharing
  `HostAppContent.appStoreURL` from `DeveloperAppInfo.montage`, `Bugs or Feature Requests`,
  `Source Code` — explicit `Color.primary` titles with accent icons) and
  `Other Apps from the Developer` (`Forecash`, `Clean Dial`). `PrivacyPolicyView.policyText`
  (verbatim-synced with `PRIVACY.md` in `HostAppPresentationTests`) covers on-device processing, App
  Group temp staging/cleanup and non-personal merge-count/rating-dismissal flags (`§1`, `§7`),
  `PHPicker` vs. save-time PhotoKit matching (Slo-Mo/Live Photo iCloud Photos downloads, `§5`
  Favorite/album protection), MIT source verification, `§9` `FirebaseAnalyticsCore` telemetry /
  app-instance ID / IP-derived region + Google Privacy Policy link, App Store rating/cross-promo
  links, and GitHub Issues contact.
- **Rationale:** Meets App Store Guideline 5.1.1(iv) without pressuring Limited Access users;
  explicit `Color.primary` prevents SwiftUI `.primary` from inheriting `Button` / `ShareLink` tint
  inside `Form` so rows match `NavigationLink`. Hosting an app-controlled inline rating card in
  `ContentView` (backed by App Group merge counts) and using `?action=write-review` avoids iOS Share
  Extension URL/`requestReview` sandbox blocks, preserves the Share Sheet's `1.1s` auto-dismiss
  flow, and guarantees neither the milestone prompt nor **Rate on the App Store** is silently
  suppressed by StoreKit throttling.
- **Files:** `Montage/` (`ContentView.swift`, `PrivacyPolicyView.swift`), `Shared/`
  (`AppSettings.swift`, `ShareExtensionViewModel.swift`, `AnalyticsService.swift`,
  `UICompatibility.swift`), `PRIVACY.md`, `MontageTests/` (`AppSettingsTests.swift`,
  `HostAppPresentationTests.swift`, `ShareExtensionViewModelTests.swift`, `AnalyticsTests.swift`),
  `MontageUITests/HostAppUITests.swift`, `ios-shared` (`AppRating`, `OtherApps`,
  `UICompatibility`).

### 8. Automated Release Versioning & App Store Connect Submission

- Manual `workflow_dispatch` (`AGENTS.md §2`: `patch` / `minor` / `major` / `resubmit`, optional
  `whats_new`, `custom_version`, `dry_run`) validates ASC secrets, syncs `MARKETING_VERSION` across
  `Montage` and `ShareExtension`, commits if changed, tags `ios/vX.Y.Z`, publishes a GitHub Release,
  creates/updates the ASC version + What's New, awaits Xcode Cloud build `VALID`, attaches it, and
  submits for review; `resubmit` verifies an editable/rejected ASC version, recreates the release +
  annotated tag to retrigger Xcode Cloud, resolves `REJECTED` `reviewSubmissionItem`s in
  `UNRESOLVED_ISSUES`, and resubmits the same version.
- **Rationale:** Shares one release pipeline across Montage, Clean Dial, and ForeCash with synced
  target versions and Xcode Cloud build numbers.
- **Files:** `.github/workflows/release.yml`, `fsareshwala/ios-shared`
  (`.github/actions/ios-release/action.yml`, `.github/actions/ios-release/asc_release.py`),
  `montage.xcodeproj/project.xcproj`, `montage.xcodeproj/xcshareddata/xcodecloud/manifest.json`.

### 9. Anonymous Usage Analytics & Share Extension App Check Relay

- Links `FirebaseAnalyticsCore` and `FirebaseAppCheck` (`AppAttestProvider` on device with
  `com.apple.developer.devicecheck.appattest-environment = production`; `AppCheckDebugProvider` on
  Simulator) only in `Montage` (no IDFA/AdSupport, ad SDKs, or ATT; `NSPrivacyTracking` = `false`):
  `FirebaseAnalyticsLogger` installs `MontageAppCheckProviderFactory` before
  `FirebaseApp.configure()`, validates `GoogleService-Info.plist` via
  `FirebaseConfigurationValidator`, disables `DEBUG` collection unless `-FIRDebugEnabled` /
  `-FIRAnalyticsDebugEnabled` is passed, and enables `Release` collection.
- `AnalyticsRelayCredentialPublisher` publishes the App Check token (7-day TTL),
  `Analytics.appInstanceID()`, current host `Analytics.sessionID` (retrying briefly right after
  launch, stamped only on foreground transitions), and `GOOGLE_APP_ID` to App Group `UserDefaults`
  (`analyticsRelay.*`), clearing stale keys across Firebase projects and removing the token when
  `DEBUG` collection is disabled.
- `ExtensionAnalyticsLogger` (used by `ShareExtension` and headless `ShortcutMergeRunner` when the
  host is inactive) forwards events and staged `user_properties` in batches of up to 25 over
  ephemeral `URLSession` (`AnalyticsRelayDispatcher`) inside `performExpiringActivity` (`4s` timeout)
  to `https://us-central1-montage-91827.cloudfunctions.net/collect` (`relay/` Cloud Function holding
  `MP_API_SECRET` in Secret Manager). The relay verifies the `X-Firebase-AppCheck` token against the
  production app ID, enforces allowlists (29 events, 9 user properties, bounded batch/timestamps
  within `[-71h, +5m]`), rate-limits per `app_instance_id` (`120` events/min), logs no bodies,
  IDs, tokens, or IPs (with `run.googleapis.com%2Frequests` excluded from Cloud Logging), and
  truncates client IPs to `/24` (IPv4) or `/48` (IPv6) in memory for coarse GA4 country geolocation.
- Whenever collection is disabled, credentials are missing/expired (e.g., before first host open),
  the device is offline, a request fails/times out, or the extension nears suspension,
  `ExtensionAnalyticsLogger` falls back without duplication to `AppGroupAnalyticsQueue`
  (`MontageAnalyticsQueue`, 500-record cap) and submits `BGAppRefreshTaskRequest`
  (`com.sareshwala.faraaz.montage.analytics-flush`) for non-`screen_view` records; the host drains
  on foreground launch, `scenePhase` `.active` (restoring active host `screen_view`), and
  background refresh (preserving `screen_view` on disk and awaiting Firebase's worker barrier).
- Emits 9 user properties (`pref_clip_order`, `pref_transition_style`, `pref_blurred_fill`,
  `pref_stamps_enabled`, `pref_auto_trim`, `pref_trim_interval`, `pref_highlight_mode`,
  `pref_source_cleanup`, `photo_auth_status`) and 29 events covering host
  screens/settings/direct-merge/access/rating/links/preset CRUD/Shortcuts executions, sheet opens/origins/timings/dismissals
  (including `static_photo_count` and `highlight_mode`), warnings
  (`orientation`, `heavy_trim`, `single_clip_trim`), clip
  curation/trimming/previews/Presets/Highlight Mode/Background Music/Auto-Trim, merge starts/outcomes
  (preset tiers `passthrough` / `highest_quality` / `1080p`, passthrough eligibility/fallback,
  latency, trimmed duration, blurred-fill state, stamps state, manually trimmed clip count,
  `used_preset`, date/location booleans without timestamps/GPS), source cleanup, and sanitized error categories.
- `Shared/PrivacyInfo.xcprivacy` declares unlinked analytics (`ProductInteraction`,
  `CoarseLocation`, `DeviceID`, `PerformanceData`, `OtherDiagnosticData`) and Required Reason APIs
  (`UserDefaults`, `FileTimestamp`, `SystemBootTime`), mirrored in `PRIVACY.md`,
  `PrivacyPolicyView`, and `README.md`.
- **Rationale:** Gives accurate same-day active-user, session, and Share Extension funnel attribution
  for share-sheet-only days on the same `app_instance_id` without embedding the Measurement Protocol
  `api_secret` in the app, adding Firebase SDK RAM to `ShareExtension.appex`, or dropping events
  when offline or suspended (`AGENTS.md §3`).
- **Files:** `Shared/` (`AnalyticsRelay.swift`, `AnalyticsService.swift`, `AppSettings.swift`,
  `ShareExtensionViewModel.swift`, `VideoMergeEngine.swift`, `PrivacyInfo.xcprivacy`), `Montage/`
  (`AnalyticsRelayCredentialPublisher.swift`, `FirebaseAnalyticsService.swift`, `MontageApp.swift`,
  `Montage.entitlements`, `Info.plist`, `ContentView.swift`, `PrivacyPolicyView.swift`), `relay/`
  (`firebase.json`, `.firebaserc`, `README.md`, `release.sh`, `functions/`), `GoogleService-Info.plist`,
  `PRIVACY.md`, `README.md`, `montage.xcodeproj/project.xcproj`, `MontageTests/`
  (`AnalyticsTests.swift`, `HostAppPresentationTests.swift`, `ShareExtensionConfigurationTests.swift`).

### 10. Default Clip Order (Host App Setting — Default: `Selection Order`)

- Host `Picker`: `Selection Order` [Default] or `Chronological` (`ClipOrder.sorted(_:)`), which
  stably sorts initial clips oldest-to-newest by `creationDate` (selection-index tie-break;
  untimestamped clips appended in order) while appending mid-session **+ Add** picks at the end.
- **Rationale:** Photos supplies `NSItemProvider` items in tap order (often reverse-chronological
  when scrolling up); opt-in sorting restores timeline order without overriding default tap order.
- **Files:** `Montage/ContentView.swift`, `Shared/` (`AppSettings.swift`,
  `ShareExtensionViewModel.swift`, `AnalyticsService.swift`), `MontageTests/`
  (`AppSettingsTests.swift`, `AnalyticsTests.swift`, `ShareExtensionViewModelTests.swift`),
  `MontageUITests/HostAppUITests.swift`.

### 11. Static Photos with Ken Burns Motion, Smart Highlight Mode, Background Music with Auto-Ducking, Saved Merge Presets, & Native Apple Shortcuts

- Every user can mix static photos into montages (`VideoLibraryPickerView` always configures
  `.any(of: [.videos, .livePhotos, .images])`; fixed `4.0`-second slide duration, no extra
  Settings toggle).
- `StaticPhotoVideoExtractor` downsamples via ImageIO inside `autoreleasepool` (`<= 240px`
  thumbnail, `<= 512px` Vision analysis image, `<= 1920px` carrier frame), extracts EXIF/GPS
  capture metadata, runs on-device `VisionPhotoSubjectAnalyzer` (`VNDetectFaceRectanglesRequest` ->
  `VNGenerateAttentionBasedSaliencyImageRequest` -> center fallback), and writes a compact silent
  4-frame H.264 `.mov` carrier so peak memory stays well below the extension ceiling.
- `KenBurnsMotionSpec` drives smooth alternating zoom-in / zoom-out framing inside
  `BlurredFillVideoCompositor` (`containsTweening = true`) across exports, transitions, Blurred
  Background Fill or black bars, Date and Location Stamps, and press-and-hold/full-montage
  previews. Photo rows show a `Photo` badge and omit manual Trim/Mute actions while keeping
  preview, reorder, and Remove.
- **Smart Highlight Mode (`HighlightMode`: `Off` [Default], `3 seconds`, `5 seconds`, `10 seconds`):**
  - Persistent default in Host App **Settings** (rendered via an inline full-row `Menu` inside
    `SettingPickerRow` so the trailing value stays aligned on the same horizontal row while the
    subtitle wraps, ordered as Default Clip Order -> Transition Style -> Highlight Mode -> Date and
    Location Stamps -> Blurred Background Fill -> Auto-Trim to Fixed Intervals -> Trim Interval ->
    Post-Merge Source Cleanup) and per-merge submenu inside the docked **Merge Options** menu (`§1`).
  - `SmartHighlightAnalyzer` runs sequentially per clip inside the ~120 MB extension memory
    budget: samples up to `24` `160x160` frames inside `autoreleasepool` for Vision face capture
    quality / rectangles / attention saliency + luminance and `VNTranslationalImageRegistrationRequest`
    camera stability, plus streams 16 kHz mono Float32 PCM (`4096`-sample chunks, max `120s`) for
    RMS loudness and Apple's `SoundAnalysis` classifier (`SNClassifySoundRequest`, `.version1`)
    boosting laughter, cheering, applause, singing, speech, children, shouts, and music.
  - `ClipHighlightProfile.bestWindow(targetDuration:)` scans `0.25s` increments with a `0.72`
    boundary penalty on the first/last `0.75s` (when slack `>= 2.0s`) and a subtle center
    tie-breaker. Static photos shorten from `4.0s` to `3.0s` only when Highlight Mode is `3 seconds`
    (remaining `4.0s` for `5 seconds`, `10 seconds`, and `Off`).
  - Manual trims (`manualTrimRange`) always take precedence over `highlightTrimRange`, and
    **Reset Trim** restores the active highlight window. While `SmartHighlightAnalyzer` scores
    unanalyzed clips, each pending video row shows a tinted `sparkles` `Finding highlight…`
    subtitle and updates progressively as each clip finishes; kept video rows already `<=` the
    target window show `0:00–0:XX`, tail-trimmed Auto-Trim rows adjust their displayed highlight end
    timestamp alongside `0:XX trimmed`, and `Removed by Auto-Trim` rows suppress the highlight
    subtitle so both modes never conflict. Highlight-trimmed video rows bypass passthrough, update
    live previews/trim sheets, and enable **Trim and Save** on single clips.
- **Background Music Bed with Auto-Ducking (`BackgroundMusicSelection`: `None` [Default], 4 built-in moods, or custom audio file):**
  - Per-merge submenu inside the docked **Merge Options** menu (`§1`, no persistent Host App
    default). Users can pick
    `None`, one of 4 royalty-free ambient moods (*Warm Acoustic*, *Sunny Upbeat*, *Gentle Piano*,
    *Calm Ambient*), or **Choose Audio File…** via `AudioFilePickerView` (`UIDocumentPickerViewController`
    for `UTType.audio`, copied safely into `MontageInput/Music-<UUID>/` with active session heartbeat
    protection and deleted automatically when replaced, completed, or dismissed).
  - `BackgroundMusicLibrary` procedurally synthesizes 16-second loopable mono 32 kHz PCM16 `.wav`
    beds once on-device into `MontageMusicCache` (excluded from iCloud backups) with 25 ms loop-edge
    crossfades so zero large bundled audio assets are shipped.
  - `BackgroundMusicVocalDetector` streams foreground audio sequentially (16 kHz mono Float32
    PCM + `SNClassifySoundRequest` v1) to detect speech, laughter, cheering, and loud foreground
    audio. `BackgroundMusicDuckingPlanner` builds strictly non-overlapping `AVAudioMix` volume
    ramps with `0.25s` fade-in, `0.25s` pre-roll ducking (`0.22` -> `0.065`), `0.75s` hold, `1.0s`
    gap bridging, `0.60s` release, and a clean `1.5s` end fade-out (rising to `0.35` on silent or
    photo-only montages). Enabling Background Music bypasses passthrough and updates live
    `MontagePreviewView` playback.
- **Saved Merge Presets (`MergePreset` & `PresetAudioStore`):**
  - Captures every preference offered in Montage: name, Clip Order, Transition Style, Highlight
    Mode, Background Music (built-in mood or custom audio file), Date and Location Stamps, Blurred
    Background Fill, Auto-Trim + Trim Interval, and Post-Merge Source Cleanup.
  - Managed exclusively inside the Host App's **Merge Presets** section (**New Preset** ->
    `PresetEditorView`, creating/editing/deleting presets). Custom audio files are copied into
    backup-excluded `MontagePresetAudio/` inside the App Group container using relative filenames
    (never absolute container paths) and pruned automatically when replaced or deleted.
  - In the Share Sheet, the **Preset** row sits directly above the `[Merge Options] + [Save]` row
    and is **hidden whenever no saved presets exist** to keep the UI minimal. Switching back to
    **None** resets every per-merge control—including canonical selection order, date and location
    stamps, highlight trims, background music, and Auto-Trim—back to the current Host App defaults.
- **Native Apple Shortcuts (`AppIntents` — `Merge Media`):**
  - Pure input-to-output `MergeMediaIntent` (`iOS 16+`, `MontageShortcutsProvider` on `iOS 17+`
    under `Montage/MontageShortcuts.swift`, never linked into `ShareExtension`) accepting
    `[IntentFile]` media plus an optional `ShortcutPresetEntity` and per-run overrides (Clip Order,
    Transition Style, Highlight Mode, Background Music, Blurred Background Fill, Date and Location
    Stamps, and Auto-Trim).
  - Runs `VideoMergeEngine.runHeadlessShortcutMerge(...)` on-device (handling video, `.pvt` Live
    Photo bundles, and static photos with Ken Burns), **embeds the first clip's QuickTime creation
    date and ISO 6709 GPS coordinates directly inside the exported `.mov`**, deletes temporary
    input copies immediately, and returns the `.mov` `IntentFile` (`removedOnCompletion = true`)
    with **zero Photo Library writes or source asset deletions**.
- **Rationale:** Lets parents mix still photos, surface the best moments, add auto-ducked background
  music, reuse saved presets, and automate merges via Apple Shortcuts without manual timelines or
  adding clutter to a lightweight Share Extension.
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
