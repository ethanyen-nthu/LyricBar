# Making LyricBar open without the macOS warning

LyricBar is not notarized, so macOS shows "could not verify" the first time you open a downloaded copy. Notarization is Apple's check for apps distributed outside the App Store. It needs an Apple Developer Program membership (99 USD a year), and there is no free way to get it.

The release workflow is ready for it. Once the five secrets below exist, every release is signed, notarized and stapled automatically, and the warning goes away. Until then the workflow builds the same ad-hoc signed app as before.

## One-time setup

1. Join the [Apple Developer Program](https://developer.apple.com/programs/) (99 USD a year).
2. In Xcode, open **Settings → Accounts**, select your team, choose **Manage Certificates**, and add a **Developer ID Application** certificate.
3. Open **Keychain Access**, find that certificate under **My Certificates**, right-click it, choose **Export**, and save a `.p12` file with a password you pick.
4. Turn the file into text: `base64 -i DeveloperID.p12 | pbcopy`
5. At [appleid.apple.com](https://appleid.apple.com) go to **Sign-In and Security → App-Specific Passwords** and make one called "LyricBar notarization".
6. Find your Team ID at [developer.apple.com/account](https://developer.apple.com/account) under **Membership details**.
7. In this repository open **Settings → Secrets and variables → Actions → New repository secret** and add:

| Secret | Value |
| --- | --- |
| `DEVELOPER_ID_P12_BASE64` | the text from step 4 |
| `DEVELOPER_ID_P12_PASSWORD` | the password from step 3 |
| `APPLE_ID` | your Apple ID email |
| `APPLE_TEAM_ID` | the Team ID from step 6 |
| `APPLE_APP_PASSWORD` | the app-specific password from step 5 |

Then publish a release as usual. The **Release** workflow log shows the "Import the Developer ID certificate" and "Notarize" steps running.

## What changes for people who already have LyricBar

The first signed release has a different signature from the ad-hoc ones, so macOS treats it as a new app and asks once more for permission to control Spotify. After that, permissions survive updates, because every release carries the same signature.

## Building it yourself

```sh
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" scripts/build-app.sh 1.0.0
APPLE_ID=you@example.com APPLE_TEAM_ID=TEAMID APPLE_APP_PASSWORD=xxxx-xxxx-xxxx-xxxx scripts/notarize.sh
scripts/make-dmg.sh 1.0.0
```
