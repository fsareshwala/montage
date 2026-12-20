# Montage

[![iOS](https://img.shields.io/badge/iOS-15.0+-blue.svg)](https://developer.apple.com/ios/)
[![License](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

**Join video clips and Live Photos into one video from the iOS Photos Share Sheet or inside the
Montage app.**

Montage is a small iOS utility and Share Sheet extension for combining short clips without opening a
timeline editor. Pick up to 30 videos or Live Photos in Apple Photos (or tap **Select Videos to
Merge** in Montage), drag them into order, preview the result, and save the combined video back to
your library with the first clip's original capture date and GPS location. Montage can also prompt
to delete the source clips afterward while skipping favorites and clips saved in albums.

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

1. Select videos or Live Photos in Apple Photos and share them to Montage, or pick them inside the
   Montage app.
2. Drag clips to confirm their order and tap **Merge and Save**.

Montage takes care of orientation mismatches, volume spikes, Slo-Mo and HDR clips, original date and
GPS metadata, and any transitions, auto-trimming, or source cleanup you've turned on.

## Screenshots

|                                                                                                                                             1. Select Clips                                                                                                                                             |                                                                                                                                            2. Share to Montage                                                                                                                                            |                                                                                                                                              3. Reorder and Merge                                                                                                                                              |                                                                                                                                                4. Configure Defaults                                                                                                                                                 |
| :-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------: | :-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------: | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------: | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------: |
| <picture><source media="(prefers-color-scheme: dark)" srcset="https://github.com/user-attachments/assets/f0653c8e-47af-4806-b8ee-080f5ccbd739"><img alt="Select clips in Apple Photos and tap Share" src="https://github.com/user-attachments/assets/0359afa6-1032-4b53-90b0-d6fc7933a463" /></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="https://github.com/user-attachments/assets/6ff58ce7-2d7d-4386-8bd3-d5f434675fd9"><img alt="Choose Montage from the iOS Photos Share Sheet" src="https://github.com/user-attachments/assets/7026a01e-dd3f-473f-a6f7-0ba43f706c4a"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="https://github.com/user-attachments/assets/a5e7e2c9-36dd-4f33-8e95-a878aa5c4693"><img alt="Reorder clips and tap Merge and Save in Montage" src="https://github.com/user-attachments/assets/927ec1db-ddbf-4751-9533-608ddd0bb6f4"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="https://github.com/user-attachments/assets/6220ed7e-e3e7-4a01-b32c-090340aa3177"><img alt="Configure Montage default preferences in the host app" src="https://github.com/user-attachments/assets/bba2f79b-0ef9-4769-a319-b971a08580a3"></picture> |

## Features

| Feature                            | Details                                                                                                                                                                                                                                                                                                           |
| ---------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Share Sheet & In-App Merging**   | Combine up to 30 videos or Live Photos from the iOS Photos Share Sheet or **Select Videos to Merge** in the app. Drag to reorder, swipe left to remove, or tap **+ Add** to pick more clips without starting over.                                                                                                |
| **Instant Previews**               | Press and hold any clip to watch a looping preview. Tap the `▶` summary pill at the top to preview the full montage before saving, without waiting on a temporary export.                                                                                                                                         |
| **Lossless When Clips Match**      | Stitches clips without re-encoding when dimensions, orientation, codec, and color space match and no transitions, audio leveling, Slo-Mo scaling, or trim cuts apply. Re-encodes up to 60 fps when formats differ.                                                                                                |
| **Default Clip Order**             | Load clips in Selection Order (the order you tapped them) or Chronological (oldest to newest by capture timestamp).                                                                                                                                                                                               |
| **Live Photos, Slo-Mo & HDR**      | Extracts the video portion of Live Photos (skipping static photos), keeps Slo-Mo speed ramps in sync with audio, and handles mixed HDR (HLG/PQ) and SDR clips without washing out colors.                                                                                                                         |
| **Audio Leveling & Per-Clip Mute** | Turns down loud outlier clips by up to 6 dB when volume jumps across a batch while leaving balanced clips untouched. Mute or unmute individual clips from the press-and-hold menu or VoiceOver actions.                                                                                                           |
| **Mixed Orientations**             | Sets the output frame from the first clip (portrait, landscape, or square), fits mismatched clips with black bars instead of cropping or stretching, and highlights mismatched rows with a live warning.                                                                                                          |
| **Transitions**                    | Instant cuts (None, default) or 0.5-second transitions (Cross Dissolve, Dip to Black, Slide) with audio crossfades.                                                                                                                                                                                               |
| **Original Date & GPS**            | Always copies the first clip's capture date, time, and GPS coordinates onto the saved video so it stays in chronological order in Apple Photos.                                                                                                                                                                   |
| **Auto-Trim & Single-Clip Trim**   | Optionally trims outputs down to the nearest completed 5-, 15-, or 30-second mark with a short audio fade-out and a per-merge **Auto-Trim** switch above the save button. Also trims a single clip (**Trim and Save**), leaves shorter videos untouched, and warns when any clip loses over half or gets cut out. |
| **Protected Source Cleanup**       | Optionally prompts to move used source clips to Recently Deleted only after the new video is saved. Favorites, clips in user albums, and trailing clips cut out by Auto-Trim are never deleted.                                                                                                                   |
| **Native iOS Design**              | Built for iOS 15+ with Dynamic Type, VoiceOver actions, haptics, and Liquid Glass on iOS 26+. Uses Apple's system photo picker and only asks for Photo Library access when saving.                                                                                                                                |

## Montage Is Not a Video Editor

Most iOS video apps are full editors packed with ads, watermarks, or subscriptions, and they still
strip metadata and leave duplicate clips behind in Photos. Montage is a video joiner. It is built
for one job: joining video clips. There are no filters, audio overlays, or other editing clutter.
There are no ads, watermarks, or subscriptions.

| Montage                                                                                                   | Typical Video Joiners / Editors                                             |
| --------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------- |
| Runs in the iOS Photos Share Sheet or from an in-app picker, with no project setup or timeline            | Open a separate app, create a project, import clips onto a timeline, export |
| Copies the first clip's original capture date, time, and GPS coordinates                                  | Stamps the export time and strips GPS, breaking your Photos timeline        |
| Optional iOS prompt to delete used source clips after save succeeds, skipping favorites and albums        | Find and delete the originals by hand in Photos                             |
| Joins matching clips losslessly; accepts Live Photos, keeps Slo-Mo ramps, and handles mixed HDR/SDR       | Re-encodes everything, rejects Live Photos, flattens Slo-Mo, or washes HDR  |
| Turns down loud outlier clips automatically and lets you mute clips from a press-and-hold menu            | Leaves sudden volume jumps or requires manual timeline keyframing           |
| Locks the frame to the first clip and fits portrait/landscape mixes without cropping or stretching        | Often crops, stretches, or rotates mismatched clips                         |
| Optional auto-trim to 5s, 15s, or 30s marks (including single-clip trims) with warnings before heavy cuts | Manual timeline trimming                                                    |
| On-device processing, open source (MIT), no ads, watermarks, subscriptions, or cross-app tracking         | Often freemium, watermarked, or ad-supported                                |

## How to Use

1. In Apple Photos, select up to 30 videos or Live Photos, tap Share, and choose Montage (tap More
   if it isn't visible yet). You can also open Montage and tap **Select Videos to Merge**.
2. Drag clips to change their order, swipe left to remove one, or tap **+ Add** to pick more. Press
   and hold a clip to preview or mute it, or tap the `▶` pill at the top to preview the combined
   video.
3. Toggle **Auto-Trim** above the button if you want to turn trimming on or off for this save, then
   tap **Merge and Save** (or **Trim and Save** when trimming a single clip).
4. If **Post-Merge Source Cleanup** is enabled, confirm the iOS prompt to move the used source clips
   to Recently Deleted. Favorited items, clips in user albums, and clips cut out by Auto-Trim are
   skipped automatically.

Open the Montage app anytime to change your default clip order, transition style, auto-trim
interval, or source cleanup preference. Both the app and the Share Sheet use the same saved
settings.

## Privacy

Your videos and Live Photos stay on your device. Montage processes media locally using Apple's
AVFoundation and PhotoKit frameworks, stages temporary working files in an App Group folder excluded
from iCloud backups, and deletes those temporary files automatically when a save finishes or the
sheet closes. Selecting clips uses Apple's system `PHPickerViewController`, so Montage only asks for
Photo Library permission when saving.

Montage has no user accounts, developer servers, ads, or advertising identifiers, and it never
collects your videos, Live Photos, audio, thumbnails, filenames, capture timestamps, or GPS
coordinates. It uses Google Analytics for Firebase (`FirebaseAnalyticsCore`, linked without IDFA or
cross-app tracking) for unlinked usage and diagnostic telemetry such as preference choices, clip
counts, rounded durations, export preset tier, and sanitized error codes. Because the app is open
source under the MIT License, you can inspect every PhotoKit query, media pipeline step, and
analytics event in this repository. Read the [Privacy Policy](PRIVACY.md) for full details.

## Contributing

Found a bug or have a feature idea?
[Open an issue on GitHub](https://github.com/fsareshwala/montage/issues).

Pull requests are welcome. For larger changes, open an issue first so we can talk through the
approach. Please follow [docs/CODING_STYLE.md](docs/CODING_STYLE.md) and include tests for behavior
changes.
