# Montage — Agent & Architecture Guide

## 1. Product Vision & User Intent

**Montage** is a zero-frills iOS utility + Share Extension for parents combining short (10–30s)
kid clips into one montage directly from the iOS Photos Share Sheet—no timeline editor like iMovie.

## 2. Project Identifiers & Targets

- **App Name:** Montage
- **Host App:** `Montage` (`com.sareshwala.faraaz.montage`)
- **Share Extension:** `ShareExtension` (`com.sareshwala.faraaz.montage.share`)
- **App Group:** `group.com.sareshwala.faraaz.montage` (enabled in **Signing & Capabilities** for
  both targets)
- **CI/CD:** `.github/workflows/release.yml` delegates to
  `fsareshwala/ios-shared/.github/actions/ios-release@master` (requires `ASC_ISSUER_ID`,
  `ASC_KEY_ID`, `ASC_PRIVATE_KEY` GitHub Secrets; release/resubmit flow in `docs/FEATURES.md §8`).

## 3. Core Architectural Invariants

- **Shared Code & Persistence:** Both targets share `Shared/` (folder-synced in
  `montage.xcodeproj/project.xcproj`), consume the `ios-shared` Swift Package (`OtherApps`,
  `UICompatibility`), and persist settings via
  `UserDefaults(suiteName: "group.com.sareshwala.faraaz.montage")`.
- **Strict UI Separation:**
  - **Share Extension (& Shared Merge Sheet):** Loaded via `NSExtensionPrincipalClass`
    (`ShareViewController`, no storyboard), driven by `ShareExtensionViewModel`. Scoped to
    reordering, swipe-left removal, press-and-hold preview + per-clip mute, `+ Add` clip selection,
    summary-pill whole-montage preview, contextual warning actions, docked per-merge Auto-Trim
    toggle (initialized from host setting without mutating it), and **Merge and Save** /
    **Trim and Save**. Never add persistent global settings, gear icons, or configuration menus.
  - **Host App:** All persistent user preferences live exclusively in its `.insetGrouped` settings
    screen, alongside the **Select Videos to Merge** launcher presenting the shared merge sheet.
- **Share Extension Memory Safety & Export Performance:** Respect iOS's ~120 MB extension ceiling:
  - Generate thumbnails at `maxSize <= 240x240`.
  - Attempt lossless `AVAssetExportPresetPassthrough` for homogeneous instant-cut merges without
    Auto-Trim cuts; fall back to `AVAssetExportPresetHighestQuality` then
    `AVAssetExportPreset1920x1080`.
  - Stage temp exports in
    `FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.sareshwala.faraaz.montage")`,
    delete in a `defer` block right after saving to `PHPhotoLibrary`, and sweep orphaned files >1h
    old via `VideoMergeEngine.cleanupStaleTemporaryFiles(...)`.
- **Design Language:** Follow Apple HIG and iOS 26+ Liquid Glass (`.glassEffect()` with
  `.ultraThinMaterial` fallback via `UICompatibility`), semantic colors, Dynamic Type,
  `.monospacedDigit()` on all timers/counters, and `44x44pt` minimum touch targets.

## 4. Feature Provenance & Living Documentation Rule (MANDATORY)

Feature behavior, rationale, and file maps live in `docs/FEATURES.md`.

- **Before changing behavior or adding features:** Read `docs/FEATURES.md` for existing constraints
  and defaults.
- **After modifying any user-facing feature:** Update `docs/FEATURES.md` in the same task/commit
  with what changed, provenance/rationale, and files touched.

## 5. Coding Style Guide (MANDATORY)

Read and follow `docs/CODING_STYLE.md` for all Swift edits—especially:

- **Explicit `return` on `Bool`:** Never omit `return` for boolean functions, methods, or computed
  properties.
- **No `!` on boolean returns:** Use multi-line `if` / `else` returning `true` / `false`.
- **No single-line `if` or `guard`:** Put bodies and closing `}` on separate lines.
- **Blank line after control blocks:** Leave one blank line after closing `}` of `if`, `guard`,
  `for`, `while`, `switch`, and `do`/`catch` unless followed by `}`, `else`, or `catch`.
- **No ternary operator (`? :`):** Prefer explicit `if` / `else`.
