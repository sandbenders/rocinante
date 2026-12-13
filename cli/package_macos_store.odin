// SPDX-License-Identifier: 0BSD
//
// What a build for the Mac App Store needs before anything is compiled: the two identities that sign it, the provisioning profile of
// the app's id and a category. Kept as text and decisions, so each message can be tested without a keychain.
package main

import "core:fmt"
import "core:os"
import "core:strings"

import "../roci/codegen"

// What a store build is signed with and carries.
Store_Inputs :: struct {
	app_identity:       string, // signs the app and its libraries
	installer_identity: string, // signs the installer package
	team:               string, // the team both identities belong to
	profile:            string, // the provisioning profile, a path from the sketch's folder, or whole
}

// Chooses what a store build uses: the identities `sketch.toml` names (or `--sign` for the app), else the first of each kind in the
// keychain's `listing`, then the profile and the category; `profile_found` says the file is there. `problem` is empty when all is
// there, or says in plain words what is missing and how to get it, the first thing that is.
resolve_store_inputs :: proc(named_app, named_installer, profile, category, listing: string, profile_found: bool, allocator := context.temp_allocator) -> (inputs: Store_Inputs, problem: string) {
	found_app, found_installer := find_store_identities(listing, allocator)
	inputs.app_identity = named_app if named_app != "" else found_app
	inputs.installer_identity = named_installer if named_installer != "" else found_installer
	inputs.profile = profile
	if inputs.app_identity == "" {
		return {}, "I need a certificate to sign the app for the Mac App Store, and the keychain has none: an `Apple Distribution` (or `3rd Party Mac Developer Application`) one. Make it at developer.apple.com, under Certificates, Identifiers and Profiles, and install it by opening the file. If you have several, name the one to use as `app-identity` in the [macos] part of sketch.toml."
	}
	if inputs.installer_identity == "" {
		return {}, "I need a second certificate to sign the installer package for the Mac App Store, and the keychain has none: a `Mac Installer Distribution` (or `3rd Party Mac Developer Installer`) one. Make it at developer.apple.com, under Certificates, Identifiers and Profiles, and install it by opening the file. If you have several, name the one to use as `installer-identity` in the [macos] part of sketch.toml."
	}
	inputs.team = team_of_identity(inputs.app_identity)
	if inputs.team == "" {
		return {}, fmt.aprintf("I cannot read the team in the name of `%s`: it should end with the team's id in brackets, as `Apple Distribution: Your Name (ABC123DEF4)`.", inputs.app_identity, allocator = allocator)
	}
	if installer_team := team_of_identity(inputs.installer_identity); installer_team != inputs.team {
		return {}, fmt.aprintf("The two certificates belong to different teams: `%s` and `%s`. A store build is signed with both of one team.", inputs.app_identity, inputs.installer_identity, allocator = allocator)
	}
	if profile == "" {
		return {}, "I need the provisioning profile of the app for the Mac App Store, a file that ends in `.provisionprofile`. Make it at developer.apple.com, under Certificates, Identifiers and Profiles, Profiles, as a Mac App Store profile for the app's id, download it, and give its path as `provisioning-profile` in the [macos] part of sketch.toml."
	}
	if !profile_found {
		return {}, fmt.aprintf("The provisioning profile `%s` is not there. Its path in the [macos] part of sketch.toml is read from the sketch's folder.", profile, allocator = allocator)
	}
	if strings.trim_space(category) == "" {
		return {}, "The Mac App Store files an app under a category, and the sketch has none. Add `category = \"public.app-category.graphics-design\"` (or another of Apple's) to the [macos] part of sketch.toml."
	}
	return inputs, ""
}

// What `finish_store_build` is given by the packaging of a Mac app when it makes the build for the store.
Store_Build :: struct {
	inputs:     Store_Inputs,
	uses:       codegen.Uses,
	id:         string, // the bundle id
	app:        string, // the app, whole with the program, its libraries and its files in it
	installed:  string, // the program inside it
	frameworks: string, // the folder of the libraries it carries
	work:       string, // where the package is made
	package_:   string, // the installer package to make
}

// The steps of a store build after the bundle: the program is tried first (its signature will say it belongs to the store, which only
// the store runs), then the libraries and the app are signed with the distribution identity and the sandbox, the signature is checked,
// and `productbuild` makes the installer package, signed with the installer's identity. Nothing is notarised (the store checks the
// build itself) and no disk image is made. Gives the exit code.
finish_store_build :: proc(b: Store_Build, err: ^strings.Builder) -> int {
	profile := strings.concatenate({b.app, "/Contents/embedded.provisionprofile"}, context.temp_allocator)
	if _, copied := run_tool(err, "Putting the provisioning profile in the app", "cp", b.inputs.profile, profile); !copied {
		return 5
	}
	say_step(.Try, "Trying the app")
	if _, ran := run_tool(err, "Running the app", b.installed, "--frames", "2"); !ran {
		fmt.sbprintf(err, "The app was made but would not run. The program is %s; run it from a terminal to see what it says.\n", b.installed)
		return 5
	}
	say_step(.Sign, "Signing the app for the Mac App Store")
	entitlements := strings.concatenate({b.work, "/entitlements-store.plist"}, context.temp_allocator)
	if os.write_entire_file(entitlements, transmute([]byte)store_entitlements_plist(b.uses, b.inputs.team, b.id)) != nil {
		fmt.sbprintf(err, "I cannot write the entitlements of the app.\n")
		return 5
	}
	for dylib in ([]string{"libSDL3.0.dylib", "libSDL3_ttf.0.dylib"}) {
		if _, signed := run_tool(err, "Signing a library", "codesign", "--force", "--sign", b.inputs.app_identity, "--timestamp", strings.concatenate({b.frameworks, "/", dylib}, context.temp_allocator)); !signed {
			return 5
		}
	}
	if _, signed := run_tool(err, "Signing the app", "codesign", "--force", "--sign", b.inputs.app_identity, "--entitlements", entitlements, "--timestamp", b.app); !signed {
		return 5
	}
	if _, verified := run_tool(err, "Checking the signature", "codesign", "--verify", "--deep", "--strict", b.app); !verified {
		return 5
	}
	say_step(.Bundle, "Making the installer package")
	_ = os.remove(b.package_)
	if _, made := run_tool(err, "Making the installer package", "productbuild", "--sign", b.inputs.installer_identity, "--component", b.app, "/Applications", b.package_); !made {
		return 5
	}
	return 0
}

// What to tell someone when a store build is made: what it is, and what is still theirs to do.
store_note :: proc() -> string {
	return "The installer package is for the Mac App Store alone: it is signed for it and the app is sandboxed, so it is not run or opened here. Send it to App Store Connect with Transporter (Apple's app); the app's record there needs the same bundle id and the macOS platform. A store build is not notarised: Apple checks it itself. The app is sandboxed, so what it writes goes in its own container, and an app that does something the sandbox does not allow stops there: this is not tried yet."
}
