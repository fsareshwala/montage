# Montage — Agent & Architecture Guide

## 1. Product Vision & User Intent

**Montage** is a 100% free iOS utility + Share Extension for parents combining short (10–30s) kid
clips, Live Photos, and photos into one montage from the Photos Share Sheet, host app, or Apple
Shortcuts—no timeline editor like iMovie, and no ads, subscriptions, or In-App Purchases.

## 2. Project Identifiers & Targets

- **Host App:** `Montage` (`com.sareshwala.faraaz.montage`)
- **Share Extension:** `ShareExtension` (`com.sareshwala.faraaz.montage.share`)
- **App Group:** `group.com.sareshwala.faraaz.montage` (**Signing & Capabilities** on both targets)
- **CI/CD:** `.github/workflows/release.yml` ->
  `fsareshwala/ios-shared/.github/actions/ios-release@master` (secrets: `ASC_ISSUER_ID`,
  `ASC_KEY_ID`, `ASC_PRIVATE_KEY`; flow in `docs/FEATURES.md §8`).

## 3. Core Architectural Invariants

- **Shared Code & Persistence:** Both targets share folder-synced `Shared/`
  (`montage.xcodeproj/project.xcproj`), link `ios-shared` (`AppRating`, `OtherApps`,
  `UICompatibility`), and store preferences plus `MergePreset` records in
  `UserDefaults(suiteName: "group.com.sareshwala.faraaz.montage")`; procedural ambient `.wav` beds
  (`MontageMusicCache/`) and custom preset audio files (`MontagePresetAudio/`, referenced by
  relative filename, never absolute container paths) live in backup-excluded App Group
  subdirectories.
- **Strict UI Separation:**
  - **Share Extension & Merge Sheet:** Storyboardless `NSExtensionPrincipalClass`
    (`ShareViewController`) + `ShareExtensionViewModel` (`docs/FEATURES.md §1`), scoped strictly to
    per-merge curation, previews, Quick Per-Clip Trim (`ClipTrimView`), warnings, a conditional
    **Preset** picker (shown above the action row only when `!savedPresets.isEmpty`), and the inline
    **Merge Options** (`slider.horizontal.3`) pull-down `Menu` (housing **Highlight Mode**,
    **Background Music**, **Date and Location Stamps**, and per-merge **Auto-Trim**,
    `docs/FEATURES.md §1, §2, §6, §11`) beside **Merge and Save** / **Trim and Save**—never
    persistent settings, gear icons, or preset editors.
  - **Host App:** Owns persistent preferences (`.insetGrouped` settings), **Merge Presets** CRUD
    (`PresetEditorView`), **Select Videos to Merge**, and headless pure-pipeline **Apple Shortcuts**
    (`AppIntents` in `Montage/MontageShortcuts.swift`, never linked into `ShareExtension`,
    returning a `.mov` `IntentFile` with embedded QuickTime creation date and ISO 6709 GPS metadata
    without writing to the Photo Library or deleting source assets).
- **Extension Memory (~120 MB ceiling) & Export:** Cap image/analysis buffers (`maxSize <= 240x240`
  thumbnails, `<= 120x120` trim filmstrips, `<= 160x160` highlight frames, `<= 320px`
  `BlurredFillVideoCompositor` background, `<= 512px` Vision photo analysis, `<= 1920px` 4-frame
  H.264 photo carrier) and run per-clip `Vision` / `SoundAnalysis` / 16 kHz mono Float32 PCM
  streaming sequentially inside `autoreleasepool`; prefer lossless `AVAssetExportPresetPassthrough`
  (`docs/FEATURES.md §2`), falling back to `AVAssetExportPresetHEVCHighestQuality` (HDR) ->
  `AVAssetExportPresetHighestQuality` -> `AVAssetExportPreset1920x1080` while embedding QuickTime
  creation date and ISO 6709 GPS metadata (`VideoMergeEngine.makeQuickTimeExportMetadata`); stage
  temporary files in
  `FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.sareshwala.faraaz.montage")`
  (`MontageInput` / `MontageExports`), delete exports in `defer` after `PHPhotoLibrary` save, and
  sweep orphans >1h old via `VideoMergeEngine.cleanupStaleTemporaryFiles(...)` without touching
  `MontageMusicCache` or `MontagePresetAudio`.
- **Design Language:** Apple HIG + iOS 26+ Liquid Glass (`.glassEffect()`, `.ultraThinMaterial`
  fallback via `UICompatibility`), semantic colors, Dynamic Type, `.monospacedDigit()`
  timers/counters, `44x44pt` minimum hit targets.

## 4. Feature Provenance & Living Documentation Rule (MANDATORY)

`docs/FEATURES.md` owns feature behavior, defaults, rationale, and file maps: read it before
changing behavior or adding features, and update it in the same task/commit with behavior changes,
rationale, and touched files after modifying any user-facing feature.

## 5. Coding Style Guide (MANDATORY)

Follow `docs/CODING_STYLE.md` for all Swift edits—especially:

- **Explicit `return` on `Bool`:** Always write `return` in `Bool` functions, methods, and computed
  properties.
- **No `!` on `Bool` returns:** Use multi-line `if` / `else` returning `true` / `false`.
- **No single-line `if` or `guard`:** Put condition, body, and `}` on separate lines.
- **Blank line after control blocks:** Add a blank line after `}` of `if`, `guard`, `for`, `while`,
  `switch`, and `do`/`catch` unless followed by `}`, `else`, or `catch`.
- **No ternary (`? :`):** Use explicit `if` / `else`.
