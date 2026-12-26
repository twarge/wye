# App Store submission

As in Twarge’s other apps, `.github/workflows/ci.yml` builds and tests each
push. `.github/workflows/appstore.yml` archives, signs and uploads Wye for
iOS (iPhone and iPad) and macOS.

## Once: repository secrets

Check which secrets the repository inherits from the organization. Add any
missing values under Settings ▸ Secrets and variables ▸ Actions.

| Secret | What it is |
| --- | --- |
| `ASC_KEY_ID` | App Store Connect API key ID (10 characters). |
| `ASC_ISSUER_ID` | App Store Connect issuer ID (a UUID). |
| `ASC_KEY_P8` | The contents of `AuthKey_<KEYID>.p8`, pasted as text, not base64. |
| `BUILD_CERTIFICATE_BASE64` | An Apple Development `.p12` for team 257KW9ZJFP, base64-encoded. |
| `P12_PASSWORD` | The password the `.p12` was exported with. |

Create the key in App Store Connect ▸ Users and Access ▸ Integrations ▸
App Store Connect API. Cloud signing requires the Admin role. The workflow
checks each secret’s format without printing its value.

Grant the repository access to the `xcode-27` runner group. Both workflows
select Xcode 27.1 through `DEVELOPER_DIR`.

## Once: the App Store Connect record

One app record serves both platforms (Universal Purchase), keyed on the
bundle ID both builds share.

1. Certificates, Identifiers & Profiles ▸ Identifiers: register the explicit
   App ID `com.twarge.app.wye`, and the identifiers its extensions need
   (next section). Cloud signing makes the profiles.
2. App Store Connect ▸ Apps ▸ New App: platforms **iOS** and **macOS**, name
   **Wye** (have a fallback such as "Wye Git" if the name is taken),
   primary language English (U.S.), bundle ID `com.twarge.app.wye`, a SKU
   such as `wye`, full access.
3. Pricing and Availability: free, all territories.
4. App Information: category **Developer Tools**, secondary
   **Productivity**. Content rights: the app shows no third-party content.
5. Fill in the answers below, the URLs, the description and the screenshots
   for each platform's version page.

## Once: extensions and the app group

The app carries four extensions, each with its own bundle ID under the app's:

| Target | Bundle ID | Platforms | What it is |
| --- | --- | --- | --- |
| WyeWidgets | `com.twarge.app.wye.widgets` | iOS, macOS | The Unpushed Changes and Repository widgets and the Fetch All control. |
| WyeShare | `com.twarge.app.wye.share` | iOS | Share sheet ▸ Clone in Wye. |
| WyeFiles | `com.twarge.app.wye.files` | iOS | The Wye location in the Files app (a File Provider extension). |
| WyeFinder | `com.twarge.app.wye.finder` | macOS | Badges on changed files and Open in Wye in the Finder (a Finder Sync extension). |

The app and extensions share `group.com.twarge.app.wye`. Wye writes
repository status there for widgets. The share extension passes clone URLs
through the group, and the File Provider stores repositories there for Files.
Check the group ID in `Sources/WyeShared/SharedContainer.swift` and these entitlements.

- iOS: `App/Wye-iOS.entitlements`,
  `Extensions/Widgets/Widgets-iOS.entitlements`,
  `Extensions/Share/Share.entitlements` and
  `Extensions/Files/Files.entitlements`. The Files extension also names it
  as `NSExtensionFileProviderDocumentGroup` in `Extensions/Files/Info.plist`:
  its storage is the group container's `File Provider Storage` folder.
- macOS: `App/Wye.entitlements`,
  `Extensions/Widgets/Widgets-macOS.entitlements` and
  `Extensions/Finder/Finder.entitlements`. The `group.` form on the Mac
  needs a provisioning profile that names the group for every build, local
  ones included. (The Mac had the team-prefixed
  `257KW9ZJFP.com.twarge.app.wye` before, which needs none.)

### Register the group and extension IDs

In Certificates, Identifiers & Profiles, the owner completes these steps once.

1. Under Identifiers ▸ App Groups ▸ +, register `group.com.twarge.app.wye`
   with the description "Wye".
2. Under Identifiers ▸ App IDs, register the four explicit extension IDs
   in the table above. Select the platforms listed for each target.
3. Enable **App Groups** on `com.twarge.app.wye` and all four extension IDs.
   Select `group.com.twarge.app.wye` on each. The File Provider extension
   needs no additional capability.

The extensions ship in the app archive and share its App Store Connect
record. Cloud signing (`-allowProvisioningUpdates` with the API key) creates
the profiles. If a profile lacks the App Groups entitlement, repeat step 3
for that identifier.

### Local signing

Sign in to the team in Xcode and enable automatic signing. For a Mac build,
Xcode uses the development certificate and creates Mac team profiles for
the app, widgets and Finder extension. Each profile must include the group.
The project sets `REGISTER_APP_GROUPS` so Xcode can register it.
Once the profiles exist, `make build` uses them.

The Files and share extensions ship only on iOS. A physical iPhone or iPad
requires registered identifiers, which automatic signing can create.
The simulator needs no profile. CI sets `CODE_SIGNING_ALLOWED=NO`.

### System integration

Siri, Shortcuts and Spotlight need no setup: the App Intents (Pull, Fetch,
Push, Open, Get Status, Commit, Check Out, Stash for a repository, and
Fetch All, Pull All, Find Unpushed, Clone) are in WyeUI and reach the app's
`Metadata.appintents` because WyeUI is linked statically into the app, with
the App Shortcuts phrases ("Pull Horizontal in Wye"). The intents behind the
widgets' buttons and the control are in WyeShared, which the widget
extension links statically too. The app, which reaches WyeShared only
through WyeUI, also names `WyeSharedIntentsPackage` in an
`AppIntentsPackage`.

Background work on iOS needs only what `App/Info-iOS.plist` already has:
`com.twarge.app.wye.transfer.*` under `BGTaskSchedulerPermittedIdentifiers`
for the continued processing tasks that carry a clone, fetch, pull or push
on in the background, and `processing` under `UIBackgroundModes`.

## iCloud

Both iCloud features default to off.

- **SSH keys in iCloud Keychain** (Settings ▸ SSH Keys). Wye marks ordinary
  Keychain items for sync. No developer account changes are needed.
- **Settings sync** (Settings ▸ System on the Mac, Settings ▸ iCloud on
  iOS). Wye uses iCloud’s key-value store. Check all three build settings.

  1. Certificates, Identifiers & Profiles ▸ Identifiers ▸
     `com.twarge.app.wye`: **iCloud** enabled (no container is needed for
     the key-value store).
  2. `App/Wye.entitlements` and `App/Wye-iOS.entitlements` carry

     ```xml
     <key>com.apple.developer.ubiquity-kvstore-identifier</key>
     <string>$(TeamIdentifierPrefix)$(CFBundleIdentifier)</string>
     ```

  3. `WyeSyncsSettingsWithICloud` is true in `App/Info-iOS.plist` and
     `App/Info-macOS.plist`, which is what shows the setting.

  A signed build therefore needs a provisioning profile that includes
  iCloud: `make build` fails with "doesn't include the iCloud capability"
  until Xcode, signed in to the team, has made one (or pass
  `-allowProvisioningUpdates` through `XCODE_FLAGS`). Unsigned builds
  (`CODE_SIGNING_ALLOWED=NO`) are unaffected.

## Each release

1. Set `MARKETING_VERSION` in both project configurations in
   `Wye.xcodeproj/project.xcproj`. All targets inherit it so the extensions
   match the app. You can also supply the version when running the workflow.
2. Push a tag (`git tag v0.2.0 && git push origin v0.2.0`) or choose
   Actions ▸ **App Store** ▸ Run workflow and optionally enter a version.
3. Wait for CI to finish the tests and Release builds for macOS and the
   iOS Simulator. The workflow processes iOS first, then macOS. For each,
   `scripts/check-appstore-version.swift` checks that the version exceeds
   the last approved version. The workflow archives build `<run>.<attempt>`
   and exports with `destination: upload` to App Store Connect. GitHub
   retains the archive and dSYMs as a workflow artifact for 90 days.
4. After processing, select the builds on each platform’s version page
   (or in TestFlight) and submit for review.

A release can be reproduced locally with the same flags, given the API key:

```bash
make archive upload PLATFORM=iOS \
  XCODE_FLAGS='-authenticationKeyPath /path/AuthKey.p8 -authenticationKeyID ABC123 -authenticationKeyIssuerID 1234-...'
```

## Review notes

Replace the repository placeholder before pasting these notes into
App Review Information ▸ Notes. Leave the demo account blank.

> Wye is a Git client for browsing and editing repositories. You can use
> it without creating an account or signing in.
>
> Wye reads and writes folders you select. On Mac, choose a folder in the
> Open panel. The sandboxed app uses the user-selected read-write entitlement
> and security-scoped bookmarks to retain access across launches.
>
> On iPhone and iPad, select a folder in the Files picker. Wye stores new
> and cloned repositories in its own storage. Its File Provider extension
> exposes them under "Wye" in Files so other apps can edit them in place.
> Older repositories remain visible in the app’s Documents folder in Files.
>
> Choose Clone, enter a public HTTPS URL such as
> REPLACE-WITH-A-SMALL-PUBLIC-REPOSITORY and open the repository.
> Browse history, inspect a commit or explore the working copy without
> credentials. Pushing to a remote needs the user's own access token for
> that host, which is stored in the Keychain and sent only to that host.
> SSH remotes log in with an SSH key the user creates or imports in
> Settings ▸ SSH Keys, also kept in the Keychain.
>
> The app connects only to the git remotes the user configures, over HTTPS
> or SSH.
> It collects no data and contains no analytics or advertising. It is free
> and open source under the Apache License 2.0.

## Export compliance

`ITSAppUsesNonExemptEncryption` is `false` in both Info.plists, so App Store
Connect does not ask. That answer was written when the only encryption was
HTTPS through the system TLS stack and the Keychain: libgit2 is built
against Secure Transport with no crypto library of its own, and its SHA-1
and SHA-256 hashing is not encryption.

**Before the next upload, the owner needs to reassess the exemption for SSH.**
The current implementation uses the following components.

- The SSH protocol (key exchange, encrypted transport, public-key login) is
  implemented inside the app by swift-nio-ssh, Apple's open-source Swift
  package, in a copy kept in Vendor/swift-nio-ssh with RSA keys added to it.
  libgit2 is still built without SSH, libssh2 or OpenSSL.
- Every cryptographic primitive it uses comes from the operating system's
  CryptoKit, through swift-crypto (which on Apple platforms only forwards to
  CryptoKit; its BoringSSL copy is not compiled): AES-GCM, Curve25519 and
  NIST-curve ECDH, ML-KEM-768 (the post-quantum half of the
  `mlkem768x25519-sha256` key exchange), Ed25519 and ECDSA signatures,
  SHA-2. RSA signatures
  (PKCS #1 v1.5 with SHA-256 or SHA-512) and RSA key generation come from
  the Security framework (`SecKey`), not from swift-crypto's BoringSSL.
- One algorithm is the app's own: bcrypt_pbkdf (on a small Blowfish), used
  only to decrypt a passphrase-protected private key file the user imports.
  AES-CTR for that comes from the system's CommonCrypto.
- All of it is standard, published algorithms in a standard protocol, in a
  free, open-source, mass-market app.

The original answer relied on Apple’s exemption for encryption "limited
to that within the operating system". The open question is whether that
exemption covers an in-app SSH implementation using system primitives.
Review App Information ▸ App Encryption Documentation in App Store Connect
or remove the key to see the questions.

1. "Does your app use encryption?" — yes, now beyond HTTPS.
2. Whether it qualifies for an exemption: either the operating-system one,
   or, if not, the one for standard encryption in a mass-market product;
   open-source publication may also bear on it. If the answer is that it
   is exempt, `false` can stay; if not, set the key to `true` and file
   what App Store Connect asks for (and check whether the French
   declaration applies for distribution in France).

This is not legal advice; Apple's "Complying with Encryption Export
Regulations" page and the BIS rules are the references.

## App Privacy

App Store Connect ▸ App Privacy: **Data Not Collected**. Wye has no server;
what it reads stays on the device except what the user pushes to their own
remotes, which is the app's function and not collection. No tracking.

`App/Resources/PrivacyInfo.xcprivacy`, in both bundles, says the same and
declares the required-reason APIs the app and its compiled-in libgit2 use:

| Category | Reason | Why |
| --- | --- | --- |
| File timestamp | 3B52.1, C617.1 | libgit2 compares working-tree files' times with the index; files are in user-chosen folders or the app container. |
| System boot time | 35F9.1 | libgit2's monotonic clock (`mach_absolute_time`) times progress and seeds its random numbers. |
| User defaults | CA92.1 | SwiftUI scene storage and the app's own preferences. |

Provide a privacy policy URL that explains these practices.

## Age rating

Answer **None** or **No** to every question: no violence, mature themes,
gambling, contests, unrestricted web access, user-generated content shared
between users, or messaging. The result is 4+ (and the equivalent on every
platform).

## Still needed

- **App Privacy**: with settings sync or SSH keys in iCloud Keychain
  turned on, the user's own data goes to the user's own iCloud. Neither
  reaches the developer, so the answers above stand; say so in the review
  notes if asked.
- **Apple Intelligence**: drafting a commit message runs on the device
  with the system's model without sending the changes off device.

- **Screenshots**, made from the app:
  - iPhone 6.9" display: 1320 × 2868 (or 1290 × 2796), portrait, 1–10.
  - iPad 13" display: 2064 × 2752 (or 2048 × 2732), 1–10.
  - `scripts/screenshots.sh` makes the iPad shots (2064 × 2752, portrait),
    the iPhone shots (1206 × 2622, the 6.3" size) and the Mac ones
    (2480 × 1560), light and dark, in `build/screenshots/capture/`.
  - Mac: 16:10, 2880 × 1800 (or 2560 × 1600, 1440 × 900, 1280 × 800), 1–10.
- **Description, keywords, promotional text** for each platform.
- **Support URL** and **privacy policy URL**; a marketing URL is optional.
- **Copyright** line: "2026 Twarge LLC".
- A small public repository to name in the review notes.
