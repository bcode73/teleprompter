# Teleprompter

A free, private teleprompter and video recorder for iPhone, built with SwiftUI.
Write or paste a script, read it on screen while the front camera records you,
and keep the video. The script is an on-screen overlay only: it is never part of
the recorded video.

No account, no ads, no subscriptions, no analytics, no backend. Scripts and
videos stay on the iPhone, and everything works offline.

> **Status:** the code is complete but the iOS app **has not yet been compiled
> or run**. See [Verification status](#verification-status) before relying on it.

## Features

**Scripts**
- Create, edit, rename, duplicate, share and delete scripts; paste from the clipboard
- Library with search and sorting; word count and estimated reading time
- Autosave while typing (SwiftData); long scripts stay fast (TextKit 1 editor)

**Teleprompter**
- Smooth auto-scroll driven by `CADisplayLink` (up to 120 Hz), speed in words per minute
- Font size, weight, line spacing, alignment, text width, text and background colour,
  background opacity over the camera, colour presets with a contrast warning
- Reading line with highlight; text above it fades
- Play/pause (tap the text), restart, rewind, fast-forward, drag to scroll at any time
- Mirror horizontally and/or vertically for beam-splitter glass
- Portrait and landscape; the prompter sits at the top of the screen, near the front camera
- Prompter Only mode: full-screen text without the camera

**Voice Follow**
- On-device speech recognition (`requiresOnDeviceRecognition`): audio never leaves the iPhone
- Matches what you say to the script with a fuzzy local alignment
  (`VoiceFollowTracker`) that tolerates misrecognised words, skips and re-reads,
  and refuses to jump ahead on weak evidence
- Spoken words are dimmed; you can drag the text and it continues from there
- The status is always truthful (Starting / Listening / Paused / unavailable with
  the reason), with one-tap fallback to Auto Scroll. If on-device recognition is
  not available for the language, Voice Follow says so and does not start

**Recording**
- Front or back camera; 720p, 1080p or 4K and 30 or 60 fps where the camera
  supports it, falling back to the closest supported format (and saying so)
- HEVC or H.264, video stabilization
- 3, 5 or 10 second countdown; true pause/resume into a single file; elapsed time
- Torch, camera switching, controls that hide while recording, exit confirmation
- Change speed, scroll mode and text style while recording
- Saved to the app's video library (also visible in the Files app) and, optionally,
  to Photos automatically. Preview, share, save to Photos and delete in the Videos tab
- Interruptions (calls, another app taking the camera, backgrounding) finish and save
  the recording instead of losing it; recording needs at least 500 MB free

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
  Recording/                  PausableTimeline (pause/resume timestamp maths)
  Settings/                   Codable settings with defaults and clamping
  Premium/                    PremiumFeature, EntitlementProviding, FreeEntitlementProvider
  Formatting/                 durations and file sizes

Teleprompter/                 The iOS app
  App/                        entry point, dependency container, tab root
  Models/                     Script (SwiftData), RecordingItem
  Stores/                     preferences, recording library, entitlements
  Prompter/                   PrompterTextView (UIKit renderer), PrompterController, SwiftUI wrapper
  Services/Camera/            CameraService (AVCaptureSession), MovieWriter (AVAssetWriter), preview
  Services/Speech/            SpeechRecognitionService, MicrophoneAudioSource, VoiceFollowController
  Services/Platform/          permissions, Photos saving, StoreKit provider (not wired)
  Features/                   Home, Library, Editor, Setup, Studio, Videos, Settings
```

**Why the script can't appear in the video.** The camera writes frames from
`AVCaptureVideoDataOutput` directly into `AVAssetWriter` (`MovieWriter`). The
prompter is an ordinary view on screen; no screen content is ever captured.

**Recording pipeline.** Frames stay in the sensor's landscape orientation
(cheapest at 4K/60) and the rotation from `AVCaptureDevice.RotationCoordinator`
is stored as the video track's transform. Pausing drops samples and
`PausableTimeline` shifts later timestamps to close the gap, giving one
continuous file. Recordings are not mirrored, like the Camera app's default.

**Shared microphone.** While recording, the camera session's audio buffers go
both to the movie file and to the speech recogniser, so the two never compete
for the microphone. In Prompter Only mode, `AVAudioEngine` supplies the audio.

**Speech requests** are rotated every 50 seconds and restarted after silences, so
long scripts never hit the recogniser's per-request limits.

**Premium readiness.** Core features never check entitlements.
`EntitlementStore` wraps an `EntitlementProviding`; today that is
`FreeEntitlementProvider`. To add premium features later, gate them with
`entitlements.isUnlocked(.someFeature)` and switch the provider to
`StoreKitEntitlementProvider` (StoreKit 2 `Transaction.currentEntitlements`)
with your product identifiers. No payment code runs today.

## Privacy

- Scripts: SwiftData store in the app container
- Videos: `Documents/Recordings` (Files app › On My iPhone › Teleprompter), with a
  small JSON index in Application Support and thumbnails in Caches
- Photos access is add-only and requested only when a video is saved there
- Speech recognition is required to run on the device; it is never sent to a server
- No network requests, analytics or tracking of any kind

## Verification status

What has been verified:

- `TeleprompterCore` builds with strict concurrency checking and warnings as
  errors, and its 48 unit tests pass (Swift 6 toolchain on Linux): tokenizer and
  word counts, Voice Follow alignment (misrecognitions, skips, re-reads,
  repeated phrases, number words), pause/resume timestamp maths, settings
  decoding and clamping, formatting.
- Every app source file parses with the Swift compiler.

What has **not** been verified yet:

- **The iOS app has not been compiled.** It was written without access to a Mac,
  and the macOS CI job has not run because GitHub Actions jobs on this account
  are blocked by a billing issue. Expect a round of compiler fixes on the first
  build; the CI workflow will report them as soon as Actions can run.
- Nothing has been run on a simulator or an iPhone: camera capture, recording,
  pause/resume, orientation, torch, Photos export, Voice Follow accuracy and
  scrolling smoothness are untested.

### Device test checklist

Run these on a real iPhone before shipping:

1. Create, paste, edit, rename, duplicate, search and delete scripts; force-quit and relaunch (autosave).
2. Auto Scroll: speed changes, tap to pause, drag, rewind/fast-forward, restart, end of script.
3. Every style option, mirroring, landscape and portrait, a very long script (10,000+ words).
4. Record with the front camera in portrait and landscape; check the saved video is upright,
   **not mirrored**, contains no teleprompter text, and has sound.
5. Repeat with the back camera, 4K/60 fps, HEVC and H.264, and the torch.
6. Countdown cancel; pause/resume recording several times; check the file has no gaps or frozen frames.
7. Receive a call, lock the phone, and switch apps while recording: the video up to that point is saved.
8. Deny camera, microphone, speech and Photos permissions in turn and check each message.
9. Voice Follow in a quiet room and with background noise; skip a sentence; re-read a sentence;
   pause for 30+ seconds; airplane mode (must keep working on device).
10. Save to Photos automatically and manually; delete from the app and confirm the Photos copy stays.
