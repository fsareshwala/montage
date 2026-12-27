# Montage — Feature Ledger & Provenance

Repo-root-relative specs, defaults, rationale, and file maps (`AGENTS.md §2–§4`).

## Implemented Features

### 1. Share Sheet and In-App Clip Ordering, Removal, Mute, Add, Preview, and Merging

- Photos Share Extension (`AGENTS.md §3`) + **Select Videos to Merge** (`VideoLibraryPickerView`,
  `selection = .ordered`, `preferredAssetRepresentationMode = .current` -> `ShareExtensionView`,
  `origin = host_app`). `ShareExtensionViewModel` token-guards callbacks;
  `refreshSettingsFromForeground` reloads `AppSettings`, resolves PhotoKit/Slo-Mo, clears
  access-denied banners, keeps preset + overrides unless deleted in Host App
  (`selectPreset(withID: nil)` resets to `None`/Host defaults, clearing overrides/staged audio).
  `isInteractionDisabled` gates mutations/Save during picker, audio-import, preview, `ClipTrimView`
  (`trimmingClip != nil`), clip-add, merge/completion; `isAnalyzingHighlights` gates Save (hides
  single-clip notices) without blocking curation. Toolbar **Cancel** stays active until
  `.completed`; `blocksInteractiveDismissal` blocks pull-to-dismiss through `1.1s` **Saved to
  Photos** hold.
- Accepts 1–30 videos, **Live Photos**, **static photos** (`§11`;
  `NSExtensionActivationSupportsMovieWithMaxCount`/`NSExtensionActivationSupportsImageWithMaxCount`
  = `30`; `PHPickerFilter.any(of: [.videos, .livePhotos, .images])`): extracts `PHLivePhoto` `.mov`
  (`.fullSizePairedVideo`/`.pairedVideo`, authorized `PHAsset` + iCloud fallback), creates
  `4.0`-second Ken Burns slides (`§11`), skips trackless files uncounted, caps at 30.
- `.insetGrouped` `UICollectionView` (`ClipListCollectionView`) under **Video Clips** (no footer;
  **Selected Clip** sans drag handles for 1 clip): `UICellAccessory.reorder(displayed: .always)`
  (2+), `+ Add` header (`44x44pt` `MinimumHitAreaButton` < 30, inline **Add Video** pill on notices),
  thumbnails, durations, capture-time subtitles, summary pill (`▶ N clips · 0:XX`), footer pairing
  **Merge Options** (`slider.horizontal.3` `Menu`, badge count including audio import/highlights:
  **Highlight Mode**/`Highlight: <mode>`, **Background Music**/`Music: <name>`, **Date and Location
  Stamps**, `Auto-Trim (<5|15|30>-second)`) beside **Merge and Save** (2+) or **Trim and Save** (1
  clip via Auto-Trim `§6`, manual trim, video Highlight Mode `§11`), + **Preset** row above
  `[Merge Options] + [Save]` when `!savedPresets.isEmpty` (overrides layer over active
  `selectedPresetID`).
- **Removal:** Partial/full swipe **Remove**, context **Remove Clip**, VoiceOver **Remove** delete
  staged files, update `§2`/`§6` warnings live, show **No Clips Remaining** (**No Videos Found** on
  empty load) + **Close**.
- **Preview, trim, mute:** `UIContextMenuConfiguration` (outside drag handles) zooms thumbnail to
  `.dark` `320x460pt`-capped `ClipPreviewViewController` (`AVQueuePlayer` + `AVPlayerLooper` +
  `AVPlayerLayer`, `1.0s` buffer, `0.12s` fade-in, Slo-Mo `§2`, Ken Burns `§11`, active trim loop,
  immediate teardown): **Trim Clip…** (disabled if `untrimmedDuration <= 1.01s`; `ClipTrimView`
  seeds `activeTrimRange`—inheriting `highlightTrimRange`—`ClipTrimTrack`, `<= 8` `120x120` thumbs,
  `1.0s` min, tenths, VoiceOver `0.5s` steps, coalesced seeks, **Reset Trim**; kept duration becomes
  headline + `0:XX–0:YY` scissors badge or tenths `0:XX.X–0:YY.Y`), **Reset Trim**, **Mute
  Clip**/**Unmute Clip** (VoiceOver `"Trim Clip"`, `"Reset Trim"`, `"Mute"`/`"Unmute"`, `"Remove"`;
  `Muted` omits audio). Photos show `Photo`, omit Trim/Mute.
- **Whole-montage preview:** Summary pill opens `.dark` `MontagePreviewView`
  (`AVPlayerViewController`, PiP off) via `VideoMergeEngine.makePreviewComposition` (`1.5s` buffer;
  `AVComposition` + `AVVideoComposition` + `AVAudioMix`, trims, Ken Burns, Blurred Fill/black bars,
  Stamps, auto-ducked Music, `trimCompositionToExportRange` + `forwardPlaybackEndTime` cut, pausing +
  rewinding to `.zero` on end)—zero export, smooth full-screen, teardown-before-rebuild on
  `PreviewInputs` changes (unchanged returns untouched; exits full-screen to **Preview Unavailable**
  on error sans `.task` loops).
- **Staging & cleanup:** `MontageInput`/`MontageExports` (`AGENTS.md §3`), grapheme stems (`<= 64`
  UTF-16/`<= 120` UTF-8, `<` `NAME_MAX`/`PATH_MAX`), leading dot strip, container check (`.mov` on
  `.hidden`, `2026.12.19`, `clip.v1`; `.avi`/`.ts` kept on fallbacks + long `ClipItem.filename`;
  stemless leading-dot names yield `ClipItem.filename = nil`), immediate delete on
  complete/cancel/error/dismiss (`deinit`), `60s` `.montage-session-heartbeat` paused in background,
  `>1h` sweep on `MontageApp` launch/load (`AGENTS.md §3`).
- **Rationale:** In-app launching avoids Share Sheet friction/upfront Photo prompts; context actions
  + zero-export previews fit the extension RAM ceiling.
- **Files:** `ShareExtension/` (`Info.plist`, `ShareExtension.entitlements`,
  `ShareViewController.swift`), `Montage/` (`ContentView.swift`, `MontageApp.swift`), `Shared/`
  (`ShareExtensionView.swift`, `ClipListCollectionView.swift`, `VideoLibraryPickerView.swift`,
  `AudioFilePickerView.swift`, `MontagePreviewView.swift`, `ClipTrimView.swift`,
  `ShareExtensionViewModel.swift`, `ClipListRowViews.swift`, `ClipPreviewViewController.swift`,
  `BlurredFillVideoCompositor.swift`, `AppSettings.swift`, `MergePreset.swift`,
  `BackgroundMusicBed.swift`, `SmartHighlightAnalyzer.swift`, `ClipItem.swift`,
  `VideoMergeEngine.swift`, `MediaCompatibility.swift`, `UICompatibility.swift`,
  `AnalyticsService.swift`), `ios-shared` (`UICompatibility`),
  `TestSupport/TestVideoFixtureFactory.swift`, `MontageTests/` (`CompatibilityLayerTests.swift`,
  `MergeConfigurationAndClipTests.swift`, `ShareExtensionConfigurationTests.swift`,
  `ShareExtensionViewModelTests.swift`, `VideoMergeEngineTests.swift`, `AnalyticsTests.swift`,
  `TestHelpers.swift`), `MontageUITests/` (`HostAppUITests.swift`, `PhotosShareSheetUITests.swift`,
  `UITestHelpers.swift`).

### 2. Mixed Orientation Normalization, Slo-Mo Ramps, HDR/SDR Color Fidelity, Loud-Outlier Audio Leveling, & Passthrough Fast Path

- Reads `preferredTransform`, `naturalSize`, format descriptions per `AVAsset`; locks `renderSize` to
  Clip 1 even dims (`1080x1920` if `< 2px`), aspect-fits sans crop/rotation, quantizes fps up to
  `60` (`{24, 25, 30, 50, 60}`, `< 22` -> `30` fps, `600` Hz) across kept Auto-Trim clips (`§6`),
  extends final `AVVideoComposition` instruction to `composition.duration`.
- **Blurred background fill (Host Default: ON):** `blurredBackgroundFillEnabled` ON renders
  `BlurredFillVideoCompositor` (`<= 320px`, `0.78`-dimmed blur, `blurRadiusFraction = 0.045`,
  `CIFormat.RGBAh`) across cuts, transitions, `HDR` (`Rec. 2020 HLG`)/`SDR` (`Rec. 709`), previews
  (`AGENTS.md §3`); uniform/Auto-Trim-excluded merges bypass; OFF uses black bars.
- **Slo-Mo ramps:** Resolves unbaked PhotoKit `.videoHighFrameRate` (`>= 90` fps) `AVComposition`
  (`TimeScaledSegment`)—including HFR sans `PHPicker` ID whose raw capture `<` `PHAsset.duration`
  (segment sum `<= 0.4s` skips baked Slo-Mo)—clamps/slices across `ClipItem` (remaps trims on
  unlock), scales video + audio via `scaleTimeRange`. Save/foreground grants reconcile durations in
  `ShareClipListState` so new `§6` warnings pause.
- **HDR/SDR:** `VideoColorProfile` classifies `HLG`/`PQ` `HDR` vs `SDR` via `CMFormatDescription`
  across kept clips (`§6`); mixed HDR+SDR blocks passthrough, exporting Rec. 2020 HLG via
  `AVAssetExportPresetHEVCHighestQuality` (`perFrameHDRDisplayMetadataPolicy = .propagate` on
  `.hdrHLG`/`.automatic`, `.generate` on `.sdrBT709`, `iOS 17+`; `AVVideoComposition.Configuration`
  `iOS 26+`), tone-mapping `.sdrBT709` on 8-bit H.264 fallbacks (`AGENTS.md §3`).
- **Loud-outlier audio leveling (always on):** Streams 16 kHz mono Float32 PCM (16 KB chunks, `60s`
  max/clip, `-60 dBFS` gate) for gated 400 ms RMS across `>= 2` kept unmuted clips; spreads
  `<= 6.0` dB stay `1.0`, `> 6.0` dB pulls clips `> 3.0` dB above lower median by
  `min(6.0, excess)` (`-6.0` dB max) via `AVAudioMix` (15 ms ramps, max 25% clip length).
- **Date and location stamps (Host Default: OFF, override `§1`):** `dateAndLocationStampsEnabled` ON
  renders `ClipStampRenderer` bottom-left translucent white pill (`1.0` scale, 32-entry cache, skips
  empty) with date/place (`ReverseGeocoderCompatibility`: `MKReverseGeocodingRequest` iOS 26+,
  `CLGeocoder` iOS 15–25; 128-entry `0.01°` cache, `2.5s` timeout) via
  `BlurredFillVideoCompositor`, keeping black bars if blurred fill OFF.
- **Passthrough fast path:** Needs 2+ video clips, Clip 1 even `naturalSize` (`>= 2x2`), single
  `CMFormatDescription`/track, matching `naturalSize` (`<= 1.0px`), `preferredTransform` (`<= 0.001`),
  codec, `VideoColorProfile`, audio presence/codec (all-muted eligible; partial mute blocks),
  `TransitionStyle.none`, no photos, Slo-Mo, trims, custom compositor, music, leveling, or Auto-Trim
  cut; preserves transform, falls back per `AGENTS.md §3`.
- **Warning & self-sizing:** `ClipOrientationAudit` checks clips vs Clip 1 (`portrait`, `landscape`,
  `square`): Clip 1 gray reference badge, amber **Incompatible Orientations** banner, amber row
  highlights stacking with `§6`. `ClipListCollectionViewController` sets
  `UICollectionView.selfSizingInvalidation = .enabledIncludingConstraints` (`iOS 16+`), scopes
  `reconfigureItems` + layout invalidation, `.required` vertical priorities on `ClipRowContentView`.
- **Rationale:** Normalizes mixed camera-roll formats on demand while keeping uniform batches
  lossless; lower-median anchoring prevents one quiet clip from muffling speech.
- **Files:** `Shared/` (`BlurredFillVideoCompositor.swift`, `VideoMergeEngine.swift`,
  `MediaCompatibility.swift`, `ClipItem.swift`, `ClipPreviewViewController.swift`,
  `MontagePreviewView.swift`, `ClipListRowViews.swift`, `ShareExtensionView.swift`,
  `ShareExtensionViewModel.swift`, `ClipListCollectionView.swift`, `AppSettings.swift`),
  `Montage/ContentView.swift`, `ios-shared` (`UICompatibility`), `MontageTests/`
  (`CompatibilityLayerTests.swift`, `MergeConfigurationAndClipTests.swift`,
  `ShareExtensionViewModelTests.swift`, `VideoMergeEngineTests.swift`, `AppSettingsTests.swift`,
  `HostAppPresentationTests.swift`, `AnalyticsTests.swift`), `MontageUITests/HostAppUITests.swift`.

### 3. Configurable Clip Transitions (Host App Setting)

- Host `Picker`: `None` [Default], `Cross Dissolve`, `Dip to Black`, `Slide` (`0.5`s fixed, cap
  `0.45 * min(clipA, clipB)`, `600` Hz quantized on A/B `AVMutableCompositionTrack` lanes, audio
  crossfades, `BlurredFillVideoCompositor`; holds covered incoming layers at `1.0` opacity under
  `Cross Dissolve` to prevent dark dips).
- **Rationale:** Optional polish sans duration knobs; instant cuts stay default for speed.
- **Files:** `Montage/ContentView.swift`, `Shared/` (`AppSettings.swift`,
  `BlurredFillVideoCompositor.swift`, `VideoMergeEngine.swift`, `MediaCompatibility.swift`,
  `MontagePreviewView.swift`, `AnalyticsService.swift`), `MontageTests/VideoMergeEngineTests.swift`,
  `MontageTests/` (`MergeConfigurationAndClipTests.swift`, `AppSettingsTests.swift`,
  `AnalyticsTests.swift`), `MontageUITests/HostAppUITests.swift`.

### 4. Automatic Date and Location Preservation (Always On)

- Copies Clip 1 `creationDate`/`location` onto `PHAssetCreationRequest`, file attrs, `.mov` QuickTime
  metadata (`VideoMergeEngine.makeQuickTimeExportMetadata`: `.quickTimeMetadataCreationDate`,
  `.quickTimeMetadataLocationISO6709`—decimal/`DDMM`/`DDMMSS` in `parseISO6709Location`—including
  Shortcuts `§11`; **Settings** footer). Matches `PHAsset`s via `PHPicker` IDs, ±30s date windows,
  or fallback queries (`250` cap each: duration-scoped `.video` `[±0.6s]` + HFR `[d-0.6, d*9+0.6]`,
  newest `.photoLive` if unresolved `<= 6.0s`, newest non-Live `.image`
  `!mediaSubtypes.contains(.photoLive)` via `StaticPhotoVideoExtractor` EXIF/TIFF/GPS). Ranks
  `hasNameMatch` above score (`>= 40`, timestamp/duration/aspect tie-breaks), keeps unnamed Live
  Photos eligible, reuses claimed duplicates only when verified (no unnamed Limited Access
  duplicates; allows `<= 1.0`s/`<= 0.15s` Full Access matches, `trim.<UUID>` `suggestedName` stems,
  adjusted dates, mixed batches, save-time grants).
- **Rationale:** Prevents "today" stamps/lost GPS; Photos supports later edits.
- **Files:** `Shared/` (`ClipItem.swift`, `MediaCompatibility.swift`, `VideoMergeEngine.swift`,
  `ShareExtensionViewModel.swift`), `Montage/ContentView.swift`, `MontageTests/`
  (`CompatibilityLayerTests.swift`, `VideoMergeEngineTests.swift`,
  `ShareExtensionViewModelTests.swift`, `ShortcutMergeTests.swift`).

### 5. Post-Merge Source Clip Cleanup with Favorites & Album Protection (Host App Setting — Default: OFF)

- Post-save (never Shortcuts `§11`), `SystemPhotoLibraryController.deleteSourceAssets` +
  `VideoMergeEngine.deletableSourceAssetIdentifiers` call `PHAssetChangeRequest.deleteAssets(_:)`
  for resolved contributors—excluding 100%-trimmed Auto-Trim clips (`§6`), unresolvable Limited
  Access `PHPicker` IDs, `asset.isFavorite`,
  `PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil)` (skips if
  all protected; decline/error logs `.sourceCleanupPrompted`, completes save). Host tints `trash`
  `.red`.
- **Rationale:** Opt-in library cleanup without risking favorites/albums.
- **Files:** `Montage/ContentView.swift`, `Montage/MontageShortcuts.swift`, `Shared/`
  (`AppSettings.swift`, `ShareExtensionViewModel.swift`, `VideoMergeEngine.swift`,
  `AnalyticsService.swift`), `MontageTests/` (`HostAppPresentationTests.swift`,
  `ShareExtensionViewModelTests.swift`, `VideoMergeEngineTests.swift`, `AppSettingsTests.swift`,
  `ShortcutMergeTests.swift`, `AnalyticsTests.swift`).

### 6. Auto-Trim to Fixed Intervals (Host App Setting — Default: OFF)

- Host toggle (+ `Auto-Trim (<5|15|30>-second)` in **Merge Options** `§1`) cutting outputs to
  nearest completed interval (`5 seconds`, `15 seconds`, `30 seconds` [Default], via
  `autoTrimTolerance` + `600` Hz across UI/`VideoMergeEngine`) with `0.3s` fade-out; `< 1`-interval
  clips untouched.
- **Badges & warnings:** `ClipTrimImpact` adds monospaced scissors badge (`0:XX trimmed`,
  `< 0:01 trimmed`, `Removed by Auto-Trim`: gray `<= 50%`, amber highlight + badge `> 50%`, `100%`,
  single-clip trims). `ClipTrimAudit` stacks amber **Heavy Auto-Trim** / **Clip Will Be Cut Out** /
  **Clips Will Be Cut Out** banner when any clip loses `> 50%`/`100%`, reporting trimmed,
  before/after, extra needed (`+0.5s` transition allowance if active), pointing to `"Options below"`.
- **Single-clip trim:** Enables **Trim and Save** (**Single Clip Trim** banner) when 1 clip exceeds
  interval with Auto-Trim ON—or unresolved HFR under `.notDetermined`/new access whose `9.0x` stretch
  >= `interval + autoTrimTolerance` (`interval + 0.01s`, reconciled via `prepareClipsForMerge`
  `§2`)—else shows notice unless manual (`§1`)/video Highlight Mode (`§11`) trim active.
- **Rationale:** Uniform lengths without silent cuts, mental math, or duplicate pills.
- **Files:** `Montage/ContentView.swift`, `Shared/` (`AppSettings.swift`, `ClipItem.swift`,
  `ClipListRowViews.swift`, `VideoMergeEngine.swift`, `ShareExtensionViewModel.swift`,
  `ShareExtensionView.swift`, `ClipListCollectionView.swift`, `MontagePreviewView.swift`,
  `BlurredFillVideoCompositor.swift`, `AnalyticsService.swift`), `MontageTests/`
  (`MergeConfigurationAndClipTests.swift`, `CompatibilityLayerTests.swift`,
  `ShareExtensionViewModelTests.swift`, `VideoMergeEngineTests.swift`, `AppSettingsTests.swift`,
  `HostAppPresentationTests.swift`, `AnalyticsTests.swift`), `MontageUITests/` (`HostAppUITests.swift`,
  `PhotosShareSheetUITests.swift`).

### 7. Host App Photo Access Status, Rating Prompt, About, and Other Apps Sections

- Defers Photo permission until Save; Host `Form` order: intro -> conditional **Status**
  (`PhotoAccessPresentation` hides `.notDetermined`/`.authorized`; guidance + **Open Settings** on
  `.limited`/`.denied`, lock on `.restricted`) -> conditional `RatingPromptCardView` -> **How It
  Works** (3 `QuickGuideStep` rows + **Select Videos to Merge**) -> **Merge Presets** -> **Settings**
  -> **About** -> **Other Apps from the Developer**.
- **Rating card (`RatingPromptCardView` & `RatingPromptStore`, `ios-shared` `AppRating`):**
  `ShareExtensionViewModel.startMerge` increments `completedMergeCount` in App Group `UserDefaults`
  (never Shortcuts `§11`; host dismissal refreshes immediately); at `completedMergeCount >= 3` and
  `!isRatingPromptDismissed`, `ContentView` shows card (**Rate on App Store** ->
  `HostAppContent.writeReviewURL` via `DeveloperAppsCatalog.app() ?? .montage` /
  `DeveloperAppInfo.writeReviewURL` (`?action=write-review`), dismisses, logs
  `.ratingPromptAction(action: .rateTapped, ...)`; **Not Now**/`xmark` dismisses, logs
  `.ratingPromptAction(action: .dismissed, ...)`).
- `About`: `Privacy Policy`, `Rate on the App Store` (-> `HostAppContent.writeReviewURL`, dismisses
  `RatingPromptStore`, logs `.aboutActionTapped(.rateApp)`), `Share Montage` (->
  `HostAppContent.appStoreURL` from `DeveloperAppInfo.montage`), `Bugs or Feature Requests`,
  `Source Code` (`Color.primary` titles + accent icons); `Other Apps from the Developer`:
  `Forecash`, `Clean Dial`. `PrivacyPolicyView.policyText` (verbatim-synced with `PRIVACY.md` in
  `HostAppPresentationTests`) covers on-device processing, App Group storage (`§1`, `§7`, `§11`),
  `PHPicker`/PhotoKit matching/`§5` protections, MIT source, `§9` relay + Google Privacy Policy,
  links.
- **Rationale:** Satisfies Guideline 5.1.1(iv) without pressuring Limited Access users, stops `.primary`
  from inheriting `Button`/`ShareLink` tint vs `NavigationLink` in `Form`, avoids Share Extension
  `requestReview`/URL sandbox blocks while keeping `1.1s` dismiss.
- **Files:** `Montage/` (`ContentView.swift`, `PrivacyPolicyView.swift`), `Shared/`
  (`AppSettings.swift`, `ShareExtensionViewModel.swift`, `AnalyticsService.swift`,
  `UICompatibility.swift`), `PRIVACY.md`, `MontageTests/` (`AppSettingsTests.swift`,
  `CompatibilityLayerTests.swift`, `HostAppPresentationTests.swift`,
  `ShareExtensionViewModelTests.swift`, `AnalyticsTests.swift`), `MontageUITests/HostAppUITests.swift`,
  `ios-shared` (`AppRating`, `OtherApps`, `UICompatibility`).

### 8. Automated Release Versioning & App Store Connect Submission

- Manual `workflow_dispatch` (`AGENTS.md §2`: `patch`/`minor`/`major`/`resubmit`, `whats_new`,
  `custom_version`, `dry_run`): validates ASC secrets, syncs `MARKETING_VERSION` across `Montage` +
  `ShareExtension`, commits, tags `ios/vX.Y.Z`, creates GitHub Release + ASC version/What's New,
  awaits `VALID` Xcode Cloud build, attaches, submits; `resubmit` checks editable/rejected version,
  recreates release + tag, resolves `REJECTED` `reviewSubmissionItem`s in `UNRESOLVED_ISSUES`,
  resubmits.
- **Rationale:** Shares one pipeline across Montage, Clean Dial, ForeCash.
- **Files:** `.github/workflows/release.yml`, `fsareshwala/ios-shared`
  (`.github/actions/ios-release/action.yml`, `.github/actions/ios-release/asc_release.py`),
  `montage.xcodeproj/project.xcproj`, `montage.xcodeproj/xcshareddata/xcodecloud/manifest.json`.

### 9. Anonymous Usage Analytics & Share Extension App Check Relay

- Links `FirebaseAnalyticsCore` + `FirebaseAppCheck` (`AppAttestProvider`,
  `com.apple.developer.devicecheck.appattest-environment = production`; `AppCheckDebugProvider` in
  Simulator) only in `Montage` (no IDFA/AdSupport, ads, ATT; `NSPrivacyTracking` = `false`):
  `FirebaseAnalyticsLogger` installs `MontageAppCheckProviderFactory` before
  `FirebaseApp.configure()`, checks `GoogleService-Info.plist` via `FirebaseConfigurationValidator`,
  enables `DEBUG` only with `-FIRDebugEnabled`/`-FIRAnalyticsDebugEnabled`, forces `Release` ON.
- `AnalyticsRelayCredentialPublisher` writes App Check token (7-day TTL, `60s` `tokenExpiryMargin`),
  `Analytics.appInstanceID()`, foreground `Analytics.sessionID` (`30m` timeout, retry),
  `GOOGLE_APP_ID` to App Group `UserDefaults` (`analyticsRelay.*`), clearing stale/disabled tokens.
- `ExtensionAnalyticsLogger` (`ShareExtension` + `ShortcutMergeRunner` when
  `!FirebaseAnalyticsLogger.isConfigured`) posts batches (`<= 25` events + staged `user_properties`,
  `<= 16 KiB`) via ephemeral `URLSession` (`AnalyticsRelayDispatcher`) in `performExpiringActivity`
  (`4s` timeout) to `https://us-central1-montage-91827.cloudfunctions.net/collect` (`relay/`,
  `MP_API_SECRET` in Secret Manager; `relay/release.sh` runs Node tests, Swift/JS parity,
  `no-cloud-run-request-logs` excluding `run.googleapis.com%2Frequests`, 1-day Artifact Registry
  cleanup, `405`/`401` smoke). Relay verifies `X-Firebase-AppCheck`, allowlists (29 events, 9 user
  properties—parity-tested via `relay.js` bundled in `MontageTests`—`[-71h, +5m]` timestamps, `120`
  events/min per `app_instance_id`), logs no bodies/IDs/tokens/IPs, truncates IPs (`/24` IPv4, `/48`
  IPv6) for coarse GA4 geolocation.
- Offline/unauthenticated/failed/expiring events spool to `AppGroupAnalyticsQueue`
  (`MontageAnalyticsQueue`, 500 cap) + schedule `BGAppRefreshTaskRequest`
  (`com.sareshwala.faraaz.montage.analytics-flush`, `>= 15m` delay) for non-`screen_view` records;
  `Montage` drains on launch, `scenePhase` `.active` (restoring host `screen_view`), background
  refresh (leaving `screen_view` on disk, awaiting Firebase barrier).
- User properties (9): `pref_clip_order`, `pref_transition_style`, `pref_blurred_fill`,
  `pref_stamps_enabled`, `pref_auto_trim`, `pref_trim_interval`, `pref_highlight_mode`,
  `pref_source_cleanup`, `photo_auth_status`. Events (29): host UI/presets/Shortcuts, sheet
  opens/origins/timings/dismissals (`static_photo_count`, `highlight_mode`), warnings (`orientation`,
  `heavy_trim`, `single_clip_trim`), curation/trims/previews/Presets/Highlight Mode/Background
  Music/Auto-Trim, merge starts/outcomes (`passthrough`/`highest_quality`/`1080p`, fallback,
  latency, trimmed duration, blurred fill, stamps, manual trims, `used_preset`, date/location flags
  sans values/GPS), cleanup, sanitized errors. `Shared/PrivacyInfo.xcprivacy` declares unlinked
  `ProductInteraction`, `CoarseLocation`, `DeviceID`, `PerformanceData`, `OtherDiagnosticData` +
  Required Reason APIs (`UserDefaults`, `FileTimestamp`, `SystemBootTime`), mirrored in `PRIVACY.md`,
  `PrivacyPolicyView`, `README.md`.
- **Rationale:** Keeps same-day user/session/extension attribution on one `app_instance_id` without
  shipping `api_secret`, linking Firebase into `ShareExtension.appex`, or dropping offline events.
- **Files:** `Shared/` (`AnalyticsRelay.swift`, `AnalyticsService.swift`, `AppSettings.swift`,
  `ShareExtensionViewModel.swift`, `VideoMergeEngine.swift`, `PrivacyInfo.xcprivacy`), `Montage/`
  (`AnalyticsRelayCredentialPublisher.swift`, `FirebaseAnalyticsService.swift`, `MontageApp.swift`,
  `Montage.entitlements`, `MontageShortcuts.swift`, `Info.plist`, `ContentView.swift`,
  `PrivacyPolicyView.swift`), `relay/` (`firebase.json`, `.firebaserc`, `README.md`, `release.sh`,
  `functions/`), `GoogleService-Info.plist`, `PRIVACY.md`, `README.md`,
  `montage.xcodeproj/project.xcproj`, `MontageTests/` (`AnalyticsTests.swift`,
  `HostAppPresentationTests.swift`, `ShareExtensionConfigurationTests.swift`,
  `ShortcutMergeTests.swift`).

### 10. Default Clip Order (Host App Setting — Default: `Selection Order`)

- Host `Picker`: `Selection Order` [Default] or `Chronological` (`ClipOrder.sorted(_:)`), sorting
  initial clips oldest-to-newest by `creationDate` (selection tie-break; untimestamped appended),
  appending `+ Add` picks at end, preserving order across foreground PhotoKit resolution or Host
  edits unless switching Share Sheet presets (`§11`) from canonical selection ranks.
- **Rationale:** Photos emits `NSItemProvider` items in tap order; opt-in sorting restores timeline
  order without overriding tap order.
- **Files:** `Montage/ContentView.swift`, `Shared/` (`AppSettings.swift`, `ClipItem.swift`,
  `ShareExtensionViewModel.swift`, `AnalyticsService.swift`), `MontageTests/` (`AppSettingsTests.swift`,
  `AnalyticsTests.swift`, `HostAppPresentationTests.swift`, `ShareExtensionViewModelTests.swift`),
  `MontageUITests/HostAppUITests.swift`.

### 11. Static Photos with Ken Burns Motion, Smart Highlight Mode, Background Music with Auto-Ducking, Saved Merge Presets, & Native Apple Shortcuts

- **Static photos with Ken Burns (`4.0`-second slide, always on):** `VideoLibraryPickerView` uses
  `.any(of: [.videos, .livePhotos, .images])`. `StaticPhotoVideoExtractor` downsamples via ImageIO
  in `autoreleasepool` (`<= 240px` thumb, `<= 512px` Vision, `128px` min short edge to `<= 1920px`
  even `>= 64x64` carrier), extracts EXIF/TIFF/GPS, runs `VisionPhotoSubjectAnalyzer`
  (`VNDetectFaceRectanglesRequest` -> `VNGenerateAttentionBasedSaliencyImageRequest` -> center), writes
  silent `1 fps` `max(2, round(duration))`-frame (4-frame default) H.264 `.mov` carrier
  (`AGENTS.md §3`). `KenBurnsMotionSpec` alternates zoom-in/out (`1.01`–`1.09x`), panning to
  off-center subjects (`hypot >= 0.04`) or drifting diagonally (`±0.06` x, `-0.03` y) when centered,
  in `BlurredFillVideoCompositor` (`containsTweening = true`) for exports/previews; single photos
  need `>= 2` items (`§1`).
- **Smart Highlight Mode (`HighlightMode`: `Off` [Default], `3 seconds`, `5 seconds`, `10 seconds`):**
  - Host **Settings** inline `Menu` (`SettingPickerRow`: Default Clip Order -> Transition Style ->
    Highlight Mode -> Date and Location Stamps -> Blurred Background Fill -> Auto-Trim to Fixed
    Intervals -> [conditional Trim Interval] -> Post-Merge Source Cleanup) + **Merge Options** (`§1`).
  - `SmartHighlightAnalyzer` scores sequentially under ~120 MB (caches `ClipHighlightProfile` in
    session, invalidates on Slo-Mo unlock though not mute toggles): up to `24` `160x160` frames in
    `autoreleasepool` (`VNDetectFaceCaptureQualityRequest` -> `VNDetectFaceRectanglesRequest` ->
    `VNGenerateAttentionBasedSaliencyImageRequest` + luma, `VNTranslationalImageRegistrationRequest`
    stability) blended (`0.48`/`0.22`/`0.30`, or `0.68`/`0.32` muted/silent) with 16 kHz mono
    Float32 PCM (`4096` chunks, `120s` max) RMS + `SoundAnalysis` (`SNClassifySoundRequest`
    `.version1`, `confidence >= 0.15`) boosts (laughter, cheering, applause, singing, speech,
    children, shouts, music).
  - `ClipHighlightProfile.bestWindow(targetDuration:)` scans `0.25s` steps (`0.72` penalty on
    first/last `0.75s` when slack `>= 2.0s`, center tie-break); single-clip **Trim and Save** needs
    `untrimmedDuration > target + 0.01s`; photos shorten to `3.0s` only for `3 seconds` (`4.0s`
    else). `manualTrimRange` overrides `highlightTrimRange` (**Reset Trim** restores); pending rows
    show `sparkles` `Finding highlight…`, clips `<=` target show `0:00–0:XX`, Auto-Trim cuts adjust
    displayed end alongside `0:XX trimmed`, `Removed by Auto-Trim` hides badge.
- **Background Music (`BackgroundMusicSelection`: `None` [Default], 4 moods, custom file):**
  - **Merge Options** submenu (`§1`; no Host default): `None`, 4 procedural 16s mono 32 kHz PCM16
    `.wav` moods (*Warm Acoustic*, *Sunny Upbeat*, *Gentle Piano*, *Calm Ambient*) cached by
    `BackgroundMusicLibrary` in `MontageMusicCache` (`25 ms` crossfade), or **Choose Audio File…**
    (`AudioFilePickerView` / `UIDocumentPickerViewController` `UTType.audio` ->
    `StagedAudioFileImporter` in heartbeat-protected `MontageInput/Music-<UUID>/`, `>= 0.25s`,
    `m4a`/`mp3`/`wav`/`aac`/`caf`/`aiff`/`aif`/`flac` else `m4a`, `<= 48`-char display name, prunes
    `-Inbox`, deletes on replace/complete/dismiss).
  - `BackgroundMusicVocalDetector` streams foreground audio (16 kHz mono Float32 PCM scaled by
    `linearGain`, `120s` max/clip + `SNClassifySoundRequest` `.version1` `confidence >= 0.18`,
    triggering at `>= -22 dBFS` or `>= -40 dBFS` gated speech/laughter/cheering/applause/singing/
    shouting/crying/gasping/children); `BackgroundMusicDuckingPlanner` builds `AVAudioMix` ramps
    (`0.25s` fade-in, `0.25s` duck `0.22` -> `0.065`, `0.75s` hold, `1.0s` bridge, `0.60s` release,
    `1.5s` fade-out; `0.35` silent).
- **Saved Merge Presets (`MergePreset` & `PresetAudioStore`):** Captures name (`<= 40` chars), Clip
  Order, Transition Style, Highlight Mode, Music, Stamps, Blurred Fill, Auto-Trim + Interval, Source
  Cleanup. Host **Merge Presets** (**New Preset** copies `AppSettings` with `name = ""` and `.none`
  music, `" · "`-joined `summaryLine` -> `PresetEditorView`); `PresetAudioStore` stores custom audio
  in `MontagePresetAudio/` by relative filename (pruning discarded drafts/unreferenced files, `.none`
  fallback). Share Sheet **Preset** row (`§1`) applies fields or resets controls + order on **None**.
- **Native Apple Shortcuts (`AppIntents` — `Merge Media`):** Headless `MergeMediaIntent` (`iOS 16+`,
  `MontageShortcutsProvider` `"Create Montage"` phrases `iOS 17+` in `Montage/MontageShortcuts.swift`)
  taking uncapped `[IntentFile]` (URLs or `ShortcutData-<UUID>`; videos, `.pvt` Live Photos, photos
  in `MontageInput/Shortcut-<UUID>/`; read-only PhotoKit enrichment if authorized), `Preset`
  (`ShortcutPresetEntity`), 7 overrides (`Clip Order`, `Transition Style`, `Highlight Mode`,
  `Background Music`, `Blurred Background Fill`, `Date and Location Stamps`, combined `Auto-Trim`:
  `Preset or App Default` / `Off` / `5 seconds` / `15 seconds` / `30 seconds`).
  `VideoMergeEngine.runHeadlessShortcutMerge(...)` embeds Clip 1 date/GPS (`§4`), deletes temps,
  returns `Montage.mov` (`IntentFile`, `removedOnCompletion = true`) with zero Photo Library
  writes/deletions.
- **Rationale:** Mixes photos, surfaces best moments, ducks music, reuses presets, and automates via
  Shortcuts without timeline/Share Extension bloat.
- **Files:** `Montage/` (`PresetEditorView.swift`, `MontageShortcuts.swift`, `ContentView.swift`,
  `PrivacyPolicyView.swift`), `ShareExtension/Info.plist`, `Shared/` (`AppSettings.swift`,
  `MergePreset.swift`, `VideoLibraryPickerView.swift`, `AudioFilePickerView.swift`,
  `BackgroundMusicBed.swift`, `ClipItem.swift`, `SmartHighlightAnalyzer.swift`,
  `MediaCompatibility.swift`, `BlurredFillVideoCompositor.swift`, `ClipPreviewViewController.swift`,
  `MontagePreviewView.swift`, `ClipListRowViews.swift`, `ClipTrimView.swift`,
  `VideoMergeEngine.swift`, `ShareExtensionViewModel.swift`, `ShareExtensionView.swift`,
  `ClipListCollectionView.swift`, `AnalyticsService.swift`), `ios-shared` (`UICompatibility`),
  `PRIVACY.md`, `README.md`, `relay/functions/relay.js`, `MontageTests/`
  (`SmartHighlightAnalyzerTests.swift`, `BackgroundMusicTests.swift`, `MergePresetTests.swift`,
  `ShortcutMergeTests.swift`, `ShareExtensionConfigurationTests.swift`,
  `CompatibilityLayerTests.swift`, `VideoMergeEngineTests.swift`,
  `ShareExtensionViewModelTests.swift`, `AppSettingsTests.swift`, `HostAppPresentationTests.swift`,
  `AnalyticsTests.swift`), `MontageUITests/PhotosShareSheetUITests.swift`.
