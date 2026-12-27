# Montage — Agent & Architecture Guide

## 1. Product Vision & User Intent

**Montage** is a free iOS utility + Share Extension (`iOS 15.0+`) joining 10–30s clips, Live Photos,
and photos via Photos Share Sheet, host app, or Shortcuts—no timelines, ads, subscriptions, or IAPs.

## 2. Project Identifiers & Targets

- **Targets (`montage.xcodeproj/project.xcproj`):** `Montage` (`com.sareshwala.faraaz.montage`,
  `15.0`), `ShareExtension` (`com.sareshwala.faraaz.montage.share`, `15.0`) set
  `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`; `MontageTests` (`17.0`), `MontageUITests` (`XCTest`,
  `17.0`) default `nonisolated` + compile `TestSupport/`. All 4:
  `SWIFT_APPROACHABLE_CONCURRENCY = YES`, `SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY = YES`.
- **App Group:** `group.com.sareshwala.faraaz.montage` (**Signing & Capabilities**).
- **CI/CD:** `.github/workflows/release.yml` ->
  `fsareshwala/ios-shared/.github/actions/ios-release@master` (`ASC_ISSUER_ID`, `ASC_KEY_ID`,
  `ASC_PRIVATE_KEY`; `docs/FEATURES.md §8`); `relay/release.sh` (`docs/FEATURES.md §9`).

## 3. Core Architectural Invariants

- **Shared Code & Persistence:** Targets compile `Shared/` + link `ios-shared` (`AppRating`,
  `UICompatibility`); only `Montage` links `OtherApps`, `FirebaseAnalyticsCore`, `FirebaseAppCheck`.
  Prefs, `MergePreset`, `RatingPromptStore`, `analyticsRelay.*` use
  `UserDefaults(suiteName: "group.com.sareshwala.faraaz.montage")`. Backup-excluded folders:
  `MontageMusicCache/` (`.wav` beds), `MontagePresetAudio/` (relative filenames);
  `MontageAnalyticsQueue/` is unexcluded.
- **Strict UI Separation:**
  - **Share Extension & Merge Sheet:** Storyboardless `NSExtensionPrincipalClass`
    (`ShareViewController`, dict `NSExtensionActivationRule` sans
    `NSExtensionActivationSupportsAttachmentsWithMinCount`), `ShareExtensionViewModel`,
    `.insetGrouped` `ClipListCollectionView` (`docs/FEATURES.md §1`): curation, previews,
    `ClipTrimView`, warnings, conditional **Preset** (`!savedPresets.isEmpty`), **Merge Options**
    (`slider.horizontal.3` `Menu`: **Highlight Mode**/`Highlight: <mode>`, **Background
    Music**/`Music: <name>`, **Date and Location Stamps**, **Auto-Trim** as
    `Auto-Trim (<5|15|30>-second)`; `docs/FEATURES.md §1, §2, §6, §11`) beside **Merge and Save** /
    **Trim and Save**—no settings, gears, preset editors.
  - **Host App:** Grouped `Form` (`ContentView`), **Merge Presets** (`PresetEditorView`), **Select
    Videos to Merge**, headless **Apple Shortcuts** (`AppIntents`, `Montage/MontageShortcuts.swift`,
    never `ShareExtension`; uncapped -> `.mov` `IntentFile`, zero Photo
    writes/deletions/`completedMergeCount` bumps).
- **Extension Memory (~120 MB ceiling) & Export:** Caps (`maxSize <= 240x240` thumbs, `<= 120x120`
  filmstrips, `<= 160x160` highlights, `<= 320px` `BlurredFillVideoCompositor`, `<= 512px`
  `Vision` photo, `<= 1920px` 4-frame H.264 carrier); sequential `Vision`/`SoundAnalysis`/16 kHz
  mono Float32 PCM in `autoreleasepool`. Export (`docs/FEATURES.md §2`):
  `AVAssetExportPresetPassthrough` -> `AVAssetExportPresetHEVCHighestQuality` (HDR) ->
  `AVAssetExportPresetHighestQuality` -> `AVAssetExportPreset1920x1080` +
  `VideoMergeEngine.makeQuickTimeExportMetadata`; stage in
  `FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.sareshwala.faraaz.montage")`
  (`MontageInput`/`MontageExports`), delete exports in `defer` post-`PHPhotoLibrary` save, sweep
  >1h orphans on `MontageApp` launch/load via `VideoMergeEngine.cleanupStaleTemporaryFiles(...)`
  (+`temporaryDirectory`, `.montage-session-heartbeat`/active sessions) sparing `MontageMusicCache`,
  `MontagePresetAudio`, `MontageAnalyticsQueue`.
- **Design, Copy, & Availability:** Apple HIG, iOS 26+ Liquid Glass (`.glassEffect()`,
  `.ultraThinMaterial` fallback), semantic colors, Dynamic Type, `.monospacedDigit()`, `44x44pt`
  targets; runtime `#available` in `Shared/UICompatibility.swift`/`Shared/MediaCompatibility.swift`,
  `@available` also in `Montage/MontageShortcuts.swift` + `Shared/ClipListCollectionView.swift`; no
  `&`/`"outing"` in UI copy (`expectValidUserFacingCopy`).

## 4. Feature Provenance & Living Documentation Rule (MANDATORY)

Read `docs/FEATURES.md` before changes; update it in same commit (behavior, rationale, files).

## 5. Coding Style Guide (MANDATORY)

Follow `docs/CODING_STYLE.md`:
- **Explicit `return` on `Bool`:** Use `return` in `Bool` funcs/methods/properties.
- **No `!` on `Bool` returns:** Multi-line `if`/`else` returning `true`/`false`.
- **No single-line `if`/`guard`:** Separate condition, body, `}` lines.
- **Blank line after control blocks:** After `}` of `if`/`guard`/`for`/`while`/`switch`/`do`/`catch`
  unless before `}`/`else`/`catch`.
- **No ternary (`? :`):** Explicit `if`/`else`.
