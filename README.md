# Lumacue

**Lumacue: Cinematic Camera** on the App Store (bundle ID `com.samsec.studio`).

A private, all-in-one cinematic studio for iPhone, built with SwiftUI: a photo
camera and a video camera with live cinematic looks, a non-destructive photo
editor, a video editor, a teleprompter, and one library for everything you
make. Nothing leaves the device unless you save or share it.

No account, no ads, no analytics, no backend, no cloud processing. All photo
and video processing happens on the iPhone, and everything works offline.
Payments are not active: every feature is free for everyone (see
[Pro](docs/MONETIZATION.md)).

> **Status:** the app compiles and its tests pass on CI (Xcode 26.3, iOS
> simulator), but the camera features have **not** been tested on a real
> iPhone yet. See [Verification status](#verification-status).

To change the name later, see [Renaming the app](#renaming-the-app).

## Modules

The app opens on **Studio**, with the main tools one tap away:

| Tab | What's there |
| --- | --- |
| **Studio** | Photo camera, Video camera, Prompter, Looks, the script in progress, recent media |
| **Library** | Every photo and video, with filters, import, editing, sharing and storage |
| **Prompter** | Scripts, and the teleprompter with or without the camera |
| **Settings** | Defaults, permissions, storage, privacy |

## Features

**Photo camera**
- Front and back cameras, full-resolution capture, portrait and landscape
- Live look preview: the chosen look is applied to the viewfinder, with before/after
- Tap to focus and expose, exposure compensation, grid, level
- Zoom like the built-in Camera app: lens buttons (.5, 1, 2, 3 or 5 as the phone has),
  drag across them for a dial with every value, or pinch
- 3 or 10 second timer, flash (off, auto, on) and white balance presets where supported
- Frame shapes 4:3, 1:1, 16:9 and 2.39:1 (stored as a crop, so they can be changed later)
- HEIF, JPEG, RAW (DNG) and Apple ProRAW where the device supports them
- Optionally saves a finished copy to Photos; the original stays in the library
  with its look and crop as editable settings

**Looks**
- 86 looks in thirteen collections, each with its own colour grade (tests check that
  no two look alike):
  - *Cinematic:* Hollywood, Teal & Orange, Golden Hour, Cinematic Warm, Cinematic Cool,
    Moody Shadows, Soft Film, Blockbuster, Dark Cinema, Cinema Noir
  - *Industrial:* Industrial Grit, Steel Blue, Concrete, Dark Factory, Urban Industrial,
    Desaturated Documentary, Cold Corporate, Cyberpunk Neon
  - *Film:* Vintage 35mm, Analog Film, Retro Kodak Inspired, Soft Vintage,
    Classic Black & White, Matte Film
  - *Portrait:* Editorial, Luxury Portrait, Natural Skin, Beauty Studio, Fashion Magazine,
    Clean Commercial, Soft Glamour, Professional Headshot
  - *Lifestyle:* Tropical, Sunset, Urban Night, Street Photography, Travel, Vibrant Lifestyle
  - *Social Media:* TikTok Pop, Instagram Warm, YouTube Creator, Bright Lifestyle,
    Natural Vlog, High Contrast
  - *Blockbuster:* Desert Epic, Sci-Fi Steel, Spy Thriller, Period Drama, Heist Gold, Wasteland
  - *Film Stocks:* Warm Negative 400, Daylight Slide 100, Tungsten 500T, Pastel Negative 160,
    Expired Film, Cross Process
  - *Night & Neon:* Neon Noir, Midnight Blue, Sodium Street, Pink Neon, Rain City, Moonlight
  - *Black & White:* Silver Gelatin, High Key Mono, Ink Noir, Soft Mono, Red Filter, Selenium Tone
  - *Travel:* Mediterranean, Alpine, Safari, Nordic Fog, Island Blue, Desert Road
  - *Wedding:* Ivory, Fine Art, Golden Vows, Garden Party, Blush, Dramatic Reception
  - *Food & Product:* Fresh Market, Rich Plate, Clean Product, Café Mood, Studio Pop, Sweet Pastel
  - Names describe a style only; the app has no connection to any company or service.
- One grading engine for photos and videos: thumbnails rendered from your own picture,
  intensity 0–100 %, before/after, favourites, recently used
- Adjustments on top of a look: exposure, brightness, contrast, highlights, shadows,
  gamma, saturation, vibrance, temperature, tint, colour balance (shadows, midtones,
  highlights), fade, vignette, grain and sharpness
- Save, duplicate, rename and delete your own looks; import `.cube` LUTs one by one, many
  at once, or whole folders (pick one or several; every `.cube` file in them and their
  subfolders is imported, up to 120 LUTs)
- LUT Packs (Looks › LUTs › Add LUTs › Get LUT Packs): three original packs of six LUTs
  (Night Street, Warm Portrait, Faded Summer) made with `tools/make_lut_packs.py` and
  downloaded from the website's R2 bucket. Each file is checked against the catalogue's
  size and SHA-256 before it's stored; after that it works offline like any imported LUT.
  See site/README.md to publish packs
- Grade from Gallery (Studio tab): pick up to 30 photos from Photos, try any look, saved
  look or LUT on them live, apply it to all at once and save the results back to Photos.
  The photos are copied in; the originals in Photos never change
- The Looks screen (Studio › Looks) previews every look large, on your latest photo
  or a sample scene, and sets the default look for new photos or new videos

**Photo editor** (non-destructive)
- Looks with intensity; the adjustments above; crop with free or fixed aspect
  ratios, rotate, straighten (±45°), flip
- Undo and redo, compare with the original, revert to the original at any time
- Edits are stored as settings next to the untouched original; nothing is overwritten
- Save to Photos or Save as New Photo at full resolution, keeping the relevant
  metadata (capture details and location; orientation is applied)

**Video camera and teleprompter**
- Record from the Studio tab without a script, or from a script with the prompter on screen
- Front or back camera; 720p, 1080p or 4K at 24, 30 or 60 fps (only what the camera supports)
- Live look applied to the recording; with a look, 4K records at up to 30 fps so every
  frame can be graded (the app says so)
- The same zoom buttons and dial as the photo camera, including the ultra wide lens
- Tap to focus, exposure compensation, grid, level and frame guides (2.39:1, 9:16, 4:5,
  1:1) between takes; none of it is recorded
- Clean Screen While Recording: only the script stays on screen; tap to show the controls
- HEVC or H.264, stabilization, countdown, true pause/resume into one file, torch
- The script is an on-screen overlay only: **it is never part of the recorded video**
- Smooth auto-scroll in words per minute; font, size, spacing, alignment, width,
  colours, mirroring, prompter position, reading line; Prompter Only mode
- **Voice Follow:** on-device speech recognition follows your reading, with guards
  against jumps from misrecognised words; it reports truthfully when it's unavailable
  and Auto Scroll is always one tap away
- Interruptions (calls, backgrounding) finish and save the recording

**Video editor**
- Trim on a filmstrip timeline; apply or change a look, its intensity, brightness and contrast
- Export as a new video, or replace the original after a confirmation
- Trim-only edits are copied without re-encoding; graded exports are processed
  frame by frame, so memory stays flat even for long 4K videos

**Library**
- Photos and videos in one grid, newest first, filtered by All, Photos or Videos
- Import photos from Photos (no full library access needed) or Files; files are
  moved in, never read into memory whole
- Full-screen viewer, edit, share (finished photo, or the original DNG for RAW),
  save to Photos, delete with confirmation
- Storage: space used by photos, videos and LUTs, free space, and confirmed
  clean-ups such as removing items already saved to Photos

**Scripts**
- Create, edit, rename, duplicate, share, search, sort and delete; paste a new script
  from the clipboard (without the "Allow Paste" prompt); autosave (SwiftData)

## Requirements

- Xcode 16 or later (the CI uses Xcode 26.3)
- iOS 17.0 or later, iPhone
- A physical iPhone for the cameras, microphone and Voice Follow

## Building and running

1. Open `Teleprompter.xcodeproj`.
2. Select the **Teleprompter** target › Signing & Capabilities and choose your
   team. The bundle identifier is `com.samsec.studio`.
3. Choose your iPhone as the run destination and press Run.

There are no third-party dependencies. The only package is the local
`Packages/TeleprompterCore`.

### Tests

```sh
# Core logic (macOS or Linux)
swift test --package-path Packages/TeleprompterCore

# App and core tests on a simulator
xcodebuild test -project Teleprompter.xcodeproj -scheme Teleprompter \
  -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO
```

TestFlight builds come from `.github/workflows/testflight.yml`, which signs
with an existing distribution certificate; setup is in
[docs/TESTFLIGHT.md](docs/TESTFLIGHT.md).

`.github/workflows/ci.yml` runs the core tests on Linux and, on a macOS runner,
builds the app, runs all tests on a simulator and builds an unsigned Release
build for devices. Compiler errors are reported as annotations. The Home tiles
and the zoom dial are rendered to PNGs and uploaded as the `snapshots` artifact. Pushing a new
commit cancels the branch's running CI.

## Renaming the app

The name shown on the home screen, in permission messages and in "… Pro" comes
from one build setting: **`APP_DISPLAY_NAME`** (Teleprompter target › Build
Settings, currently `Lumacue`). The code reads it through `Branding.appName`
and `Branding.proName`.

The Xcode project, target, module and repository are still called
"Teleprompter"; users never see those. The bundle identifier,
`com.samsec.studio`, is invisible to users and doesn't need to match the final
name, but it can't change once the app exists in App Store Connect. The Pro
product identifiers are derived from it (`com.samsec.studio.pro.monthly` and
so on).

## Architecture

```
Packages/TeleprompterCore     Foundation-only logic, unit-tested on any platform
  Grading/                    ColorGrade, GradeMath + ColorCube (3D LUT), CubeLUT parser,
                              PresetCatalog (86 looks), LookSelection, LookLibrary
  Photo/                      PhotoEditRecipe, EditGeometry (crop, rotate, straighten), EditHistory
  Editing/                    TrimRange, ExportPlanning
  Settings/                   Codable settings (prompter, recording, photo) with defaults
  Premium/                    PremiumFeature, ProPlan, FeatureAccess, ProProduct
  Text/, VoiceFollow/,        tokenizer, Voice Follow alignment, scroll physics,
  Scrolling/, Recording/      pause/resume timeline, graded-4K frame budget
  Formatting/                 durations and file sizes

Teleprompter/                 The iOS app
  App/                        entry point, services container, tabs, Branding
  Models/                     Script (SwiftData), RecordingItem, PhotoItem
  Stores/                     preferences, photo and video libraries, looks, LUTs, entitlements
  Services/Camera/            CameraService (video), PhotoCameraService, MovieWriter
  Services/Grading/           GradeRenderer (Core Image + Metal), shared by every pipeline
  Services/Photo/             PhotoRenderer (load, render, export with metadata), import, saving
  Services/Editing/           VideoExporter
  Services/Speech/            speech recognition, Voice Follow
  Services/Platform/          permissions, Photos saving, StoreKit (prepared, not active)
  Prompter/                   PrompterTextView (UIKit renderer) and controller
  Features/                   Home (Studio), Library, PhotoCamera, Photos, PhotoEditor,
                              Studio (video camera), Editor (scripts, video), Looks,
                              Setup, Settings, Videos
```

**One grading engine.** A look resolves to a `ColorGrade` plus an optional LUT.
The per-pixel part is baked into a 33³ colour cube (`CIColorCubeWithColorSpace`);
glow, sharpening, vignette and grain follow, and the result is blended with the
original by the intensity. The same `GradeRenderer` and Metal-backed `CIContext`
grade the photo viewfinder, the video camera, the photo editor, the video editor
and both exporters, so previews match the saved result. Photos are graded in
Display P3, video in Rec. 709. Grain, glow and sharpening scale with the
picture's size, so a 2560 px editor preview matches a 48 MP export.

**Non-destructive photos.** A photo is its original file plus a
`PhotoEditRecipe` (look, adjustments, crop, rotation, straightening, flips) in a
small JSON index. Thumbnails and previews are rendered from downsampled reads of
the original; full-resolution renders happen only when saving or sharing, into
temporary files that are deleted afterwards.

**Why the script can't appear in the video.** The camera writes frames from
`AVCaptureVideoDataOutput` straight into `AVAssetWriter`, graded or not. The
prompter is an ordinary view on screen; no screen content is ever captured.

**Recording pipeline.** Frames stay in the sensor's orientation and the rotation
is stored as the track's transform. With a look, each frame is graded on the GPU
into a pixel buffer from the writer's pool before it's appended; the on-screen
preview is drawn from the same frames. Late frames are dropped rather than
queued, and pausing shifts later timestamps to give one continuous file.

## Pro

Payments are **off** in the App Store version: `EntitlementStore.monetizationMode`
is `.allFeaturesFree`, so every feature is free and no purchase screen is shown.
`FeatureAccess` is the only place that decides what is free, and
`ProPlan.proFeatures` is the one table of what will need Pro.

The purchase screen (`PaywallView`) and StoreKit 2 purchasing (`PurchaseStore`)
are built. They only appear in test builds, where Settings › Testing ›
Preview Pro Launch shows the app as it will be once Pro is on sale and Pro can
be bought with Apple's sandbox. Prices come from StoreKit in the user's own
currency. Product identifiers, proposed prices and the launch checklist are in
[docs/MONETIZATION.md](docs/MONETIZATION.md).

## Privacy

- Scripts: SwiftData store in the app container
- Photos: `Documents/Photos`, videos: `Documents/Recordings` (also visible in the
  Files app), with small JSON indexes in Application Support
- Looks, favourites, custom looks: app preferences; imported LUTs: Application Support
- Photos access is add-only, requested only when something is saved there;
  importing uses the system picker, which needs no permission
- Speech recognition runs on the device only
- No analytics or tracking of any kind. The only network request is the LUT Packs
  screen, which fetches the pack list and the files the user downloads from
  lumacue.samsec-studio.com, with no identifiers or cookies

## Verification status

Verified:

- `TeleprompterCore` builds with strict concurrency checking and warnings as
  errors; its 150 unit tests pass on Linux and on CI. They cover the grading maths
  and colour cube, that all 86 looks are distinct, LUT parsing, look libraries,
  photo edit geometry and history, Voice Follow alignment, settings, free/Pro
  rules, product identifiers and the purchase screen's plan list and savings.
- The iOS app compiles on CI (Xcode 26.3) and its simulator tests pass. They cover
  graded video export, the photo renderer (looks, geometry, metadata, HEIF/JPEG
  export), the photo library (import, edits, finished copies) and buying Pro in
  StoreKit's test environment (each plan, Ask to Buy, expiry).

Not verified yet, because the simulator has no camera and no iPhone has been
connected:

- Photo and video capture, RAW/ProRAW, focus, exposure, zoom, flash, white balance,
  the level, live grading performance and heat, recording, pause/resume,
  orientation, Voice Follow accuracy, saving to Photos, and the look of the UI on
  a real screen.

### Device test checklist

1. Photo camera: every frame shape in portrait and landscape; front and back; timer,
   flash, white balance, grid, level, tap to focus, exposure, zoom buttons, the zoom dial
   and pinch. Video: the same zoom, 0.5x on phones with an ultra wide lens, frame guides,
   and a clean screen while recording.
2. HEIF, JPEG, RAW and ProRAW (where supported): check files open in Photos with the
   right orientation, colours and location.
3. Looks: switch through all 86 in the viewfinder; the preview must stay smooth.
   The saved photo must match the preview, including at 48 MP.
4. Photo editor: crop, straighten, rotate, flip, every adjustment, undo/redo, compare,
   Save to Photos, Save as New Photo, Revert; the original must never change.
5. Library: import from Photos and Files (including large and RAW files), filters,
   share, delete, storage clean-ups.
6. Video camera from the Studio tab (no script) and from a script; check the saved
   video is upright, **not mirrored**, contains no teleprompter text, and has sound.
7. Record with a look at 1080p/60 and 4K/30; no dropped-frame stutter; colours match.
8. Pause/resume several times; receive a call while recording; lock the phone.
9. Voice Follow in quiet and noisy rooms; skip and re-read sentences; airplane mode.
10. Video editor: trim, look, export as new, replace original, cancel, long 4K export.
11. Deny each permission in turn and check each message.
12. TestFlight build: Settings › Testing › Preview Pro Launch locks the Pro features
    without breaking anything; tapping one opens the purchase screen; buying,
    restoring and Manage Subscription work with a sandbox account (needs the
    products in App Store Connect).
