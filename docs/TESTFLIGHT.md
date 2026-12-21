# TestFlight builds from GitHub Actions

`.github/workflows/testflight.yml` archives the app, signs it with an existing
Apple Distribution certificate and uploads it to App Store Connect. It never
creates certificates, so it works when the account's distribution certificate
limit has been reached: one distribution certificate can sign every app in the
team. Only the provisioning profile is new, and profiles have no such limit.

## One-time setup

1. **App ID.** developer.apple.com › Certificates, Identifiers & Profiles ›
   Identifiers › + › App IDs › App. Explicit bundle ID: `com.samsec.studio`.
   No extra capabilities are needed.
2. **Provisioning profile.** Profiles › + › Distribution › **App Store Connect**.
   Choose `com.samsec.studio`, then the **existing** distribution certificate
   (the one inside the `.p12` you're reusing; check that the expiry date
   matches). Name it, e.g. `Lumacue App Store`, generate and download it.
3. **App record.** App Store Connect › Apps › + › New App: iOS, any available
   name (it can change before release), bundle ID `com.samsec.studio`, any SKU
   (e.g. `samsec-studio`).
4. **API key.** App Store Connect › Users and Access › Integrations › App Store
   Connect API: create a key with the **App Manager** role, or reuse one you
   already have, if you still have its `.p8` file (it can only be downloaded once).
   Note the key ID and the issuer ID.
5. **Secrets.** GitHub › repository › Settings › Secrets and variables ›
   Actions › New repository secret. On Windows, PowerShell copies a file as
   base64 to the clipboard:

   ```powershell
   [Convert]::ToBase64String([IO.File]::ReadAllBytes("C:\path\to\distribution.p12")) | Set-Clipboard
   ```

   | Secret | Value |
   | --- | --- |
   | `IOS_DIST_CERT_P12_BASE64` | the `.p12`, base64 (command above) |
   | `IOS_DIST_CERT_PASSWORD` | the `.p12` password |
   | `IOS_PROVISIONING_PROFILE_BASE64` | the `.mobileprovision` from step 2, base64 |
   | `ASC_KEY_ID` | API key ID |
   | `ASC_ISSUER_ID` | API issuer ID |
   | `ASC_PRIVATE_KEY` | the whole `.p8` file, opened in Notepad and pasted |

   Keep these files and the password out of chats, screenshots and shared folders.

## Making a build

- Push a tag that starts with `testflight-` (each tag only once):
  `git tag testflight-1 && git push origin testflight-1`,
- push a commit whose message contains `[testflight]`, or
- once the workflow is on the default branch: Actions › TestFlight › Run
  workflow (optionally with a build number and version).

The build number defaults to the workflow's run number, so each upload gets a
new one. When the upload step finishes, Apple processes the build (usually
5–30 minutes) and it appears under TestFlight in App Store Connect. Add
yourself to an internal testing group and install it with the TestFlight app.

## When something fails

The job's log names the problem; `archive.log` and `export.log` are attached
to the run.

- *Repository secret … is missing:* add it (step 5).
- *The .p12 couldn't be imported:* wrong password, or the base64 isn't the
  whole file.
- *This profile is for …, not com.samsec.studio:* the profile is another
  app's; make one for this bundle ID (step 2).
- *Provisioning profile doesn't include signing certificate:* the profile was
  made with a different certificate than the one in the `.p12`.
- Upload rejected: check that the app record exists (step 3) and that the
  build number is higher than the last uploaded one for that version.
