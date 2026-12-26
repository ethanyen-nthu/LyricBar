# Making LyricBar open without the macOS warning

Notarization is Apple's check for apps distributed outside the App Store. It needs an Apple Developer Program membership (99 USD a year), and there is no free way to get it. Without it, macOS shows "could not verify" the first time you open a downloaded copy.

Releases from 0.5.7 on are signed and notarized (option C below). Versions up to 0.5.6 are not, and still show the warning. A build made on someone's own Mac without a certificate is ad-hoc signed and shows it too.

The release workflow handles all of this. Once the five secrets below exist (or a signer repository is set up, option C), every release is signed, notarized and stapled automatically, and the warning goes away. With neither, the workflow builds the ad-hoc signed app.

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

The first signed release (0.5.7) has a different signature from the ad-hoc ones, so macOS treats it as a new app and asks once more for permission to control Spotify or Music. After that, permissions survive updates, because every release carries the same signature.

## Building it yourself

```sh
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" scripts/build-app.sh 1.0.0
APPLE_ID=you@example.com APPLE_TEAM_ID=TEAMID APPLE_APP_PASSWORD=xxxx-xxxx-xxxx-xxxx scripts/notarize.sh
scripts/make-dmg.sh 1.0.0
```

## If a friend has the Apple Developer account

The certificate and the notarization belong to whoever pays for the account, so someone else can publish LyricBar for you without ever getting your code. There are three ways, and none needs your friend's password.

**A. Let GitHub do it (best: every release is signed the same way, with no extra steps).**

1. Your friend does steps 2 to 6 above on their own Mac: a **Developer ID Application** certificate exported as `.p12`, an app-specific password, and their Team ID.
2. The five secrets go into this repository's **Settings → Secrets and variables → Actions**. Either add them yourself while your friend reads them out of a password manager, or make them a collaborator for a few minutes so they type the values in themselves. Never paste them into a chat, an issue or a commit.
3. Optional but wise: create an **Environment** called `release` with your friend (or you) as required reviewer, and put the secrets there, so a signing run needs a click from a person.
4. Publish a release as usual. The workflow signs, notarizes and staples it under your friend's Team ID.

Things to know: the app is then signed by your friend's team, so if they ever leave, the next release has a different signature and macOS asks for the Spotify and Music permission once more. Anyone who can change the workflow files in this repository can use the signing secrets, so keep write access small.

**B. Your friend builds on their own Mac (the secrets never leave it).**

```sh
git clone https://github.com/ethanyen-nthu/LyricBar && cd LyricBar
SIGN_IDENTITY="Developer ID Application: Their Name (TEAMID)" scripts/build-app.sh 0.5.5
APPLE_ID=them@example.com APPLE_TEAM_ID=TEAMID APPLE_APP_PASSWORD=xxxx-xxxx-xxxx-xxxx scripts/notarize.sh
scripts/make-dmg.sh 0.5.5
```

Then they attach the two files (and `shasum -a 256` of the zip as `LyricBar-0.5.5.zip.sha256`) to the GitHub release, replacing the ones the workflow made. This is more work per release, and the release must be made by someone with write access to the repository.

**C. A signer repository on your friend's side (what this repository is set up for).**

Your friend keeps the certificate and the Apple login in their own repository and a workflow there (`sign.yml`) does the signing. This repository only asks it to run, after a release is published.

1. Your friend makes a fine-grained token on their account that can run workflows in their signer repository, and you store it here as the secret `SIGNER_TOKEN` (**Settings → Secrets and variables → Actions**).
2. You make a fine-grained token limited to this repository with **Contents: Read and write** and give it to your friend for their signer to upload with.
3. Publish a release as usual. The last step of the **Release** workflow, "Ask the signer repository to sign and notarize", starts `sign.yml`. A few minutes later (about three in the first run; allow ten) the `.dmg` and `.zip` on the release are replaced with the notarized ones. The step is skipped when `SIGNER_TOKEN` isn't set, or when this repository signs for itself.

Things to know:

- **Contents: Read and write is wide.** GitHub has no narrower permission for uploading to a release, so that token can also change files in this repository. Only give it to someone you trust, and keep their signer repository private and its access small. Revoke the token when they stop signing for you.
- **Between publishing and the swap the release holds the unsigned files.** Check the release page after ten minutes, and don't announce a release before then. Anyone who downloads in that window gets the unsigned build, which works but shows the warning. The same goes for an app that installs updates automatically and happens to check in that window; its next update would then change the signature and ask for the Spotify or Music permission once more.
- **The `.sha256` files** are made from the unsigned build first. The signer replaces them with the signed files' checksums (checked on 0.5.7: both match the files on the release). If a signer ever stops doing that, they no longer match; the app uses GitHub's own digest of the file first, but anyone checking a download by hand would see a mismatch.
- **The signer builds the app itself.** It does not sign the files made here, so anything only `scripts/build-app.sh` copies into the app is missing from what people download. That is how 0.7.61 to 0.7.65 went out without the networks that hear words. What the app needs is therefore put into the program itself (`Sources/LyricBarFiles`), and the **Published app** workflow downloads the signed `.dmg` and runs its self-test after each release.
- **The signer's entitlements matter.** A signed, hardened app can only talk to Spotify or Music if its entitlements include `com.apple.security.automation.apple-events`. The 0.5.7 build has it (checked in the binary's signature). If a release ever stops asking for that permission, look there first.
- **Tokens never go into a chat, an issue or a commit.** If one was pasted somewhere, make a new one and delete the old one.

## Update checksums

Every release carries a `.sha256` file for its zip and dmg. The in-app updater compares the download with the checksum (GitHub's own digest of the file, or that `.sha256` file) before it unpacks anything, and refuses to install a file that doesn't match. This catches damaged or truncated downloads; it is not a substitute for signing, because both the file and its checksum come from the same release.
