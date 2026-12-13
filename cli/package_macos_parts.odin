// SPDX-License-Identifier: 0BSD
//
// The pieces of a Mac app that are only text and arithmetic: its `Info.plist`, the entitlements it is signed with, the names
// of its files, which libraries a program still asks the computer for, and which signing identity to use. They are kept apart
// from the commands that run tools so each can be tested alone.
package main

import "core:fmt"
import "core:strings"

import "../roci/codegen"

// What the `Info.plist` of an app says.
Plist_Info :: struct {
	name:       string, // what people call it
	executable: string, // the file in Contents/MacOS
	id:         string, // the bundle id
	version:    string, // CFBundleShortVersionString, up to three numbers
	build:      int,    // CFBundleVersion
	icon:       string, // the icon file in Resources, without its extension; empty for none
	category:   string, // LSApplicationCategoryType; empty for none
	minimum:    string, // the oldest macOS it runs on
	microphone: bool,   // the sketch uses `mic`: the plist says why it may listen
	camera:     bool,   // the sketch uses `webcam`: the plist says why it may look
	encryption: string, // `yes` or `no`, for ITSAppUsesNonExemptEncryption; empty writes nothing and Apple asks at each upload
}

// The oldest macOS an app asks for when the computer's own cannot be read: the libraries SDL needs are built for 12.
MACOS_FALLBACK :: "12.0"

// The oldest macOS an app made on this computer asks for: this computer's own, as `26.0` for `26.6.2`. The libraries
// sketches are linked with (curl, the interface, the sound decoders, shaderc) are built for the system of the computer that
// builds them, so an app made here is promised nothing older. Building them for an older system is still to do.
macos_minimum :: proc(product_version: string) -> string {
	major, _, _ := strings.partition(strings.trim_space(product_version), ".")
	if major == "" {
		return MACOS_FALLBACK
	}
	for r in major {
		if r < '0' || r > '9' {
			return MACOS_FALLBACK
		}
	}
	return strings.concatenate({major, ".0"}, context.temp_allocator)
}

// Text that is safe to put between XML tags.
xml_escape :: proc(text: string, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	for r in text {
		switch r {
		case '&':  strings.write_string(&b, "&amp;")
		case '<':  strings.write_string(&b, "&lt;")
		case '>':  strings.write_string(&b, "&gt;")
		case '"':  strings.write_string(&b, "&quot;")
		case '\'': strings.write_string(&b, "&apos;")
		case:      strings.write_rune(&b, r)
		}
	}
	return strings.to_string(b)
}

// The `Info.plist` of the app. When the sketch uses the microphone or the camera it says why, because macOS shows that text when
// the app asks and ends a program that asks without it; a sketch that uses neither gets no such text.
info_plist :: proc(info: Plist_Info, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	entry :: proc(b: ^strings.Builder, key, value: string) {
		fmt.sbprintf(b, "\t<key>%s</key>\n\t<string>%s</string>\n", key, xml_escape(value))
	}
	strings.write_string(&b, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n")
	strings.write_string(&b, "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n")
	strings.write_string(&b, "<plist version=\"1.0\">\n<dict>\n")
	entry(&b, "CFBundleDevelopmentRegion", "en")
	entry(&b, "CFBundleExecutable", info.executable)
	entry(&b, "CFBundleIdentifier", info.id)
	entry(&b, "CFBundleInfoDictionaryVersion", "6.0")
	entry(&b, "CFBundleName", info.name)
	entry(&b, "CFBundleDisplayName", info.name)
	entry(&b, "CFBundlePackageType", "APPL")
	entry(&b, "CFBundleShortVersionString", info.version)
	entry(&b, "CFBundleVersion", fmt.tprintf("%d", info.build))
	if info.icon != "" {
		entry(&b, "CFBundleIconFile", info.icon)
	}
	if info.category != "" {
		entry(&b, "LSApplicationCategoryType", info.category)
	}
	entry(&b, "LSMinimumSystemVersion", info.minimum if info.minimum != "" else MACOS_FALLBACK)
	entry(&b, "NSPrincipalClass", "NSApplication")
	// the reasons are written only for what the sketch uses: macOS shows the text when something asks to listen or look, and an app that
	// never uses the microphone must not be able to make it ask
	if info.microphone {
		entry(&b, "NSMicrophoneUsageDescription", "This sketch can listen to the microphone to draw with sound.")
	}
	if info.camera {
		entry(&b, "NSCameraUsageDescription", "This sketch can use the camera to draw with what it sees.")
	}
	// what Apple asks about encryption at every upload; the answer is the person's to give, so it is written only when sketch.toml says it
	switch info.encryption {
	case "yes": strings.write_string(&b, "\t<key>ITSAppUsesNonExemptEncryption</key>\n\t<true/>\n")
	case "no":  strings.write_string(&b, "\t<key>ITSAppUsesNonExemptEncryption</key>\n\t<false/>\n")
	}
	strings.write_string(&b, "\t<key>NSHighResolutionCapable</key>\n\t<true/>\n")
	strings.write_string(&b, "</dict>\n</plist>\n")
	return strings.to_string(b)
}

// What a signed app may do besides what every app may: listen to the microphone and use the camera, each only when the sketch uses
// it. A program with the hardened runtime that has no entitlement for one of them is refused it without being asked, and gets silence
// or black. `own_libraries` is for an app signed only so that it runs on this Mac: the hardened runtime then refuses the libraries
// it carries ("have different Team IDs": an ad hoc signature has no team for the program and the libraries to share), so library
// validation is switched off for it; a Developer ID signs the program and its libraries with one team, and needs no such thing.
entitlements_plist :: proc(microphone, camera, own_libraries: bool, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	strings.write_string(&b, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n")
	strings.write_string(&b, "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n")
	strings.write_string(&b, "<plist version=\"1.0\">\n<dict>\n")
	if own_libraries {
		strings.write_string(&b, "\t<key>com.apple.security.cs.disable-library-validation</key>\n\t<true/>\n")
	}
	if microphone {
		strings.write_string(&b, "\t<key>com.apple.security.device.audio-input</key>\n\t<true/>\n")
	}
	if camera {
		strings.write_string(&b, "\t<key>com.apple.security.device.camera</key>\n\t<true/>\n")
	}
	strings.write_string(&b, "</dict>\n</plist>\n")
	return strings.to_string(b)
}

// The libraries a program asks the computer for: every dependency `otool -L` lists that is not the system's (`/System`, `/usr/lib`)
// and is not found through the program's own folder (`@rpath`, `@executable_path`, `@loader_path`). The program itself is the first
// line and is left out.
foreign_dependencies :: proc(otool_output: string, allocator := context.temp_allocator) -> []string {
	found := make([dynamic]string, allocator)
	lines := strings.split_lines(otool_output, context.temp_allocator)
	for line, i in lines {
		if i == 0 || !strings.has_prefix(line, "\t") {
			continue
		}
		path, _, _ := strings.partition(strings.trim_space(line), " (")
		switch {
		case path == "",
		     strings.has_prefix(path, "/System/"),
		     strings.has_prefix(path, "/usr/lib/"),
		     strings.has_prefix(path, "@"):
			continue
		}
		append(&found, strings.clone(path, allocator))
	}
	return found[:]
}

// The file name of a path.
base_name :: proc(path: string) -> string {
	return path[strings.last_index_byte(path, '/') + 1:]
}

// The first signing identity of the kind a program may be shared with, from what `security find-identity -v -p codesigning` lists:
// `Developer ID Application: Name (TEAM)`. Gives its name and false when there is none.
find_developer_id :: proc(listing: string, allocator := context.temp_allocator) -> (identity: string, found: bool) {
	for line in strings.split_lines(listing, context.temp_allocator) {
		open := strings.index_byte(line, '"')
		close := strings.last_index_byte(line, '"')
		if open < 0 || close <= open {
			continue
		}
		name := line[open + 1:close]
		if strings.has_prefix(name, "Developer ID Application:") {
			return strings.clone(name, allocator), true
		}
	}
	return "", false
}

// The names of what packaging makes for a Mac.
Mac_Names :: struct {
	app:        string, // Wildvex.app
	executable: string, // wildvex
	zip:        string, // wildvex-1.0.1-macos-arm64.zip
	dmg:        string, // wildvex-1.0.1-macos-arm64.dmg
	volume:     string, // what the disk image is called when it is opened: Wildvex 1.0.1
}

mac_names :: proc(name, slug, version, arch: string, allocator := context.temp_allocator) -> Mac_Names {
	return {
		app        = strings.concatenate({name, ".app"}, allocator),
		executable = slug,
		zip        = strings.concatenate({slug, "-", version, "-macos-", arch, ".zip"}, allocator),
		dmg        = strings.concatenate({slug, "-", version, "-macos-", arch, ".dmg"}, allocator),
		volume     = strings.concatenate({name, " ", version}, allocator),
	}
}

// The sizes an `.iconset` holds, as the file name and the side in pixels.
Icon_Size :: struct {
	file:   string,
	pixels: int,
}

ICON_SIZES := []Icon_Size{
	{"icon_16x16.png", 16},
	{"icon_16x16@2x.png", 32},
	{"icon_32x32.png", 32},
	{"icon_32x32@2x.png", 64},
	{"icon_128x128.png", 128},
	{"icon_128x128@2x.png", 256},
	{"icon_256x256.png", 256},
	{"icon_256x256@2x.png", 512},
	{"icon_512x512.png", 512},
	{"icon_512x512@2x.png", 1024},
}

// What Gatekeeper will say about an app, so the person packaging can tell the people they share it with.
gatekeeper_note :: proc(signed_with_developer_id, notarised: bool) -> string {
	switch {
	case notarised:
		return "It is signed with your Developer ID and notarised, so macOS opens it without a warning."
	case signed_with_developer_id:
		return "It is signed with your Developer ID but not notarised, so macOS will ask a person to confirm the first time it opens. Add a notary profile to sketch.toml (`notary-profile`) to notarise it."
	}
	return "It is not signed with a Developer ID, so on another Mac macOS will say it cannot check the app. Whoever opens it should Control-click it, choose Open, and confirm once (or run `xattr -dr com.apple.quarantine` on it). A Developer ID and notarisation, which need an Apple developer account, remove that."
}

// What `roci package macos` can make besides the app.
Mac_Format :: enum {
	Dmg,
	Zip,
}

MAC_FORMATS :: [?]Mac_Format{.Dmg, .Zip}

// The formats a `--format` (or the `formats` of the `[macos]` part of `sketch.toml`) names: words separated by commas, `all` for
// both. `bad` is the first word that is no format. Each is once, in the order they are made. An empty text is the disk image alone.
parse_mac_formats :: proc(text: string, allocator := context.temp_allocator) -> (formats: []Mac_Format, bad: string) {
	wanted: [Mac_Format]bool
	given := false
	for piece in strings.split(text, ",", context.temp_allocator) {
		word := strings.to_lower(strings.trim_space(piece), context.temp_allocator)
		if word == "" {
			continue
		}
		given = true
		switch word {
		case "all":
			for f in MAC_FORMATS {
				wanted[f] = true
			}
		case "dmg": wanted[.Dmg] = true
		case "zip": wanted[.Zip] = true
		case:
			return nil, strings.trim_space(piece)
		}
	}
	if !given {
		wanted[.Dmg] = true
	}
	made := make([dynamic]Mac_Format, allocator)
	for f in MAC_FORMATS {
		if wanted[f] {
			append(&made, f)
		}
	}
	return made[:], ""
}

// ---- the build for the Mac App Store ----

// The identities of a store build, from what `security find-identity -v` lists (not `-p codesigning`: an installer's certificate is
// not one for code signing, and that policy leaves it out). The app is signed with `Apple Distribution:` (what Apple calls it now) or
// `3rd Party Mac Developer Application:` (its older name), the installer package with `3rd Party Mac Developer Installer:` or
// `Mac Installer Distribution:`; the first of each kind is taken, and either is empty when there is none.
find_store_identities :: proc(listing: string, allocator := context.temp_allocator) -> (app, installer: string) {
	for line in strings.split_lines(listing, context.temp_allocator) {
		open := strings.index_byte(line, '"')
		close := strings.last_index_byte(line, '"')
		if open < 0 || close <= open {
			continue
		}
		name := line[open + 1:close]
		if app == "" && (strings.has_prefix(name, "Apple Distribution:") || strings.has_prefix(name, "3rd Party Mac Developer Application:")) {
			app = strings.clone(name, allocator)
		}
		if installer == "" && (strings.has_prefix(name, "3rd Party Mac Developer Installer:") || strings.has_prefix(name, "Mac Installer Distribution:")) {
			installer = strings.clone(name, allocator)
		}
	}
	return
}

// The team of an identity: the text in the last brackets of its name, as `ABC123DEF4` in `Apple Distribution: Ada (ABC123DEF4)`.
// Empty when the name has none.
team_of_identity :: proc(identity: string) -> string {
	close := strings.last_index_byte(identity, ')')
	open := strings.last_index_byte(identity, '(')
	if open < 0 || close != len(identity) - 1 || close <= open + 1 {
		return ""
	}
	return identity[open + 1:close]
}

// What the Mac App Store requires of an app's signature and what the sketch itself asks of the computer. The App Sandbox is
// required; with it the app has no more rights than the keys below, one for each thing the sketch reaches outside itself (the
// codegen's `uses`). `com.apple.application-identifier` and `com.apple.developer.team-identifier` are the team and id the
// provisioning profile names, which the signature must repeat. Serial ports need `device.usb`, the one key for such devices that
// Apple lists, and whether it lets a port open is untried.
store_entitlements_plist :: proc(uses: codegen.Uses, team, id: string, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	key :: proc(b: ^strings.Builder, name: string) {
		fmt.sbprintf(b, "\t<key>%s</key>\n\t<true/>\n", name)
	}
	strings.write_string(&b, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n")
	strings.write_string(&b, "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n")
	strings.write_string(&b, "<plist version=\"1.0\">\n<dict>\n")
	key(&b, "com.apple.security.app-sandbox")
	fmt.sbprintf(&b, "\t<key>com.apple.application-identifier</key>\n\t<string>%s.%s</string>\n", xml_escape(team), xml_escape(id))
	fmt.sbprintf(&b, "\t<key>com.apple.developer.team-identifier</key>\n\t<string>%s</string>\n", xml_escape(team))
	if uses.microphone {
		key(&b, "com.apple.security.device.audio-input")
	}
	if uses.camera {
		key(&b, "com.apple.security.device.camera")
	}
	if uses.network_out {
		key(&b, "com.apple.security.network.client")
	}
	if uses.network_in {
		key(&b, "com.apple.security.network.server")
	}
	if uses.files {
		key(&b, "com.apple.security.files.user-selected.read-write")
	}
	if uses.serial {
		key(&b, "com.apple.security.device.usb")
	}
	strings.write_string(&b, "</dict>\n</plist>\n")
	return strings.to_string(b)
}

// The name of the installer package of a store build: `wildvex-1.0.1-macos-appstore.pkg`.
store_package_name :: proc(slug, version: string, allocator := context.temp_allocator) -> string {
	return strings.concatenate({slug, "-", version, "-macos-appstore.pkg"}, allocator)
}
