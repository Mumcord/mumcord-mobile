# Releasing Mumcord Mobile

Releases are built by GitHub Actions (`.github/workflows/release.yml`). Pushing a version tag such as `v0.1.0` builds the Android app, signs it with the release key and creates a **draft** GitHub release with these files:

| File                                    | What it is                                                                                     |
| --------------------------------------- | ---------------------------------------------------------------------------------------------- |
| `mumcord-mobile-0.1.0-arm64.apk`        | The app for Android 12 and later (64-bit ARM phones and tablets), signed with the release key |
| `SHA256SUMS`                            | Checksums of all files, so people can check their download                                     |
| `mumcord-mobile-0.1.0-android.cdx.json` | The SBOM of the Android app: a list of everything it is built from (CycloneDX format)          |
| `THIRD_PARTY_NOTICES-android.txt`       | The licences of all third-party software in the Android app                                    |
| `mumcord-mobile-0.1.0-ios.cdx.json`     | The SBOM of the iOS app of the same version (built by the iOS workflow, see below)             |
| `THIRD_PARTY_NOTICES-ios.txt`           | The licences of all third-party software in the iOS app, exactly as the app shows them         |

Nothing becomes public until you publish the draft. The same tag also builds the iOS app and uploads it to TestFlight, in its own workflow; see [iOS release (TestFlight)](#ios-release-testflight).

The same run also makes the **app bundle for Google Play**, `mumcord-mobile-0.1.0.aab` (Google Play accepts only this format, AAB, not APKs). It contains the same app as the APK, with the same version, and is signed with the same release key. It is not attached to the GitHub release; it is kept with the run, see [Upload to Google Play](#upload-to-google-play-manual-for-now).

## Versions

The tag decides the version; nobody changes it in the code by hand.

- The tag is `v` plus three numbers, for example `v0.1.0`, `v0.2.0`, `v1.0.0`. Tags with a suffix (`v0.1.0-rc.1`) are refused. The second and third number stay below 100.
- **Version name** (what people see): the tag without the `v`, for example `0.1.0`.
- **Version code** (what Android compares to decide that an APK is an update): first number × 10000 + second × 100 + third. `0.1.0` is 100, `0.2.3` is 203, `1.0.0` is 10000. Every new release must have a higher version than the last one, otherwise Android refuses to install it over the old one.
- Builds that are not releases (on your computer, in CI, test runs of this workflow) are version `0.1.0` with code 1, or `0.0.0-dryrun+<commit>` with code 1 in test runs.

The release notes name the Mumcord engine the app contains, read from `engine.lock.toml`: a Mumcord release such as `v0.9.0`, or a commit while the engine has no release yet. The workflow shows a warning in the second case. The specification wants a public release to contain a released engine, so pin a Mumcord release tag before the first public release where you can.

## One-time setup: the signing key

Android only installs an update when it is signed with the same key as the installed app. **The key is the app's permanent identity.** If it is lost, nobody can update any more: every user has to uninstall the app (and loses their data on the phone) and install it again. If someone else gets it, they can make an "update" that Android accepts. So:

- the key exists only in two places: the GitHub environment below and your offline backup;
- it never goes into the repository, a chat, an email or a cloud folder.

### 1. Create the key (once, on your computer)

You need `keytool`, which comes with every Java installation (on a developer machine of this project: `~/.local/share/mumcord/jdk-*/bin/keytool`). Run in a terminal, in a folder outside the repository:

```sh
keytool -genkeypair -v -keystore mumcord-mobile-release.p12 -storetype PKCS12 \
  -alias mumcord-mobile -keyalg RSA -keysize 4096 -validity 10000 \
  -dname "CN=Mumcord Mobile, O=Mumcord"
```

It asks for a password twice. Choose a long one (a password manager can make one). The key is valid for about 27 years. Its alias, the name inside the file, is `mumcord-mobile`.

Write down the key's fingerprint; people can compare it with the one of a downloaded APK:

```sh
keytool -list -v -keystore mumcord-mobile-release.p12 | grep SHA256
```

### 2. Make the offline backup

Copy `mumcord-mobile-release.p12` to at least two offline places (for example two USB sticks kept in different places) and store the password in your password manager. Check once that the copy opens: `keytool -list -keystore <copy>` with the password.

### 3. Create the GitHub environment `android-release`

The release key is only given to the signing step of a tagged release. An environment makes GitHub enforce that.

1. Open the repository on GitHub → **Settings** → **Environments** → **New environment**.
2. Name: `android-release` (exactly this). Click **Configure environment**.
3. Under **Deployment branches and tags**, choose **Selected branches and tags** → **Add deployment branch or tag rule** → **Ref type: Tag**, pattern `v*` → **Add rule**. Now no branch and no pull request can use the key, only version tags.
4. Optional: under **Required reviewers** add yourself. Every release then waits until you click **Approve** in the run.

### 4. Add the four secrets to the environment

On the same page, under **Environment secrets**, click **Add environment secret** four times:

| Name                        | Value                                                                    |
| --------------------------- | ------------------------------------------------------------------------ |
| `ANDROID_KEYSTORE_BASE64`   | The key file as text (base64), see below                                 |
| `ANDROID_KEYSTORE_PASSWORD` | The password you chose in step 1                                         |
| `ANDROID_KEY_ALIAS`         | `mumcord-mobile`                                                         |
| `ANDROID_KEY_PASSWORD`      | The same password as `ANDROID_KEYSTORE_PASSWORD` (PKCS12 files have one) |

The key file as text: on Linux `base64 -w0 mumcord-mobile-release.p12 > keystore.txt`, on macOS `base64 -i mumcord-mobile-release.p12 -o keystore.txt`. Open `keystore.txt`, copy everything into the secret, then delete `keystore.txt`. With the GitHub command line tool instead of the web page:

```sh
base64 -w0 mumcord-mobile-release.p12 | gh secret set ANDROID_KEYSTORE_BASE64 --env android-release --repo Mumcord/mumcord-mobile
gh secret set ANDROID_KEYSTORE_PASSWORD --env android-release --repo Mumcord/mumcord-mobile
gh secret set ANDROID_KEY_ALIAS --env android-release --repo Mumcord/mumcord-mobile --body mumcord-mobile
gh secret set ANDROID_KEY_PASSWORD --env android-release --repo Mumcord/mumcord-mobile
```

(`gh secret set` without `--body` asks for the value, so the password does not end up in your shell history.)

Secrets cannot be read back, not even by you; the offline backup is the only copy you can open.

## Each release

### 1. Prepare

- `CHANGELOG.md` on `main` has a section for the version, headed `## [0.1.0]` (a date may follow), or a plain `## [Unreleased]` section. Its text becomes "What's new" in the release notes, so write it for users.
- `engine.lock.toml` and `Cargo.toml` pin the engine you want to ship (ideally a Mumcord release tag).
- Work through the manual device checklist, [docs/device-checklist.md](docs/device-checklist.md).
- CI on `main` is green.

### 2. Tag

```sh
git switch main
git pull
git tag -a v0.1.0 -m "Mumcord Mobile 0.1.0"
git push origin v0.1.0
```

### 3. Wait for the workflow

Open **Actions** → **Release** and follow the run of the tag (about 30 to 60 minutes). Its jobs:

1. **Build the release APK**: works out the version from the tag, generates the third-party notices first (they are bundled into the APK for About → Third-party licences), builds the release APK and the app bundle for Google Play (arm64 only, without signing), checks that the APK is the product (`scripts/check-release-apk.sh`: right app id and version, not debuggable, no debug-only screens or test switches, exactly the generated notices inside), checks the app bundle by the same rules (`scripts/check-release-aab.sh`, which uses Google's `bundletool` to turn the bundle into an APK first), and writes the SBOM and the release notes. It fails when a dependency has a licence that is not allowed (`about.toml`). The release build shrinks the app: R8 removes unused Kotlin code and resources and renames the rest, and the engine library is packaged without its symbols. What turns a crash report back into readable names is kept for 90 days as the run artifact `android-symbols` (the unstripped engine libraries and R8's `mapping.txt`); download it and keep it with your release records if crash reports of that version may come in later.
2. **Sign with the release key**: the only job that gets the secrets of `android-release`. It signs the APK with APK signature schemes v2 and v3 (`scripts/sign-apk.sh`), checks the signature and writes `SHA256SUMS`. It signs the app bundle with the same key (`scripts/sign-aab.sh`, with Java's `jarsigner`) and checks that signature too. The signed bundle is kept for 90 days as the run artifact `play-bundle`; its SHA-256 checksum is shown on the run's summary page.
3. **Create the draft release**: waits until the iOS workflow of the same tag (**Release iOS**) has built and checked its archive and kept the iOS notices and SBOM as its run artifact `ios-release-files` (usually already done; it waits at most two hours), adds them to the files, writes `SHA256SUMS` for all files again, attaches everything and writes the notes. This job is the only one that writes the draft, so the Android and iOS files can never overwrite each other. If the iOS build failed, it stops without a draft: fix the iOS build, rerun it, then rerun this job. Running it again for the same tag replaces the files of the draft; a published release is never changed.

### 4. Check and publish

1. Open **Releases** on GitHub; the new release is marked **Draft**.
2. Check the notes (engine line, download section, "What's new") and the six files.
3. Optionally install the APK on a phone over the previous version: it must install as an update and keep all data.
4. Click **Publish release**.

### 5. After the release

Rename `## [Unreleased]` in `CHANGELOG.md` to `## [0.1.0] - <date>` and start a new empty `## [Unreleased]` section on top, in a normal pull request.

## Upload to Google Play (manual for now)

The app bundle is uploaded to Google Play by hand, into **internal testing** only (a closed group of testers you invite). The public store release and an automatic upload come later (specification, decision D-14).

### Once, before the very first upload: Play App Signing with our own key

Google Play signs the APKs it gives to phones with an **app signing key**. By default Google makes a new key for that, and then APKs from Google Play and from the GitHub release could not update each other. So Google Play must use **our release key** instead:

1. Play Console → the app → **Setup** → **App signing**.
2. Choose **Use a different key** → **Export and upload a key from Java keystore**.
3. Google's PEPK tool encrypts the release key for Google; the product manager does this once on their own computer, with Claude's help, from the offline backup of the key. The key never goes to the repository or CI for this.

Do this before the first upload: the app signing key is fixed with the first upload and cannot simply be changed afterwards. Our release key then also is the **upload key**: Google Play only accepts bundles signed with it, which is what the workflow does.

### Each release

1. In the run of the tag (**Actions** → **Release** → the run), download the artifact **`play-bundle`** at the bottom of the summary page. It is a zip file; inside is `mumcord-mobile-0.1.0.aab`. Optionally compare its SHA-256 checksum with the one on the summary page.
2. Play Console → the app → **Test and release** → **Internal testing** → **Create new release**.
3. Under **App bundles**, upload the `.aab` file. Google Play reads the version from it; it must be higher than the last uploaded one, which the tag rules above guarantee.
4. Enter the release notes (the "What's new" text of `CHANGELOG.md`), **Next**, then save and roll it out to internal testing (it goes only to the internal testers).

The first upload must be done this way by hand in any case: Google Play allows an automatic upload only after the app has a first release in the Play Console. The artifact is kept for 90 days; download it within that time.

## Test run without the release key

Every pull request that changes the release pipeline (the workflow, its scripts, `about.toml`, the app's build file and R8 rules or the version catalog) runs the same build as a test, and **Actions → Release → Run workflow** starts one by hand. A test run signs with a throwaway key made inside the job, never touches the environment or its secrets, and creates no release. Its files, including the app bundle signed with the throwaway key, are kept for 14 days as the run artifact `android-dry-run`. Its APK cannot update a real release, and Google Play refuses its app bundle: its key and version code differ.

## Building and checking a release locally

The same scripts work on a developer machine (toolchain from `scripts/setup-android.sh`, plus `cargo-about` and `cargo-cyclonedx` at the versions in `scripts/license-tools.env`):

```sh
eval "$(scripts/setup-android.sh --env)"
(cd android && ./gradlew :app:cyclonedxDirectBom -Pmumcord.versionName=0.1.0 -Pmumcord.versionCode=100)
scripts/generate-notices.sh 0.1.0 android/app/build/reports/cyclonedx-direct/bom.json THIRD_PARTY_NOTICES-android.txt
(cd android && ./gradlew assembleRelease bundleRelease -Pmumcord.versionName=0.1.0 -Pmumcord.versionCode=100 \
  "-Pmumcord.noticesFile=$PWD/../THIRD_PARTY_NOTICES-android.txt")
scripts/check-release-apk.sh android/app/build/outputs/apk/release/app-release-unsigned.apk 0.1.0 100 \
  android/app/build/outputs/mapping/release/mapping.txt THIRD_PARTY_NOTICES-android.txt
BUNDLETOOL_JAR=<path of bundletool-all-1.18.3.jar> scripts/check-release-aab.sh \
  android/app/build/outputs/bundle/release/app-release.aab 0.1.0 100 \
  android/app/build/outputs/mapping/release/mapping.txt THIRD_PARTY_NOTICES-android.txt
scripts/generate-sbom.sh 0.1.0 android/app/build/reports/cyclonedx-direct/bom.json mumcord-mobile-0.1.0-android.cdx.json
```

Without `-Pmumcord.noticesFile` the APK carries only the hand-written `THIRD_PARTY_NOTICES` of the repository with a note; `check-release-apk.sh` without its last argument accepts that, the release workflow never does.

`bundletool` is Google's tool for app bundles: download the version the workflow pins (step "Download bundletool" in `.github/workflows/release.yml`) from its GitHub releases and check its SHA-256 checksum against the one there.

`scripts/sign-apk.sh` and `scripts/sign-aab.sh` sign with any key given through their environment variables; never use the release key on a developer machine.

## iOS release (TestFlight)

The iOS app goes to **TestFlight**, Apple's test channel, for the **internal testers** first. It is built by its own workflow, `.github/workflows/release-ios.yml` (**Actions** → **Release iOS**), which starts on the same version tag as the Android release. Nothing goes to the App Store or to external testers automatically.

### What happens on a tag

1. **Build the iOS archive** (macOS runner, no secrets): first generates the iOS app's third-party notices (`scripts/generate-notices.sh --ios`: the fonts, icons and video codecs, the full font licences, and the Rust crates of the bridge as built for `aarch64-apple-ios`; the app has no Swift packages or other vendored code) and its SBOM (`scripts/generate-sbom.sh --ios`, CycloneDX: the Rust crates of the bridge for iPhones plus libvpx, dav1d and libopus). It fails when a dependency has a licence that is not allowed (`about.toml`). Then it builds the engine bridge for iPhones and iPads (`aarch64-apple-ios`) and an unsigned Release archive (`scripts/build-ios.sh --archive`), then checks it (`scripts/check-release-ios.sh`): right app and bridge ids, version and build number, built for devices only (no simulator code), none of the debug-only code (fake engine, test switches), no test bundles, and exactly the generated notices inside for About → Third-party licences (the hand-written part that development builds carry is refused). Only then are the notices and the SBOM kept as the run artifact `ios-release-files`, which the Android workflow puts into the draft GitHub release. The crash symbols (dSYMs) are kept for 90 days as the run artifact `ios-symbols`.
2. **Sign and upload to TestFlight** (the only job with the secrets of `ios-release`): puts the distribution certificate into a temporary keychain and installs the provisioning profile (`scripts/ios-signing.sh`), signs and exports the `.ipa` for the App Store (`scripts/export-ios.sh`), checks it again (with the same notices) plus the signature, the embedded profile and the entitlements, and uploads it to App Store Connect with Xcode's `altool` and the API key. At the end the keychain, the profile and the key file are removed again, also when a step failed. The signed `.ipa` is kept for 30 days as the run artifact `ios-app-store`.

### Versions and build numbers

- **Version** (`CFBundleShortVersionString`, what testers see): the tag without the `v`, by the same rule as Android (`scripts/release-version.sh`): `v0.1.0` → `0.1.0`.
- **Build number** (`CFBundleVersion`): the run number of the workflow **Release iOS** and the attempt, for example `57.1`; a rerun of the same run gets `57.2`. Apple refuses a build number it has already seen for a version, and run numbers only grow, so every upload gets a new one. Test runs (pull requests, manual start) build version `0.0.0` and never upload.
- Used by hand once: version `0.1.0`, build number `1` was the test upload from a developer Mac that proved the setup on 6 December 2026 (it is in TestFlight). The workflow's numbers always have two parts, such as `57.1`, and so never repeat it.
- If the workflow file is ever renamed, GitHub starts its run numbers at 1 again: then build numbers could repeat. Keep the file name.

### Where to see the build

1. [App Store Connect](https://appstoreconnect.apple.com) → **Apps** → **Mumcord** → **TestFlight**.
2. The build appears under **iOS Builds** with the version and build number, first as **Processing** (usually 10 to 30 minutes), then ready. Apple sends an email when processing is done or failed.
3. **Export compliance**: the app answers Apple's encryption question itself: its Info.plist sets `ITSAppUsesNonExemptEncryption` to `NO` (the product manager's decision of 2026-12-06: only standard encryption, free for everyone, public source code). A build therefore does not stop at **Missing Compliance**. If the app ever adds other encryption, this answer has to be checked again.
4. **Internal testers**: **TestFlight** → **Internal Testing** → a group (create one, for example "Mumcord team", once) → add members of your App Store Connect team. With **Automatic distribution** on, every new build goes to the group by itself; otherwise add the build to the group by hand. Testers install the **TestFlight** app from the App Store and get an invitation by email.
5. External testers and the public TestFlight link need Apple's beta review and are a separate step later.
6. **The link of the update notice**: the app's update notice ("Version X is available.") opens the TestFlight page whose address is the repository variable `IOS_TESTFLIGHT_URL` (**Settings** → **Secrets and variables** → **Actions** → **Variables**), for example the public TestFlight link `https://testflight.apple.com/join/…` once it exists. Only an `https` address counts; while the variable is not set, the notice only names the version and has no button.

### One-time setup: the environment `ios-release`

Like Android, the secrets are only given to the job of a version tag. The environment **`ios-release`** exists (Settings → Environments), with **Deployment branches and tags** limited to tags `v*`. Its secrets:

| Name                               | What it is                                                                                      |
| ---------------------------------- | ----------------------------------------------------------------------------------------------- |
| `IOS_DISTRIBUTION_CERT_P12_BASE64` | The certificate "Apple Distribution" with its private key, as a .p12 file in base64             |
| `IOS_DISTRIBUTION_CERT_PASSWORD`   | The password of that .p12 file                                                                  |
| `IOS_PROVISIONING_PROFILE_BASE64`  | The App Store provisioning profile "Mumcord App Store" (app id `app.mumcord.mobile`), in base64 |
| `APPLE_TEAM_ID`                    | The Apple developer team id (ten characters)                                                    |
| `APP_STORE_CONNECT_API_KEY_BASE64` | The App Store Connect API key (the `AuthKey_<id>.p8` file), in base64                           |
| `APP_STORE_CONNECT_KEY_ID`         | The id of that API key                                                                          |
| `APP_STORE_CONNECT_ISSUER_ID`      | The issuer id shown above the list of API keys in App Store Connect                              |

The certificate, the profile and the API key are **never** in the repository, a chat or an email; keep the originals in your password manager or offline backup. Secrets cannot be read back; to change one, set it again, for example `base64 -i mumcord-app-store.mobileprovision | gh secret set IOS_PROVISIONING_PROFILE_BASE64 --env ios-release --repo Mumcord/mumcord-mobile`.

### Renewing the certificate and the profile (before 6 December 2027)

The distribution certificate and the provisioning profile expire on **6 December 2027**. After that no new build can be signed (apps already installed through TestFlight keep their own 90-day limit). Renew them a few weeks before:

1. [developer.apple.com](https://developer.apple.com/account) → **Certificates, Identifiers & Profiles** → **Certificates** → **+** → **Apple Distribution**, with a new certificate signing request. Download the certificate and export it together with its private key as a .p12 file with a new password.
2. **Profiles** → **+** → **App Store Connect** (distribution) → app id `app.mumcord.mobile` → the new certificate → name it, for example "Mumcord App Store". Download it.
3. Replace the secrets `IOS_DISTRIBUTION_CERT_P12_BASE64`, `IOS_DISTRIBUTION_CERT_PASSWORD` and `IOS_PROVISIONING_PROFILE_BASE64` in `ios-release`. The workflow reads the profile's id from the file itself; nothing in the repository changes.
4. Revoke the old certificate only after a release with the new one went through.

The API key does not expire, but can be revoked in App Store Connect → **Users and Access** → **Integrations**; then make a new one (role **App Manager**) and replace the three `APP_STORE_CONNECT_*` secrets.

### Test run without secrets

Every pull request that changes the iOS release pipeline (the workflow, its scripts, `scripts/build-ios.sh`, `ios/project.yml`), and **Actions → Release iOS → Run workflow**, builds and checks the archive, the notices and the SBOM as a test and keeps them as the run artifacts `ios-archive` (14 days) and `ios-release-files`. It never uses the environment, signs nothing and uploads nothing. Signing, export and upload only run for a version tag.

### Building and signing locally

On a Mac with the tools of `scripts/build-ios.sh`, `cargo-about` and `cargo-cyclonedx` (versions in `scripts/license-tools.env`), and the certificate and profile at hand (never in the repository folder):

```sh
scripts/generate-notices.sh --ios 0.1.0 THIRD_PARTY_NOTICES-ios.txt
scripts/generate-sbom.sh --ios 0.1.0 mumcord-mobile-0.1.0-ios.cdx.json
MUMCORD_NOTICES_FILE="$PWD/THIRD_PARTY_NOTICES-ios.txt" scripts/build-ios.sh --archive 0.1.0 1
scripts/check-release-ios.sh ios/build/Mumcord.xcarchive 0.1.0 1 THIRD_PARTY_NOTICES-ios.txt
IOS_CERTIFICATE_PASSWORD=<password> scripts/ios-signing.sh install <distribution.p12> <profile.mobileprovision>   # prints the profile UUID
scripts/export-ios.sh ios/build/Mumcord.xcarchive ios/build/export <team id> <profile UUID>
scripts/check-release-ios.sh ios/build/export/Mumcord.ipa 0.1.0 1 <team id> <profile UUID>
scripts/ios-signing.sh remove
```

Upload by hand only in an exception, and never with a build number the workflow could use.
