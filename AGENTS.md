# Montage — Agent & Architecture Guide

## 1. Product Vision & User Intent

**Montage** is a free iOS utility + Share Extension (`iOS 15.0+`) for parents combining short
(10–30s) kid clips, Live Photos, and photos from the Photos Share Sheet, host app, or Apple
Shortcuts—no timeline editor, ads, subscriptions, or In-App Purchases.

## 2. Project Identifiers & Targets

- **Targets:** `Montage` (`com.sareshwala.faraaz.montage`, `15.0`), `ShareExtension`
  (`com.sareshwala.faraaz.montage.share`, `15.0`), `MontageTests` (`17.0`), `MontageUITests`
  (`XCTest`, `17.0`); `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`,
  `SWIFT_APPROACHABLE_CONCURRENCY = YES`.
- **App Group:** `group.com.sareshwala.faraaz.montage` (**Signing & Capabilities** on both targets).
- **CI/CD:** `.github/workflows/release.yml` ->
  `fsareshwala/ios-shared/.github/actions/ios-release@master` (`ASC_ISSUER_ID`, `ASC_KEY_ID`,
  `ASC_PRIVATE_KEY`; `docs/FEATURES.md §8`); `relay/release.sh` (`docs/FEATURES.md §9`).

## 3. Core Architectural Invariants

- **Shared Code & Persistence:** Both targets compile `Shared/` (`montage.xcodeproj/project.xcproj`)
  and link `ios-shared` (`AppRating`, `UICompatibility`); only `Montage` links `OtherApps`,
  `FirebaseAnalyticsCore`, and `FirebaseAppCheck`. Preferences, `MergePreset`, `RatingPromptStore`,
  and `analyticsRelay.*` use `UserDefaults(suiteName: "group.com.sareshwala.faraaz.montage")`;
  `.wav` beds (`MontageMusicCache/`) and preset audio (`MontagePresetAudio/`, relative filenames
  only) persist in backup-excluded App Group folders alongside `MontageAnalyticsQueue/`.
- **Strict UI Separation:**
  - **Share Extension & Merge Sheet:** Storyboardless `NSExtensionPrincipalClass`
    (`ShareViewController`, dictionary `NSExtensionActivationRule` without
    `NSExtensionActivationSupportsAttachmentsWithMinCount`) + `ShareExtensionViewModel`
    (`docs/FEATURES.md §1`): per-merge curation, previews, `ClipTrimView`, warnings, conditional
    **Preset** row (`!savedPresets.isEmpty`), and **Merge Options** (`slider.horizontal.3` `Menu`:
    **Highlight Mode**, **Background Music**, **Date and Location Stamps**, **Auto-Trim**;
    `docs/FEATURES.md §1, §2, §6, §11`) beside **Merge and Save** / **Trim and Save**—never
    persistent settings, gear icons, or preset editors.
  - **Host App:** `.insetGrouped` settings, **Merge Presets** (`PresetEditorView`),
    **Select Videos to Merge**, and headless **Apple Shortcuts** (`AppIntents` in
    `Montage/MontageShortcuts.swift`, never in `ShareExtension`, returning a `.mov` `IntentFile`
    without Photo Library writes or deletions).
- **Extension Memory (~120 MB ceiling) & Export:** Cap buffers (`maxSize <= 240x240` thumbnails,
  `<= 120x120` trim filmstrips, `<= 160x160` highlight frames, `<= 320px`
  `BlurredFillVideoCompositor`, `<= 512px` `Vision` photo analysis, `<= 1920px` 4-frame H.264 photo
  carrier); run `Vision` / `SoundAnalysis` / 16 kHz mono Float32 PCM sequentially in
  `autoreleasepool`. Export via `AVAssetExportPresetPassthrough` (`docs/FEATURES.md §2`) ->
  `AVAssetExportPresetHEVCHighestQuality` (HDR) -> `AVAssetExportPresetHighestQuality` ->
  `AVAssetExportPreset1920x1080` with `VideoMergeEngine.makeQuickTimeExportMetadata`; stage in
  `FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.sareshwala.faraaz.montage")`
  (`MontageInput` / `MontageExports`), delete exports in `defer` after `PHPhotoLibrary` save, and
  sweep >1h orphans via `VideoMergeEngine.cleanupStaleTemporaryFiles(...)` (honoring
  `.montage-session-heartbeat`) sparing `MontageMusicCache`, `MontagePresetAudio`, and
  `MontageAnalyticsQueue`.
- **Design, Copy, & Availability:** Apple HIG + iOS 26+ Liquid Glass (`.glassEffect()`,
  `.ultraThinMaterial` fallback), semantic colors, Dynamic Type, `.monospacedDigit()`, `44x44pt` hit
  targets; isolate `#available` in `Shared/UICompatibility.swift` / `Shared/MediaCompatibility.swift`
  (plus `Montage/MontageShortcuts.swift`); no `&` or `"outing"` in UI copy
  (`expectValidUserFacingCopy`).

## 4. Feature Provenance & Living Documentation Rule (MANDATORY)

Read `docs/FEATURES.md` before changing behavior or adding features, and update it in the same
task/commit with behavior, rationale, and touched files.

## 5. Coding Style Guide (MANDATORY)

Follow `docs/CODING_STYLE.md` for all Swift edits—especially:

- **Explicit `return` on `Bool`:** Write `return` in `Bool` functions, methods, and properties.
- **No `!` on `Bool` returns:** Use multi-line `if` / `else` returning `true` / `false`.
- **No single-line `if` or `guard`:** Put condition, body, and `}` on separate lines.
- **Blank line after control blocks:** Add a blank line after `}` of `if`, `guard`, `for`, `while`,
  `switch`, and `do`/`catch` unless followed by `}`, `else`, or `catch`.
- **No ternary (`? :`):** Use explicit `if` / `else`.
