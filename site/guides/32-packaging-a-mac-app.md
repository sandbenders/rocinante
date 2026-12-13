---
title: "Making a Mac app"
summary: "Turn a sketch into a Mac app with roci package macos: name, id and version, what goes inside, what a Mac says when it opens, and the Mac App Store build."
weight: 32
---

When a sketch is ready to give to someone, `roci package` makes an app of it. On a Mac:

```
roci package macos
```

It works in the sketch's folder (or give it a folder: `roci package macos mysketch`). It refuses a sketch that has errors, as `roci check` would. The first time it asks three things the sketch does not say, and keeps the answers in a file called `sketch.toml` beside `sketch.roci`, so it never asks again:

```
What is the app called? [wildvex]
Its id (a domain you own, backwards, like org.example.wildvex)? [local.wildvex]
Its version (up to three numbers, or date)? [1.0.0]
```

The id is what the Mac knows the app by; use a domain you own, backwards. The version is what people see: up to three numbers, like `1.0.1` or `2026.11.20`, or `date`, which stamps the day you package. `roci` also keeps a build number in the file, one more each time you package, and you never have to look at it. The file is plain text and you may write it yourself:

```
name = "Wildvex"
id = "org.example.wildvex"
version = "1.0.1"
build = 7
```

The icon is made from a square SVG drawing or a PNG of 1024 by 1024 pixels or more in the sketch's `icons` folder (`icons/icon.svg` or `icons/icon.png`, or give it once with `--icon`): `roci package` makes the Mac's ten sizes in Apple's rounded square, and every other system's icons with them, as [App icons](../34-app-icons/) explains. Without one the app wears the rocinante logo.

## What you get

In the sketch's `output/package/macos` folder: the app (`Wildvex.app`) and a disk image of it (`wildvex-1.0.1-macos-arm64.dmg`), ready to send: whoever opens it sees the app and a shortcut to Applications to drag it onto. `--format zip` makes a zip instead and `--format all` both (kept in the `[macos]` part of `sketch.toml` as `formats`). With a Developer ID the disk image is signed too, and notarised and stapled when you have a notary profile. Inside the app are the compiled sketch, everything in `assets/` and `libs/`, and the two libraries it needs (SDL3 and SDL3_ttf), so it runs on a Mac that has nothing of rocinante installed. It is built for the processor of the Mac that made it, and runs on that Mac's macOS or newer.

The app finds its pictures, sounds and fonts inside itself. What it writes (`save` and `record` go to its `output` folder, and what it `remember`s, its vault and its widgets' values) goes in its own folder, `~/Library/Application Support/<its id>`, because an app is not allowed to change itself. A `memory.toml`, `ui.toml`, `vault.bin` or `vault.key` in your sketch folder is copied there the first time the app runs, as its starting point.

The first time it asks for the microphone or the camera, macOS shows a sentence saying the sketch may do so. Only a sketch that uses them asks: `roci package` gives the app the microphone only when the sketch reads `mic` (or records it) and the camera only when it uses `webcam`, and a sketch that uses neither gives macOS nothing to ask about.

## What a Mac says when someone opens it

An app that has no Developer ID cannot be checked by macOS, so on another Mac it says so the first time. The person opening it should Control-click the app, choose Open, and confirm once. To remove that, sign the app with a Developer ID (a certificate from an Apple developer account) and have Apple notarise it. `roci package` signs with a `Developer ID Application` identity it finds in your keychain, or the one you name:

```
roci package macos --sign "Developer ID Application: Your Name (TEAMID)"
roci package macos --sign "Developer ID Application: Your Name (TEAMID)" --notarize my-profile
```

`my-profile` is the name `xcrun notarytool store-credentials` gave your Apple credentials in the keychain. Both can also live in `sketch.toml`, in a `[macos]` part:

```
[macos]
identity = "Developer ID Application: Your Name (TEAMID)"
notary-profile = "my-profile"
```

`roci package` says at the end which of the three cases the app is in.

## For the Mac App Store

The Mac App Store takes another build than the one sold from a website, and `--app-store` makes it:

```
roci package macos --app-store
```

It needs, besides a paid Apple Developer Program membership and an app record in App Store Connect with the same bundle id (and the macOS platform):

- two certificates of your team in the keychain, an `Apple Distribution` one for the app and a `Mac Installer Distribution` one for the installer package (their older names, `3rd Party Mac Developer Application` and `Installer`, work too); `roci` takes the first of each, or the ones `sketch.toml` names;
- a Mac App Store provisioning profile for the app's id, downloaded from developer.apple.com (Certificates, Identifiers and Profiles, Profiles) and named in `sketch.toml`;
- a category, because the store files an app under one.

```
[macos]
category = "public.app-category.games"
provisioning-profile = "Wildvex_Mac_App_Store.provisionprofile"
app-identity = "Apple Distribution: Your Name (TEAMID)"
installer-identity = "Mac Installer Distribution: Your Name (TEAMID)"
```

The profile is read from the sketch's folder, and `app-identity` and `installer-identity` can be left out to take what the keychain has. What comes out is `<name>-<version>-macos-appstore.pkg` in `output/package/macos`, which you send to App Store Connect with Transporter, or with `--upload`. A store build is not notarised and has no disk image, and it is not run on the Mac that makes it: only the store runs it.

`--upload` sends it for you, with Apple's `altool`. It needs three more lines in `[macos]`: the app's Apple ID (the number App Store Connect shows for the app, written in quotes), the Apple ID of the account that uploads, and where that account's app-specific password is kept, which is never the password itself:

```
apple-id = "1234567890"
upload-user = "you@example.org"
upload-password = "@keychain:roci-upload"
```

Make the app-specific password at account.apple.com and keep it once with `xcrun altool --store-password-in-keychain-item roci-upload -u you@example.org -p <the password>`; `@env:NAME` reads an environment variable instead.

Apple asks at every upload whether the app uses encryption that is not exempt. That answer is yours, so `roci` writes it only when you say it: `non-exempt-encryption = "no"` or `"yes"` in `[macos]` becomes `ITSAppUsesNonExemptEncryption` in the app, and with neither Apple asks you in App Store Connect each time. `fetch` and the other network verbs use TLS, and `in vault` uses its own encryption, so read Apple's page on export compliance before you answer.

The store runs apps in the App Sandbox, so the app can do only what its keys allow. `roci` gives it a key for each thing the sketch uses: the microphone and the camera (`mic`, `webcam`), going out over the network (`fetch`, `tcp connect`, `websocket connect`, `udp send`, `osc send`), listening (`tcp listen`, `osc listen`, `on osc`, `on udp`), the file dialogs (`ask file`, `ask folder`, `ask save`) and serial ports. A sketch that uses none of them gets the sandbox and nothing more. What the app writes (`save`, `record`, `remember`, the vault) goes in its own container, not in the usual folders.

This is written from Apple's documentation and **has not yet been tried with a store certificate or an upload**: where a sandboxed sketch keeps its files, and whether a serial port opens inside the sandbox, are still to be seen.

## What it needs

`roci doctor` lists it. Besides what compiling a sketch needs (Odin, Xcode's command-line tools), the first package builds the libraries the app carries, which takes a minute and needs `cmake` and `ninja` (`brew install cmake ninja`). Homebrew's own SDL3_ttf is not used, because it brings in a library whose licence a shared app may not carry.
