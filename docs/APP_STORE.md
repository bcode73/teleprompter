# App Store listing

Everything to paste into App Store Connect for Lumacue's first version.
Character limits are Apple's; `tools/check_listing.py` checks them.

## App Information

| Field | Value |
| --- | --- |
| Name | Lumacue: Cinematic Camera |
| Subtitle | Film looks, video & prompter |
| Primary category | Photo & Video |
| Secondary category | Productivity |
| Privacy Policy URL | https://lumacue.samsec-studio.com/privacy/ |
| Content rights | Does not contain, show or access third-party content |
| Age rating | 4+ (answer None or No to every question) |

## Version 1.0

| Field | Value |
| --- | --- |
| Support URL | https://lumacue.samsec-studio.com/support/ |
| Marketing URL | https://lumacue.samsec-studio.com/ |
| Copyright | 2027 Samsec Studio |

### Promotional text

<!-- promo -->
Shoot photos and video with any of 86 cinematic looks applied live in the camera, and read your script on screen while you record yourself.
<!-- /promo -->

### Description

<!-- description -->
Lumacue is an iPhone camera that grades your photos and videos as you shoot them, with a teleprompter for when you need to talk to the camera.

SHOOT WITH A LOOK
Pick from 86 looks and see them live in the camera: film stocks, night and neon, black and white, travel, wedding, food and more. Set the strength, fine-tune light and colour, and save your own looks.

RECORD WHILE YOU READ
Write or paste your script and it scrolls over the camera while you record. Set the speed yourself, or turn on Voice Follow and it scrolls as you speak. The script is never part of your video, and the screen stays clean while you record.

CAMERA CONTROLS
Zoom like the iPhone camera, with lens buttons and a dial you drag. Tap to focus, adjust exposure, and frame with a grid, a level and guides for 9:16, 4:5 and more. Record up to 4K at 24, 30 or 60 fps, and shoot RAW or ProRAW photos on iPhones that support them.

EDIT WITHOUT LOSING THE ORIGINAL
Crop, straighten and grade photos, trim videos and change their look later. Your originals are kept, and nothing is replaced unless you choose to.

GRADE FROM YOUR GALLERY
Pick up to 30 photos from Photos, try any look on them, apply it to all at once and save them back to Photos.

YOUR OWN LUTS
Import .cube LUT files one at a time or whole folders at once, or download LUT packs made for Lumacue.

STAYS ON YOUR IPHONE
You can use Lumacue without signing up. Your photos, videos and scripts are saved on your iPhone, every edit is processed there, and the app doesn't track you. The only thing it downloads is LUT packs, when you ask for them.

LUMACUE PRO
Lumacue is free to use. Pro unlocks every look collection, 4K and high frame rates, RAW and ProRAW, Voice Follow, custom looks, LUT import and LUT packs, and advanced grading. Choose a monthly or yearly subscription, or buy it once for life.

Subscriptions renew automatically unless cancelled at least 24 hours before the end of the current period. Manage or cancel in Settings, then your name, then Subscriptions.

Terms of Use: https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
Privacy Policy: https://lumacue.samsec-studio.com/privacy/
<!-- /description -->

### Keywords

<!-- keywords -->
teleprompter,prompter,film,filter,preset,lut,grade,color,cinema,vlog,script,4k,raw,editor,creator
<!-- /keywords -->

### What's New

<!-- whatsnew -->
The first version of Lumacue.
<!-- /whatsnew -->

### App Review notes

<!-- review -->
Lumacue has no account or sign-in.

How to try the main features:
1. Studio tab > Photo or Video opens the camera with a look applied live. Tap Looks to change it.
2. Prompter tab: open a script, tap Prompt, then Open Camera. The script scrolls over the camera; it is not recorded into the video.
3. Library tab shows photos and videos made in the app. Open one to edit it; originals are never replaced without confirmation.
4. Looks > LUTs > Add LUTs > Get LUT Packs downloads LUT files from our website (lumacue.samsec-studio.com). This is the only network request the app makes. LUTs are part of Pro, so buy any plan with the sandbox account first.

In-app purchases: Lumacue Pro is offered as a monthly or yearly auto-renewable subscription and a one-time lifetime purchase. Open Settings > Lumacue Pro, or tap any item with a Pro badge. Restore Purchases is on the same screen.

Camera and microphone are used to take photos and record video. Speech recognition (Voice Follow) runs on the device only.
<!-- /review -->

## App Privacy

Answer **No, we do not collect data from this app**. The result is "Data Not
Collected". This matches the privacy manifest (`PrivacyInfo.xcprivacy`) and
the privacy policy.

## In-app purchases

Subscription group reference name and display name: **Lumacue Pro**.

| Product ID | Type | Reference name | Display name | Description |
| --- | --- | --- | --- | --- |
| com.samsec.studio.pro.monthly | Auto-renewable, 1 month | Pro Monthly | Lumacue Pro Monthly | Every look and tool, billed monthly |
| com.samsec.studio.pro.annual | Auto-renewable, 1 year | Pro Annual | Lumacue Pro Yearly | Every look and tool, billed yearly |
| com.samsec.studio.pro.lifetime | Non-consumable | Pro Lifetime | Lumacue Pro Lifetime | Every look and tool, paid once |

Review screenshot for each: a screenshot of the Pro screen (Settings >
Lumacue Pro) from a TestFlight build. Review notes for each: "Unlocks
Lumacue Pro: all look collections, 4K and high frame rates, RAW, Voice
Follow, custom looks, LUTs and advanced grading."

Add all three to the version (the In-App Purchases and Subscriptions section
of the version page) before submitting. First purchases are reviewed with the
app.

## Screenshots

6.9-inch iPhone display: 1320 x 2868 pixels, 3 to 10 images. Take
screenshots on your iPhone, then frame them with captions:

```sh
python3 tools/make_screenshots.py screenshots.json
```

See `tools/make_screenshots.py` for the format. Suggested set, in order:

1. Photo camera with a look applied: "Cinematic looks, live"
2. Looks panel open over the camera: "86 looks for photo and video"
3. Prompter recording with a script: "Read your script while you record"
4. Zoom dial in use: "Zoom like the iPhone camera"
5. Grade from Gallery with several photos: "Grade your gallery in one go"
6. Photo editor: "Edit without losing the original"
7. LUT Packs: "Your LUTs, or download ours"
8. Library: "Everything stays on your iPhone"
