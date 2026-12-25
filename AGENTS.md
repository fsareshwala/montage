# Montage — Agent & Architecture Guide

## 1. Product Vision & User Intent

**Montage** is a zero-frills iOS utility + Share Extension for parents combining short (10–30s) kid
clips into one montage from the Photos Share Sheet or host app—no timeline editor like iMovie.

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
  `UICompatibility`), and store preferences in
  `UserDefaults(suiteName: "group.com.sareshwala.faraaz.montage")`.
- **Strict UI Separation:**
  - **Share Extension & Merge Sheet:** Storyboardless `NSExtensionPrincipalClass`
    (`ShareViewController`) + `ShareExtensionViewModel` (`docs/FEATURES.md §1`), scoped strictly to
    per-merge curation, previews, warnings, docked Auto-Trim override (`docs/FEATURES.md §6`), and
    **Merge and Save** / **Trim and Save**—never persistent settings, gear icons, or config menus.
  - **Host App:** Owns persistent preferences (`.insetGrouped` settings) and **Select Videos to
    Merge**.
- **Extension Memory (~120 MB ceiling) & Export:** Cap thumbnails at `maxSize <= 240x240`; prefer
  lossless `AVAssetExportPresetPassthrough` (`docs/FEATURES.md §2`), falling back to
  `AVAssetExportPresetHEVCHighestQuality` (HDR) -> `AVAssetExportPresetHighestQuality` ->
  `AVAssetExportPreset1920x1080`; stage temp files in
  `FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.sareshwala.faraaz.montage")`,
  delete exports in `defer` after `PHPhotoLibrary` save, and sweep orphans >1h old via
  `VideoMergeEngine.cleanupStaleTemporaryFiles(...)`.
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
