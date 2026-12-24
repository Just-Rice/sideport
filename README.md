# Sideport

A Mac app for sideloading IPAs onto an iPhone with your Apple ID and keeping them signed.

Every app is a bar that ends on the day it stops opening. Orange ones need doing. Press **Refresh**, and that's the week sorted.

![The week: each app is a bar ending on the day it stops opening](docs/week.jpg)

## Download

Get `Sideport-<version>.zip` from [Releases](../../releases/latest), unzip it and move `Sideport.app` to Applications. It runs on macOS 13 or later, on Apple silicon and Intel.

Sideport isn't notarized, so macOS blocks it the first time. Right-click the app and choose **Open**, or on macOS 15 and later open it once, then go to **System Settings → Privacy & Security** and click **Open Anyway**. You can also run:

```
xattr -dr com.apple.quarantine /Applications/Sideport.app
```

You need your phone connected by USB the first time so it can be paired (iOS only pairs over a cable). Then click the phone's name at the top, choose **Phones and What's on Them**, press **Turn on Wi-Fi** and unplug it: from then on Sideport installs and refreshes over Wi-Fi whenever the phone is on the same network. Developer Mode has to be on (Settings → Privacy & Security → Developer Mode), which iOS asks for after the first install.

Your Apple ID password only goes to Apple. Sideport stores the login token and signing key in `~/Library/Application Support/Sideport` on your Mac. Using a spare Apple ID for sideloading is a good idea anyway.

## What it does

- **The week.** Every app on the phone as a bar across the next 7 days, ending on the day it stops opening. A paid account's apps last a year, so when they're all signed for that long it shows 12 months instead.
- **One button.** **Refresh 2** (⌘R) does what's running out or has a newer IPA, one app after another. **Stop after this app** (⌘.) finishes the current one and leaves the rest. **Refresh All** (⇧⌘R) does everything on the phone.
- **The menu bar panel** shows the same week and the same button, with the number of apps to refresh next to the icon.
- **Keeps your app data.** A refresh reuses the bundle ID already on the phone, so the app is replaced in place and keeps its saves.
- **Refreshes on its own.** With the phone around (USB or Wi-Fi) and Sideport in the menu bar, apps under 2 days left are refreshed without you. If one fails it's tried again, less often each time, and if the phone drops out partway the app finishes when it's back. You hear about it the day before an app stops opening, or when it needs you to do something.
- **Says what went wrong.** When an app doesn't make it over, Sideport says what's safe, what happens next and how to try again. **Copy details** has the full error.
- **Undo.** Taking an app off the phone counts down 8 seconds first, with a button to keep it. Removing one from Sideport can be undone too.
- **Free Apple ID limits, in one place.** How many of the 3 apps and 10 weekly App IDs you've used. With 3 apps on the phone, installing another asks which one makes room, and the old one only comes off once the new one is signed. With no App IDs left, Sideport can install it the day one comes back.
- **No cable needed after the first time.** **Turn on Wi-Fi** switches on the phone's Wi-Fi connections (no trip to Finder). Sideport also keeps the phone's pairing, so when macOS loses track of it on Wi-Fi, Sideport connects to it directly, finding it with Bonjour if its IP address changed. **Forget pairing** deletes the saved pairing.
- **Your IPA folder.** Every IPA in `~/IPAs` that isn't on the phone is listed under the week, ready to install. An app whose IPA changed says so on its bar.
- **Customise each app**, saved and repeated on every refresh:
  - name, icon (drop any image on it), bundle ID (automatic, with your team ID added, or the app's own), version
  - remove device restrictions, lower or set the minimum iOS, 120 Hz ProMotion, Game Mode, iPad full screen, Liquid Glass, remove URL schemes
  - show the app's documents in the Files app
  - remove app extensions and the Watch app (each one costs a free account an App ID)
  - inject tweaks (.deb, .dylib, .framework) with ElleKit, your own Cydia Substrate, or no loader at all; replace files inside the app
  - allow debugging (get-task-allow) for emulators that need JIT. Apple ID signing always includes it; for ad-hoc signing it's a switch
- **Signing:** your Apple ID (free or paid), your own certificate and provisioning profile, or ad-hoc for TrollStore and jailbroken phones. Any of them can save a signed IPA as a file instead of installing.
- **Apple ID page:** sign in with two-factor (device code or text message), see and delete App IDs, see and revoke certificates.
- **Phones page:** every connected phone, what's installed on it, and take apps off it.
- **Moving from Sideloadly:** **Bring Apps Over from Sideloadly** (Apps menu) brings in every app Sideloadly installed, with its custom name and bundle ID. Sideport signs with Sideloadly's existing certificate while it's still valid, so nothing gets revoked and apps you installed with Sideloadly keep working.
- Double-click an IPA in Finder, or drop it on the window or the Dock icon, to install it.

## Building

Needs Xcode (15 or later) and Rust (`brew install rust`).

```
./build.sh             # builds build/Sideport.app
./build.sh --install   # and copies it to ~/Applications
./build.sh --release   # universal build zipped for a release (needs rustup with both macOS targets)
```

`cd app && swift test` runs the app's tests, and `SIDEPORT_SHOTS=<folder> swift test` also saves a picture of each screen with made-up apps. GitHub runs both on every pull request.

`engine/` is the part that talks to Apple and the phone (Rust). `app/` is the Mac app (SwiftUI). The app runs the engine in the background and talks to it over stdin and stdout.

Sideport keeps its data in `~/Library/Application Support/Sideport`: the library, the activity log, your Apple ID login token and its signing key.

## Credits

The Apple ID login, developer account, signing and device code is [Impactor](https://github.com/claration/Impactor) by claration (MIT; its `plume_core` crate is MPL-2.0), which uses [idevice](https://github.com/jkcoxson/idevice) and a modified [apple-codesign](https://github.com/indygreg/apple-platform-rs). See `NOTICE`.

## License

MIT. See `LICENSE`. The libraries it uses keep their own licenses, listed in `NOTICE`.
