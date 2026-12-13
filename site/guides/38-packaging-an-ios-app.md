---
title: "Making an iPhone app"
summary: "Turn a sketch into a signed iPhone app and .ipa with roci package ios: name, id, icon, launch colour, orientation, and the App Store build (--app-store)."
weight: 38
---

Only a Mac can make an iPhone app, because Apple's tools run only there. You need Xcode, with your Apple ID added in Xcode's Settings, Accounts (a free account works), and the phone's libraries, which `roci` builds the first time (a couple of minutes). Then:

```
roci package ios
```

It asks the name, id and version once and keeps them in `sketch.toml`, then makes `output/package/ios/` with the app (`build/app/<name>.app`) and `<name>-<version>-ios.ipa`. The build number rises by one each time an app was made.

## What the sketch says

- **Name, id, version**: as for every system. An iPhone id holds letters, digits and hyphens with dots between the parts.
- **Icon**: `icons/icon.svg` or `icons/icon.png`, as in [app icons](../34-app-icons/). The iPhone's is the opaque square.
- **Orientation**: `orientation = "portrait"`, `"landscape"` or `"any"` in `sketch.toml`.
- **Launch colour**: `launch-colour = "#101820"` is the colour the phone shows while the app starts, so make it your `background`. It is light gray when you say nothing.
- **Microphone, camera and Bluetooth**: the app asks for the microphone only when the sketch uses `mic`. Its `Info.plist` always carries the reasons for the camera and for game controllers over Bluetooth, because the program holds the code behind `webcam` and the controllers whatever the sketch does, and Apple refuses an upload that has code for them and no reason. They are shown only when the app asks, which a sketch that never says `webcam` does not.

## Installing it

Plug the phone in, unlock it and trust the Mac, find its id with `xcrun devicectl list devices`, and run the `xcrun devicectl device install app` line that `roci package` prints. The first time, trust your Apple ID on the phone (Settings, General, VPN & Device Management). If Xcode knows more than one team, name it with `--team`.

## What the signature allows

The app and the `.ipa` that plain `roci package ios` makes are signed with your development team, so they run only on phones that signature knows, and a free account's signature lasts seven days. The App Store build below is another one, signed for distribution.

## For TestFlight and the App Store

That needs a paid Apple Developer Program membership, and an app record in App Store Connect with the same bundle id as the sketch's id. Then:

```
roci package ios --app-store
```

makes only the build for the store, `<name>-<version>-ios-appstore.ipa`, signed for distribution by Xcode with your team's account; no app for a plugged-in phone is made with it. `--upload` sends it to App Store Connect and keeps no copy (Xcode must be signed in to that account; otherwise leave `--upload` out and send the `.ipa` with Transporter). It shows under TestFlight once Apple has processed it. The build number is the one `roci` counts, so each upload is a new build. The first upload asks you about encryption in App Store Connect. With a free account `roci` stops at that step and says so. Apple makes the profile for the archive only for a team that has at least one phone registered; if Xcode says the team "has no devices", connect a phone to this Mac and open it in Xcode (Window, Devices and Simulators), or add its UDID under Devices in Certificates, Identifiers and Profiles on developer.apple.com, and run it again.
