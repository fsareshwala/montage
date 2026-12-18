# Montage — Agent & Architecture Guide

## 1. Product Vision & User Intent

**Montage** is a zero-frills iOS utility + Share Extension for parents combining short (10–30s) kid
clips into one montage from the Photos Share Sheet or host app—no timeline editor like iMovie.

## 2. Project Identifiers & Targets

- **Host App:** `Montage` (`com.sareshwala.faraaz.montage`)
- **Share Extension:** `ShareExtension` (`com.sareshwala.faraaz.montage.share`)
- **App Group:** `group.com.sareshwala.faraaz.montage` (enabled in **Signing & Capabilities** for
  both targets)
- **CI/CD:** `.github/workflows/release.yml` ->
  `fsareshwala/ios-shared/.github/actions/ios-release@master` (secrets: `ASC_ISSUER_ID`,
  `ASC_KEY_ID`, `ASC_PRIVATE_KEY`; release/resubmit flow in `docs/FEATURES.md §8`).

## 3. Core Architectural Invariants

- **Shared Code & Persistence:** Both targets share `Shared/` (folder-synced in
  `montage.xcodeproj/project.xcproj`), link `ios-shared` (`OtherApps`, `UICompatibility`), and
  persist preferences in `UserDefaults(suiteName: "group.com.sareshwala.faraaz.montage")`.
- **Strict UI Separation:**
  - **Share Extension & Merge Sheet:** `NSExtensionPrincipalClass` (`ShareViewController`, no
    storyboard) driven by `ShareExtensionViewModel` (`docs/FEATURES.md §1`). Scoped strictly to
    per-merge clip curation, previews, warnings, docked per-merge Auto-Trim override (initialized
    from host setting without mutating it), and **Merge and Save** / **Trim and Save**. Never add
    persistent global settings, gear icons, or configuration menus.
  - **Host App:** Owns all persistent preferences (`.insetGrouped` settings screen) plus the
    **Select Videos to Merge** launcher.
- **Extension Memory (~120 MB ceiling) & Export:**
  - Cap thumbnails at `maxSize <= 240x240`.
  - Attempt lossless `AVAssetExportPresetPassthrough` when eligible (`docs/FEATURES.md §2`); fall
    back to `AVAssetExportPresetHEVCHighestQuality` (HDR) -> `AVAssetExportPresetHighestQuality` ->
    `AVAssetExportPreset1920x1080`.
  - Stage temp files in
    `FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.sareshwala.faraaz.montage")`,
    delete exports in `defer` right after `PHPhotoLibrary` save, and sweep orphans >1h old via
    `VideoMergeEngine.cleanupStaleTemporaryFiles(...)`.
- **Design Language:** Apple HIG + iOS 26+ Liquid Glass (`.glassEffect()` with `.ultraThinMaterial`
  fallback via `UICompatibility`), semantic colors, Dynamic Type, `.monospacedDigit()` on
  timers/counters, `44x44pt` minimum touch targets.

## 4. Feature Provenance & Living Documentation Rule (MANDATORY)

Feature behavior, defaults, rationale, and file maps live in `docs/FEATURES.md`.

- **Before changing behavior or adding features:** Read `docs/FEATURES.md`.
- **After modifying any user-facing feature:** Update `docs/FEATURES.md` in the same task/commit
  with behavior changes, rationale, and touched files.

## 5. Coding Style Guide (MANDATORY)

Follow `docs/CODING_STYLE.md` for all Swift edits—especially:

- **Explicit `return` on `Bool`:** Always write `return` in boolean functions, methods, and computed
  properties.
- **No `!` on boolean returns:** Use multi-line `if` / `else` returning `true` / `false`.
- **No single-line `if` or `guard`:** Place condition, body, and closing `}` on separate lines.
- **Blank line after control blocks:** Leave one blank line after closing `}` of `if`, `guard`,
  `for`, `while`, `switch`, and `do`/`catch` unless followed by `}`, `else`, or `catch`.
- **No ternary operator (`? :`):** Use explicit `if` / `else`.
