# Montage

[![iOS](https://img.shields.io/badge/iOS-15.0+-blue.svg)](https://developer.apple.com/ios/)

**Join video clips, Live Photos, and photos into one video from the iOS Photos Share Sheet, the
Montage app, or Apple Shortcuts.**

Montage is a small iOS utility, Share Sheet extension, and Apple Shortcut action for combining short
clips without opening a timeline editor. Pick up to 30 videos, Live Photos, or photos in Apple Photos
(or tap **Select Videos to Merge** in Montage), drag them into order, preview the result, and save
the combined video back to your library with the first clip's original capture date and GPS
location. Montage can also prompt to delete the source clips afterward while skipping favorites and
clips saved in albums.

Available on the App Store as [Montage](https://apps.apple.com/app/id6837926533).

## The Problem

After a trip, birthday, or afternoon with kids, you often end up with a handful of short 10–30
second clips in Apple Photos. Combining them in a full editor like iMovie takes more work than the
job calls for:

1. You have to open a separate app, start a project, import clips onto a timeline, and export a new
   file.
2. Exported videos get stamped with today's date and lose their GPS coordinates. Join clips a week
   later and the saved video lands in the wrong spot in your library unless you fix the date and
   location by hand.
3. Once the combined video is saved, you still have to go back into Photos, hunt down each original
   clip, and delete them yourself.

## The Solution

Montage lives inside the iOS Photos Share Sheet and includes a **Select Videos to Merge** button in
the app when you prefer starting there:

1. Select videos, Live Photos, or photos in Apple Photos and share them to Montage, or pick them
   inside the Montage app.
2. Drag clips to confirm their order and tap **Merge and Save**.

Montage takes care of orientation mismatches, volume spikes, Slo-Mo and HDR clips, original date and
GPS metadata, and any transitions, Highlight Mode cuts, background music, auto-trimming, or source
cleanup you've turned on.

## Screenshots

|                                                                1. Select Clips                                                                 |                                                               2. Share to Montage                                                                |                                                               3. Reorder and Merge                                                                |                                                                  4. Configure Defaults                                                                  |
| :--------------------------------------------------------------------------------------------------------------------------------------------: | :----------------------------------------------------------------------------------------------------------------------------------------------: | :-----------------------------------------------------------------------------------------------------------------------------------------------: | :-----------------------------------------------------------------------------------------------------------------------------------------------------: |
| <img alt="Select clips in Apple Photos and tap Share" src="https://github.com/user-attachments/assets/252cd44c-f7cf-43c9-9eaf-5ee667a3a6cb" /> | <img alt="Choose Montage from the iOS Photos Share Sheet" src="https://github.com/user-attachments/assets/ccbb5f79-3685-4dcd-85f2-a5302a13d541"> | <img alt="Reorder clips and tap Merge and Save in Montage" src="https://github.com/user-attachments/assets/b6b3fcba-0bd2-4a42-a8a0-b1173bde208f"> | <img alt="Configure Montage default preferences in the host app" src="https://github.com/user-attachments/assets/4e155dbd-bdf0-4bea-aded-551619361fae"> |

## Features

### Share Sheet and In-App Merging

Combine up to 30 videos, Live Photos, or photos from the iOS Photos Share Sheet or **Select Videos to
Merge** in the app. Drag to reorder, swipe left to remove, or tap **+ Add** to pick more clips
without starting over.

### Default Clip Order

Clips can load in Selection Order (the order you tapped them, default) or Chronological (oldest to
newest by capture timestamp).

### Instant Previews and Quick Clip Trim

Press and hold any clip to watch a looping preview, mute it, or choose **Trim Clip…** to shave off
shaky starts and ends with a simple dual-handle scrubber (1-second minimum, non-destructive until
you save). Trimming a single clip lets you save right away even when Auto-Trim is off. Tap the `▶`
summary pill at the top to preview the full montage before saving, without waiting on a temporary
export.

### Live Photos, Photos, Slo-Mo, and HDR

Slo-Mo speed ramps stay in sync with audio, and mixed HDR (HLG/PQ) and SDR clips are handled without
washing out colors. Selecting Live Photos extracts their video portion automatically, and static
photos become 4-second slides with subtle on-device Vision Ken Burns pan and zoom motion.

### Original Date and GPS

Every saved video copies the first clip's capture date, time, and GPS coordinates so it stays in
chronological order in Apple Photos. Montage also embeds QuickTime creation date and ISO 6709 GPS
metadata inside exported `.mov` files so outputs returned from Apple Shortcuts keep their metadata
too.

### Date and Location Stamps

Turn on **Date and Location Stamps** in the app (off by default) or for a single save in **Merge
Options** to overlay each clip's capture date and place name in a small translucent pill in the
bottom-left corner of the video and live preview.

### Auto-Trim and Single-Clip Trim

Turn on Auto-Trim to cut outputs down to the nearest completed 5-, 15-, or 30-second mark with a
short audio fade-out, overriding your default for a single save from the **Merge Options** menu next
to **Merge and Save**. It also works on a single clip (**Trim and Save**), leaves shorter videos
untouched, and warns when any clip loses more than half its length or gets cut out completely.

### Transitions

Join clips with instant cuts (None, default) or 0.5-second transitions (Cross Dissolve, Dip to
Black, or Slide) with audio crossfades.

### Lossless When Clips Match

Clips with matching dimensions, orientation, codec, and color space are stitched without re-encoding
when no transitions, audio leveling, Slo-Mo scaling, static photos, date/location stamps, background
music, or trim cuts apply. When re-encoding is needed, Montage exports at up to 60 fps.

### Audio Leveling and Per-Clip Mute

Montage turns down loud outlier clips by up to 6 dB when volume jumps across a batch while leaving
balanced clips untouched. You can also mute or unmute individual clips from the press-and-hold menu
or VoiceOver actions.

### Mixed Orientations

The first clip sets the output frame (portrait, landscape, or square). Any clips that don't match
are fitted without cropping or stretching over a soft blurred background (default) or black bars
(configurable in the app), and their rows are highlighted with a live warning as you reorder.

### Protected Source Cleanup

After a save succeeds, an optional iOS prompt can move the used source clips to Recently Deleted.
Favorites, clips in user albums, and trailing clips cut out by Auto-Trim are never deleted.

### Highlight Mode

Choose **Highlight Mode** (`Off`, `3 seconds`, `5 seconds`, or `10 seconds`) in app settings or per
merge inside **Merge Options**. Montage uses on-device Vision and SoundAnalysis scoring to extract
the best window from each video clip, and shortens static photo slides from 4 seconds to 3 seconds
when set to 3 seconds. Any manual clip trim you make takes priority over the automatic window.

### Background Music with Auto-Ducking

Open **Merge Options** next to **Merge and Save** to add one of four built-in ambient moods (*Warm
Acoustic*, *Sunny Upbeat*, *Gentle Piano*, or *Calm Ambient*) or pick your own audio file from
Files. Music loops or trims to match the montage, ducks automatically under speech and laughter
detected on-device, and fades out at the end.

### Saved Merge Presets

Create named presets in the Montage app covering clip order, transitions, blurred background fill,
date and location stamps, Highlight Mode, background music (including custom audio files),
Auto-Trim, and source cleanup. When you have saved presets, a **Preset** picker appears above the
save row in the Share Sheet (and stays hidden when you don't). Switching back to **None** resets
everything to your app defaults.

### Apple Shortcuts

Use the built-in **Merge Media** Shortcuts action (iOS 16+) to automate merges. It accepts videos,
Live Photos, and photos along with an optional preset and per-run overrides, and returns a merged
`.mov` file with embedded capture date and GPS metadata without modifying your Photo Library.

### Native iOS Design

Montage runs on iOS 15+ with Dynamic Type, VoiceOver actions, haptics, and Liquid Glass on iOS 26+.
Selecting clips uses Apple's system photo picker, so the app only asks for Photo Library access when
saving.

## Montage Is Not a Video Editor

Most iOS video apps are full editors packed with ads, watermarks, or subscriptions, and they still
strip metadata and leave duplicate clips behind in Photos. Montage is a video joiner. It is built
for one job: joining video clips. There are no filters, multi-track timelines, or other editing
clutter. Every feature is free, with no ads, watermarks, in-app purchases, or subscriptions.

| Montage                                                                                                                     | Typical Video Joiners / Editors                                            |
| --------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------- |
| Runs in the iOS Photos Share Sheet, from an in-app picker, or in Apple Shortcuts, with no timeline setup                    | Open a separate app, create a project, import clips onto a timeline, export |
| Copies the first clip's original capture date, time, and GPS coordinates (and embeds them in exported `.mov` files)         | Stamps the export time and strips GPS, breaking your Photos timeline       |
| Optional iOS prompt to delete used source clips after save succeeds, skipping favorites and albums                          | Find and delete the originals by hand in Photos                            |
| Joins matching clips losslessly; accepts Live Photos and photos (with Ken Burns motion), keeps Slo-Mo ramps, and handles mixed HDR/SDR | Re-encodes everything, rejects Live Photos, flattens Slo-Mo, or washes HDR |
| Turns down loud outlier clips automatically, lets you mute clips on long-press, and adds optional auto-ducked background music | Leaves sudden volume jumps or requires manual timeline keyframing          |
| Locks the frame to the first clip and fits portrait/landscape mixes over a blurred background (or black bars) without cropping | Often crops, stretches, or rotates mismatched clips                        |
| Quick per-clip trim, on-device Highlight Mode, or optional Auto-Trim to 5s, 15s, or 30s marks with warnings before heavy cuts | Manual timeline trimming                                                   |
| Saved presets, on-device processing, open source (MIT), no ads, watermarks, in-app purchases, or cross-app tracking          | Often freemium, watermarked, or ad-supported                               |

## Long-Term Goal

Joining a few clips while keeping their capture date and GPS location is a workflow that belongs in
Apple Photos itself. Montage fills that gap today. However, a goal of the project is for the app to
be deprecated in the future once Apple Photos supports merging clips natively.

## How to Use

1. In Apple Photos, select up to 30 videos, Live Photos, or photos, tap Share, and choose Montage
   (tap More if it isn't visible yet). You can also open Montage and tap **Select Videos to Merge**.
2. Drag clips to change their order, swipe left to remove one, or tap **+ Add** to pick more. Press
   and hold a clip to preview, trim, or mute it (photos support previewing), or tap the `▶` pill at
   the top to preview the combined video.
3. If you have saved presets in the app, choose one from the **Preset** row above the buttons, or tap
   the sliders (**Merge Options**) button next to **Merge and Save** to set **Highlight Mode**,
   **Background Music**, **Date and Location Stamps**, or **Auto-Trim** for this save. Tap **Merge
   and Save** (or **Trim and Save** when trimming a single clip).
4. If **Post-Merge Source Cleanup** is enabled, confirm the iOS prompt to move the used source clips
   to Recently Deleted. Favorited items, clips in user albums, and clips cut out by Auto-Trim are
   skipped automatically.

Open the Montage app anytime to create **Merge Presets** or change your defaults for clip order,
transitions, blurred background fill, date and location stamps, Highlight Mode, auto-trim interval,
and source cleanup. Both the app and the Share Sheet use the same saved settings.

## Privacy

Your videos, Live Photos, and photos stay on your device. Montage processes media locally using
Apple's AVFoundation, PhotoKit, Vision, SoundAnalysis, AppIntents, and (when Date and Location
Stamps are enabled) MapKit or CoreLocation frameworks, stages temporary working files and saved
preset audio in an App Group folder excluded from iCloud backups, and deletes temporary files
automatically when a save finishes or the sheet closes. Selecting clips uses Apple's system
`PHPickerViewController`, so Montage only asks for Photo Library permission when saving.

Montage has no user accounts, account or media servers, ads, or advertising identifiers, and it never
collects your videos, Live Photos, photos, audio, thumbnails, filenames, capture timestamps, or GPS
coordinates. It uses Google Analytics for Firebase (`FirebaseAnalyticsCore`, linked without IDFA or
cross-app tracking) for unlinked usage and diagnostic telemetry such as preference choices, clip
counts, rounded durations, export preset tier, and sanitized error codes; Share Extension events
are forwarded via the open-source, stateless App Check-authenticated relay in [`relay/`](relay)
(truncating IPs to `/24` or `/48` with no stored IP or payload logs and local App Group queue
fallback). Because the app is open source under the MIT License, you can inspect every PhotoKit
query, media pipeline step, relay rule, and analytics event in this repository. Read the
[Privacy Policy](PRIVACY.md) for full details.

## Contributing

Found a bug or have a feature idea?
[Open an issue on GitHub](https://github.com/fsareshwala/montage/issues).

Pull requests are welcome. For larger changes, open an issue first so we can talk through the
approach. Please follow [docs/CODING_STYLE.md](docs/CODING_STYLE.md) and include tests for behavior
changes.
