# Teleprompter

A private teleprompter, camera and video studio for iPhone, built with SwiftUI.
Write or paste a script, read it on screen while the camera records you, give
the video a cinematic look live or afterwards, trim it and export it. The
script is an on-screen overlay only: it is never part of the recorded video.

No account, no ads, no analytics, no backend. Scripts and videos stay on the
iPhone, all video processing happens on the device, and everything works
offline. Payments are not active: every feature is free for everyone today
(see [Pro readiness](#pro-readiness)).

> **Status:** the code is complete but the iOS app **has not yet been compiled
> or run**. See [Verification status](#verification-status) before relying on it.

## Features

**Scripts**
- Create, edit, rename, duplicate, share and delete scripts; paste from the clipboard
- Library with search and sorting; word count and estimated reading time
- Autosave while typing (SwiftData); long scripts stay fast (TextKit 1 editor)

**Teleprompter**
- Smooth auto-scroll driven by `CADisplayLink` (up to 120 Hz), speed in words per minute
- Font size, weight and style (default, rounded, serif, monospaced), line spacing,
  alignment, text width, text and background colour, background opacity over the
  camera, colour presets with a contrast warning
- Reading line with highlight; text above it fades
- Play/pause (tap the text), restart, rewind, fast-forward, drag to scroll at any time
- Mirror horizontally and/or vertically for beam-splitter glass
- Prompter position on the camera screen: top (nearest the front camera), centre or bottom
- Portrait and landscape; Prompter Only mode shows full-screen text without the camera

**Voice Follow**
- On-device speech recognition (`requiresOnDeviceRecognition`): audio never leaves the iPhone
- Matches what you say to the script with a fuzzy local alignment
  (`VoiceFollowTracker`) that tolerates misrecognised words, skips and re-reads
- Guards against jumps: moving more than three words ahead needs several matching
  words including at least two distinctive ones (common words such as "the", "to"
  and "you" count half), moving back needs three, and silence never moves the text
- Spoken words are dimmed; you can drag the text and it continues from there
- The status is always truthful (Starting / Listening / Paused / unavailable with
  the reason), with one-tap fallback to Auto Scroll. If on-device recognition is
  not available for the language, Voice Follow says so and does not start

**Looks (colour grading)**
- 24 looks in three collections, each with its own grade:
  - *Cinematic:* Teal & Orange, Hollywood Warm, Moody Shadows, Golden Hour, Soft Film,
    Vintage 35mm, Noir B&W, Natural Skin, Clean Studio, Cinematic Cool
  - *Industrial:* Grit, Steel Blue, Concrete, Desaturated Documentary, Dark Factory,
    Cold Corporate, Cyberpunk Neon, Urban Night
  - *Social Media:* TikTok Pop, Instagram Warm, YouTube Creator, Bright Lifestyle,
    Natural Vlog, High Contrast (these names describe a style; the app has no
    connection to those services)
- Thumbnails rendered from your own camera frame, horizontally scrolling collections,
  favourites, and a before/after split view
- Intensity from 0 to 100 %, which blends the original image with the graded one
- Fine adjustments on top of a look: exposure, contrast, saturation, temperature,
  tint, highlights, shadows, fade, vignette, grain and sharpness
- Save any combination as your own look (rename and delete them later); reset to the original
- The look is applied live in the camera and burned into the recording: what you
  see is what is saved

**Recording**
- Front or back camera; 720p, 1080p or 4K at 24, 30 or 60 fps. The quality menu on the
  camera screen and Settings list only what the camera supports
- With a look applied, 4K records at up to 30 fps so every frame can be graded
  live (the app says so); looks can be changed between recordings, not during one
- Zoom by pinching or with the 1×/2× button, within the camera's limits (up to 10×)
- HEVC or H.264, video stabilization
- 3, 5 or 10 second countdown; true pause/resume into a single file; elapsed time
- Torch, camera switching, controls that hide while recording, exit confirmation
- Change speed, scroll mode and text style while recording
- Saved to the app's video library (also visible in the Files app) and, optionally,
  to Photos automatically. Preview, share, save to Photos and delete in the Videos tab
- Interruptions (calls, another app taking the camera, backgrounding) finish and save
  the recording instead of losing it; recording needs at least 500 MB free

**Editing** (Videos › a video › Edit Video)
- Trim the start and end on a filmstrip timeline, with playback of the kept range
- Apply or change a look, its intensity, brightness and contrast, with a live
  graded preview and before/after comparison
- Export as a new video (the original is kept) or, after a confirmation, replace the
  original. Progress is shown and the export can be cancelled; Save to Photos afterwards
- Trim-only edits are copied without re-encoding (no quality loss). Graded exports are
  decoded, graded and re-encoded frame by frame at the source's quality

## Requirements

- Xcode 16 or later (the project uses Xcode 16 folder references)
- iOS 17.0 or later, iPhone
- A physical iPhone for the camera, microphone and Voice Follow; the simulator has no camera

## Building and running

1. Open `Teleprompter.xcodeproj`.
2. Select the **Teleprompter** target › Signing & Capabilities, choose your team,
   and change the bundle identifier (`com.bcode73.teleprompter`) if needed.
3. Choose your iPhone as the run destination and press Run.

There are no third-party dependencies. The only package is the local
`Packages/TeleprompterCore`.

### Tests

```sh
# Core logic (runs on macOS or Linux)
swift test --package-path Packages/TeleprompterCore

# App and core tests on a simulator
xcodebuild test -project Teleprompter.xcodeproj -scheme Teleprompter \
  -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO
```

`.github/workflows/ci.yml` runs the core tests on Linux, and builds the app,
runs all tests on a simulator and builds an unsigned Release build for devices
on a macOS runner. Compiler errors are reported as annotations.

## Architecture

```
Packages/TeleprompterCore     Foundation-only logic, unit-tested on any platform
  Text/                       tokenizer, normalizer, word count, token index
  VoiceFollow/                VoiceFollowTracker (alignment), WordSimilarity
  Scrolling/                  ScrollPhysics (WPM → points/s, smooth approach)
  Recording/                  PausableTimeline, CaptureBudget (graded 4K frame-rate limit)
  Grading/                    ColorGrade, GradeMath + ColorCube (3D LUT), PresetCatalog,
                              LookSelection, LookLibrary (favourites, custom looks)
  Editing/                    TrimRange, ExportPlanning (bit rate, size estimate, progress)
  Settings/                   Codable settings with defaults and clamping
  Premium/                    PremiumFeature, FeatureAccess, ProProduct, EntitlementProviding
  Formatting/                 durations and file sizes

Teleprompter/                 The iOS app
  App/                        entry point, dependency container, tab root
  Models/                     Script (SwiftData), RecordingItem
  Stores/                     preferences, recording library, looks, entitlements
  Prompter/                   PrompterTextView (UIKit renderer), PrompterController, SwiftUI wrapper
  Services/Camera/            CameraService (AVCaptureSession), MovieWriter (AVAssetWriter), rotation
  Services/Grading/           GradeRenderer (Core Image), GradedPreviewRenderer (Metal layer)
  Services/Editing/           VideoExporter (passthrough or AVAssetReader → grade → AVAssetWriter)
  Services/Speech/            SpeechRecognitionService, MicrophoneAudioSource, VoiceFollowController
  Services/Platform/          permissions, Photos saving, StoreKit provider (not wired)
  Features/                   Home, Library, Editor (script), Setup, Studio, Looks, Editor (video),
                              Videos, Settings
```

**Why the script can't appear in the video.** The camera writes frames from
`AVCaptureVideoDataOutput` directly into `AVAssetWriter` (`MovieWriter`), graded
or not. The prompter is an ordinary view on screen; no screen content is ever
captured, and the grading pipeline only ever sees camera frames.

**Grading.** A look is a `ColorGrade`. Its per-pixel part (exposure, contrast,
highlights, shadows, gamma, fade, saturation, vibrance, temperature and tint,
shadow/midtone/highlight colour balance, black-and-white mixing) is baked into a
33³ colour cube, applied with
`CIColorCubeWithColorSpace`; glow, sharpening, vignette and grain follow. The
result is blended with the original by the intensity. One Metal-backed
`CIContext` is shared by the camera, the editor and the exporter, so the
preview, the recording and the export are graded identically.

**Recording pipeline.** Frames stay in the sensor's landscape orientation
(cheapest at 4K/60) and the rotation from `AVCaptureDevice.RotationCoordinator`
is stored as the video track's transform. Without a look, sample buffers go
straight to the writer. With a look, each frame is graded on the GPU into a
pixel buffer from the writer's pool (Rec. 709) before it is appended; the
on-screen preview is drawn from the same frames into a Metal layer, capped at
1920 px and skipped rather than queued when the GPU is busy. Late frames are
dropped instead of piling up. Pausing drops samples and `PausableTimeline`
shifts later timestamps to close the gap, giving one continuous file.
Recordings are not mirrored, like the Camera app's default.

**Exporting.** Edits never touch the original unless the user confirms "Replace
Original". The exporter reads one frame at a time (autorelease pool per frame),
so memory stays flat for long 4K videos; it checks free space first, reports
progress and stops cleanly if cancelled or if the app goes to the background
(the GPU isn't available there).

**Shared microphone.** While recording, the camera session's audio buffers go
both to the movie file and to the speech recogniser, so the two never compete
for the microphone. In Prompter Only mode, `AVAudioEngine` supplies the audio.

**Speech requests** are rotated every 50 seconds and restarted after silences, so
long scripts never hit the recogniser's per-request limits.

## Pro readiness

Payments are **not** active and no payment code runs. The app is prepared for a
free tier and a Pro tier:

- `FeatureAccess` (TeleprompterCore) is the only place that decides what is free
  and what is Pro. Views and models ask it (through `EntitlementStore.access`);
  there are no tier checks scattered through feature code.
- `EntitlementStore.monetizationMode` is `.allFeaturesFree`, so everyone gets every
  feature and no "Pro" labels are shown.
- Planned free tier: unlimited scripts, Auto Scroll and all prompter options, basic
  recording (720p/1080p at 30 fps), and three looks (Natural Skin, Clean Studio,
  Natural Vlog).
- Planned Pro: the Cinematic, Industrial and Social Media collections, custom looks,
  fine look adjustments, 4K and 24/60 fps, Voice Follow, and editor brightness/contrast.
- Product identifiers (`ProProduct`): `com.bcode73.teleprompter.pro.monthly`,
  `com.bcode73.teleprompter.pro.annual` (one subscription group, "Teleprompter Pro")
  and `com.bcode73.teleprompter.pro.lifetime` (non-consumable).
- In Debug builds, Settings › Developer › **Simulate Free Tier** shows the app as a
  free user will see it: Pro items are labelled and tapping one explains it.

To launch Pro: create the products in App Store Connect, build a purchase screen,
switch the provider in `AppServices` to `StoreKitEntitlementProvider` (StoreKit 2
`Transaction.currentEntitlements`) and set `monetizationMode` to `.freemium`.

## Privacy

- Scripts: SwiftData store in the app container
- Videos: `Documents/Recordings` (Files app › On My iPhone › Teleprompter), with a
  small JSON index in Application Support and thumbnails in Caches
- Looks: favourites and custom looks in the app's preferences
- Photos access is add-only and requested only when a video is saved there
- Speech recognition is required to run on the device; it is never sent to a server
- No network requests, analytics or tracking of any kind

## Verification status

What has been verified:

- `TeleprompterCore` builds with strict concurrency checking and warnings as
  errors, and its 102 unit tests pass (Swift 6 toolchain on Linux). They cover the
  tokenizer and word counts; Voice Follow alignment (misrecognitions, skips,
  re-reads, repeated phrases, number words, random off-script speech); pause/resume
  timestamp maths; settings decoding and clamping; the grading maths and colour
  cube; that all 24 looks are distinct from each other; intensity, favourites and
  custom looks; free/Pro access rules; the graded-4K frame-rate budget; trimming
  and export planning; and formatting.
- Every app source file parses with the Swift compiler.

What has **not** been verified yet:

- **The iOS app has not been compiled.** It was written without access to a Mac,
  and the macOS CI job has not run because GitHub Actions jobs on this account
  are blocked by a billing issue. Expect a round of compiler fixes on the first
  build; the CI workflow will report them as soon as Actions can run.
- Nothing has been run on a simulator or an iPhone: camera capture, live grading
  performance, recording, pause/resume, orientation, zoom, torch, the video editor,
  exporting, Photos saving, Voice Follow accuracy and scrolling smoothness are untested.

### Device test checklist

Run these on a real iPhone before shipping:

1. Create, paste, edit, rename, duplicate, search and delete scripts; force-quit and relaunch (autosave).
2. Auto Scroll: speed changes, tap to pause, drag, rewind/fast-forward, restart, end of script.
3. Every style option including font style and prompter position (top, centre, bottom),
   mirroring, landscape and portrait, a very long script (10,000+ words).
4. Record with the front camera in portrait and landscape; check the saved video is upright,
   **not mirrored**, contains no teleprompter text, and has sound.
5. Repeat with the back camera, 4K/60 fps, 24 fps, HEVC and H.264, zoom and the torch.
6. Countdown cancel; pause/resume recording several times; check the file has no gaps or frozen frames.
7. Receive a call, lock the phone, and switch apps while recording: the video up to that point is saved.
8. Deny camera, microphone, speech and Photos permissions in turn and check each message.
9. Voice Follow in a quiet room and with background noise; skip a sentence; re-read a sentence;
   talk off-script for a while; pause for 30+ seconds; airplane mode (must keep working on device).
10. Save to Photos automatically and manually; delete from the app and confirm the Photos copy stays.
11. Looks: open the look tray, check thumbnails show your own frame, switch between all 24 looks,
    change intensity, compare, favourite, adjust, save/rename/delete a custom look. The preview
    must stay smooth and the phone must not overheat over a few minutes.
12. Record with a look at 1080p/60 and 4K (30 fps): the saved video must match the preview, play
    in Photos with correct colours, and have no dropped-frame stutter. Record without a look and
    check nothing changed from before.
13. Editor: trim both ends, play the kept range, apply a look and brightness/contrast, compare,
    export as new (original unchanged), export replacing the original (after the confirmation),
    cancel an export half-way, background the app during an export, export a long 4K video,
    and save an export to Photos.
14. Debug build: turn on Settings › Developer › Simulate Free Tier and check that only the three
    free looks, 720p/1080p at 30 fps and Auto Scroll are available, and that tapping a Pro item
    explains it instead of doing nothing.
