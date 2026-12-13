// SPDX-License-Identifier: 0BSD
//
// `roci package macos`: a sketch as a Mac app. The sketch is turned into Odin and built with the pinned Odin like
// `roci run --compile`, but as a program that finds its assets in its bundle and keeps what it writes in the app's own folder;
// its two libraries, SDL3 and SDL3_ttf, are the copies `tools/package-libs.sh` builds (the ones on this computer may be
// Homebrew's, with parts that may not be shipped), and the program is pointed at them; the bundle is made, signed and checked,
// and zipped. Everything is in `output/package/macos` of the sketch's folder.
package main

import "../roci/codegen"
import "../roci/folder"
import "../tools/term"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"

// The progress of the app being made: begun with the line that names it, a step for each part, finished with what was made,
// and marked failed by `run_package` when the packaging returns with an error.
@(thread_local)
packaging: term.Progress
@(thread_local)
packaging_on: bool

begin_packaging :: proc(title: string) {
	term.progress_begin(&packaging, .Bundle, title)
	packaging_on = true
}

// Starts a step of the packaging, ending the one before as done.
say_step :: proc(kind: term.Step_Kind, text: string) {
	if packaging_on {
		term.progress_step(&packaging, kind, text)
	}
}

// Ends the packaging: as done, with what it made listed by the caller after, or as failed, for what went wrong to be said after.
end_packaging :: proc(ok: bool) {
	if !packaging_on {
		return
	}
	packaging_on = false
	if ok {
		term.progress_finish(&packaging)
	} else {
		term.progress_fail(&packaging)
	}
}

// Runs a tool, keeping what it says. When it fails, says so in `err` with the last of what it printed.
run_tool :: proc(err: ^strings.Builder, what: string, command: ..string) -> (output: string, ok: bool) {
	state, stdout, stderr, run_err := os.process_exec({command = command}, context.temp_allocator)
	text := strings.concatenate({string(stdout), string(stderr)}, context.temp_allocator)
	if run_err != nil || state.exit_code != 0 {
		fmt.sbprintf(err, "%s\n", term.err(fmt.tprintf("%s did not work.", what), .Bold_Red))
		lines := strings.split_lines(strings.trim_space(text), context.temp_allocator)
		from := max(len(lines) - 12, 0)
		for line in lines[from:] {
			fmt.sbprintf(err, "  %s\n", line)
		}
		return text, false
	}
	return text, true
}

package_macos :: proc(a: Package_Args, out, err: ^strings.Builder) -> int {
	file, found := sketch_file(a.folder, err)
	if !found {
		return 2
	}
	sketch_folder := folder.root_of(file)
	if !check_odin(err) {
		return 2
	}
	root, have_source := find_source()
	if !have_source {
		fmt.sbprintf(err, "I need the source of rocinante next to me to make an app (the folder with `roci` and `ODIN_VERSION` in it), and I cannot find it. Set ROCI_SOURCE to that folder.\n")
		return 2
	}
	if _, have_tools := probe("xcode-select", "-p"); !have_tools {
		fmt.sbprintf(err, "I need Xcode's command-line tools to make a Mac app. Run: xcode-select --install\n")
		return 2
	}
	files, read_ok := read_files(file, "roci package", err)
	if !read_ok {
		return 2
	}

	// ---- what the app is called ----
	settings, asked := ask_settings(a, sketch_folder, err)
	if !asked {
		return 2
	}
	formats, bad_format := parse_mac_formats(settings.mac_formats)
	if bad_format != "" {
		fmt.sbprintf(err, "I don't know the format `%s`. The formats are dmg and zip, written with a comma between them, or all.\n", bad_format)
		return 2
	}
	wants_dmg := slice.contains(formats, Mac_Format.Dmg)
	wants_zip := slice.contains(formats, Mac_Format.Zip)
	store := a.app_store
	if settings.encryption != "" && settings.encryption != "yes" && settings.encryption != "no" {
		fmt.sbprintf(err, "`non-exempt-encryption` in the [macos] part of sketch.toml is `%s`, and it should be \"yes\" or \"no\", your answer to Apple's question whether the app uses encryption that is not exempt.\n", settings.encryption)
		return 2
	}
	if a.upload {
		if problem := store_upload_problem(settings.store_apple_id, settings.store_user, settings.store_password); problem != "" {
			fmt.sbprintf(err, "%s\n", problem)
			return 2
		}
	}
	now := time.now()
	version := version_for_app(settings.version, now)
	build_number := settings.build + 1
	arch := "arm64" when ODIN_ARCH == .arm64 else "amd64"
	product, _ := probe("sw_vers", "-productVersion")
	minimum := macos_minimum(product)
	slug := folder.app_slug(settings.name, context.temp_allocator)
	names := mac_names(settings.name, slug, version, arch)

	work := strings.concatenate({sketch_folder, "/output/package/macos"}, context.temp_allocator)
	_ = os.remove_all(work)
	if !folder.ensure_directory(work) {
		fmt.sbprintf(err, "I cannot make the folder `%s`.\n", work)
		return 2
	}
	// a build for the Mac App Store needs its certificates, its profile and a category: asked for before anything is compiled
	store_inputs: Store_Inputs
	if store {
		listing, _ := probe_all("security", "find-identity", "-v")
		profile_file := settings.store_profile
		if profile_file != "" && !strings.has_prefix(profile_file, "/") {
			profile_file = strings.concatenate({sketch_folder, "/", profile_file}, context.temp_allocator)
		}
		problem: string
		store_inputs, problem = resolve_store_inputs(settings.store_app_identity, settings.store_installer_identity, profile_file, settings.category, listing, os.is_file(profile_file))
		if problem != "" {
			fmt.sbprintf(err, "%s\n", problem)
			return 2
		}
	}
	begin_packaging(fmt.tprintf("Packaging %s %s (build %d) for macOS %s", settings.name, version, build_number, arch))

	// ---- the icons, first, so a picture that cannot be used stops the packaging before anything is compiled ----
	say_step(.Bundle, "Making the icons")
	icons, icons_ok := prepare_icons(sketch_folder, root, slug, work, a.icon, err)
	if !icons_ok {
		return 2
	}

	// ---- the libraries the app carries ----
	libs := strings.concatenate({root, "/.cache/package/macos/lib"}, context.temp_allocator)
	if !os.exists(strings.concatenate({libs, "/libSDL3.0.dylib"}, context.temp_allocator)) || !os.exists(strings.concatenate({libs, "/libSDL3_ttf.0.dylib"}, context.temp_allocator)) {
		say_step(.Libraries, "Building the libraries the app carries (once)")
		if _, built := run_tool(err, "Building the libraries", "sh", strings.concatenate({root, "/tools/package-libs.sh"}, context.temp_allocator), "macos"); !built {
			fmt.sbprintf(err, "It needs cmake and ninja (brew install cmake ninja), git and curl. `roci doctor` checks the tools.\n")
			return 5
		}
	}

	// ---- the program ----
	say_step(.Compile, "Compiling the sketch")
	// what the sketch asks the computer's devices for: the app is given the permission for the microphone and the camera only then
	uses: codegen.Uses
	source_folder, code := make_source(file, files, "macos", settings.id, settings.name, work, err, &uses)
	if code != 0 {
		return code
	}
	binary := strings.concatenate({work, "/", names.executable}, context.temp_allocator)
	extra := []string{
		fmt.tprintf("-minimum-os-version:%s", minimum),
		"-extra-linker-flags:-Wl,-rpath,@executable_path/../Frameworks",
	}
	if !build(root, source_folder, binary, false, work, err, extra) {
		return 5
	}

	// ---- the bundle ----
	say_step(.Bundle, "Making the app")
	app := strings.concatenate({work, "/", names.app}, context.temp_allocator)
	contents := strings.concatenate({app, "/Contents"}, context.temp_allocator)
	resources := strings.concatenate({contents, "/Resources"}, context.temp_allocator)
	frameworks := strings.concatenate({contents, "/Frameworks"}, context.temp_allocator)
	macos_folder := strings.concatenate({contents, "/MacOS"}, context.temp_allocator)
	for dir in ([]string{macos_folder, resources, frameworks}) {
		if !folder.ensure_directory(dir) {
			fmt.sbprintf(err, "I cannot make the folder `%s`.\n", dir)
			return 2
		}
	}
	installed := strings.concatenate({macos_folder, "/", names.executable}, context.temp_allocator)
	if _, copied := run_tool(err, "Copying the program", "cp", binary, installed); !copied {
		return 5
	}
	// the program asks for SDL3 and SDL3_ttf where the computer keeps them: it is pointed at the copies it carries
	listing, listed := run_tool(err, "Reading the program's libraries", "otool", "-L", installed)
	if !listed {
		return 5
	}
	for dependency in foreign_dependencies(listing) {
		ours := strings.concatenate({libs, "/", base_name(dependency)}, context.temp_allocator)
		if !os.exists(ours) {
			fmt.sbprintf(err, "The program asks this computer for `%s`, which an app cannot count on, and I have no copy of it to carry.\n", dependency)
			return 5
		}
		if _, changed := run_tool(err, "Pointing the program at its own libraries", "install_name_tool", "-change", dependency, strings.concatenate({"@rpath/", base_name(dependency)}, context.temp_allocator), installed); !changed {
			return 5
		}
	}
	for name in ([]string{"libSDL3.0.dylib", "libSDL3_ttf.0.dylib"}) {
		carried := strings.concatenate({frameworks, "/", name}, context.temp_allocator)
		if _, copied := run_tool(err, "Copying a library", "cp", "-L", strings.concatenate({libs, "/", name}, context.temp_allocator), carried); !copied {
			return 5
		}
	}
	// a library asks to be found by its own name, and what it asks of the others: Homebrew rewrites both to paths inside its own folder
	// when it installs rocinante, so each carried library is given back the name that makes it found beside the program
	for name in ([]string{"libSDL3.0.dylib", "libSDL3_ttf.0.dylib"}) {
		carried := strings.concatenate({frameworks, "/", name}, context.temp_allocator)
		_, _ = run_tool(err, "Making a library writable", "chmod", "u+w", carried)
		if _, renamed := run_tool(err, "Naming a library", "install_name_tool", "-id", strings.concatenate({"@rpath/", name}, context.temp_allocator), carried); !renamed {
			return 5
		}
		listing_of_library, read := run_tool(err, "Reading a library", "otool", "-L", carried)
		if !read {
			return 5
		}
		for dependency in foreign_dependencies(listing_of_library) {
			if !os.exists(strings.concatenate({libs, "/", base_name(dependency)}, context.temp_allocator)) {
				continue
			}
			if _, changed := run_tool(err, "Pointing a library at its neighbour", "install_name_tool", "-change", dependency, strings.concatenate({"@rpath/", base_name(dependency)}, context.temp_allocator), carried); !changed {
				return 5
			}
		}
	}
	for check in ([]string{installed, strings.concatenate({frameworks, "/libSDL3.0.dylib"}, context.temp_allocator), strings.concatenate({frameworks, "/libSDL3_ttf.0.dylib"}, context.temp_allocator)}) {
		text, _ := run_tool(err, "Reading a library", "otool", "-L", check)
		if left := foreign_dependencies(text); len(left) > 0 {
			fmt.sbprintf(err, "`%s` still asks this computer for `%s`, which an app cannot count on.\n", base_name(check), left[0])
			return 5
		}
	}
	// the sketch's own files
	assets := strings.concatenate({sketch_folder, "/assets"}, context.temp_allocator)
	if os.is_directory(assets) {
		if _, copied := run_tool(err, "Copying the assets", "ditto", assets, strings.concatenate({resources, "/assets"}, context.temp_allocator)); !copied {
			return 5
		}
	}
	libraries := strings.concatenate({sketch_folder, "/libs"}, context.temp_allocator)
	if os.is_directory(libraries) {
		carried := strings.concatenate({resources, "/libs"}, context.temp_allocator)
		if _, copied := run_tool(err, "Copying the libraries of the sketch", "ditto", libraries, carried); !copied {
			return 5
		}
		_, _ = run_tool(err, "Leaving out git's folders", "find", carried, "-name", ".git", "-prune", "-exec", "rm", "-rf", "{}", "+")
	}
	// the files that only keep a folder in git or a Finder's note are not part of the app
	for junk in ([]string{".DS_Store", ".keep"}) {
		_, _ = run_tool(err, "Tidying the assets", "find", resources, "-name", junk, "-type", "f", "-delete")
	}
	for seed in ([]string{"ui.toml", "memory.toml", "vault.bin", "vault.key"}) {
		from := strings.concatenate({sketch_folder, "/", seed}, context.temp_allocator)
		if os.is_file(from) {
			_, _ = run_tool(err, "Copying a starting file", "cp", from, strings.concatenate({resources, "/", seed}, context.temp_allocator))
		}
	}
	notices := strings.concatenate({root, "/docs/packaged-notices.txt"}, context.temp_allocator)
	if os.is_file(notices) {
		_, _ = run_tool(err, "Copying the notices", "cp", notices, strings.concatenate({resources, "/Licences.txt"}, context.temp_allocator))
	}
	inter := strings.concatenate({root, "/roci/gfx/fonts/Inter-LICENSE.txt"}, context.temp_allocator)
	if os.is_file(inter) {
		_, _ = run_tool(err, "Copying the font's licence", "cp", inter, strings.concatenate({resources, "/Inter-LICENSE.txt"}, context.temp_allocator))
	}
	// the icon: the ten pictures of the Mac's icon set in icons/
	if !make_icns(fmt.tprintf("%s/macos/%s.iconset", icons.folder, slug), resources, err) {
		return 5
	}
	plist := info_plist(Plist_Info{name = settings.name, executable = names.executable, id = settings.id, version = version, build = build_number, icon = "AppIcon", category = settings.category, minimum = minimum, microphone = uses.microphone, camera = uses.camera, encryption = settings.encryption})
	if os.write_entire_file(strings.concatenate({contents, "/Info.plist"}, context.temp_allocator), transmute([]byte)plist) != nil {
		fmt.sbprintf(err, "I cannot write the Info.plist of the app.\n")
		return 5
	}

	if store {
		built := Store_Build{inputs = store_inputs, uses = uses, id = settings.id, app = app, installed = installed, frameworks = frameworks, work = work, package_ = strings.concatenate({work, "/", store_package_name(slug, version)}, context.temp_allocator)}
		if finished := finish_store_build(built, err); finished != 0 {
			return finished
		}
		// the build number is spent now that a package exists, sent or not: App Store Connect takes each build number once
		settings.build = build_number
		_ = folder.write_settings(sketch_folder, settings)
		if a.upload {
			say_step(.Check, "Sending the build to App Store Connect")
			command := store_upload_command(built.package_, settings.store_apple_id, settings.id, version, build_number, settings.store_user, settings.store_password)
			if _, sent := run_tool(err, "Sending the build to App Store Connect", ..command); !sent {
				fmt.sbprintf(err, "The installer package is made and is in %s; send it again with Transporter, or run this again to make the next build and send that.\n", built.package_)
				return 5
			}
		}
		end_packaging(true)
		term.progress_result(&packaging, "app", app)
		term.progress_result(&packaging, "pkg", built.package_)
		if a.upload {
			term.progress_result(&packaging, "uploaded", "App Store Connect has the build; it shows under TestFlight and in the app's Mac builds after Apple has processed it")
		}
		fmt.println()
		fmt.println(term.out(store_note(a.upload), .Dim))
		say_icons(icons)
		_ = out
		return 0
	}
	// ---- signing ----
	identity := settings.identity
	if identity == "" {
		if identities, ok := probe_all("security", "find-identity", "-v", "-p", "codesigning"); ok {
			if found_identity, has := find_developer_id(identities); has {
				identity = found_identity
			}
		}
	}
	real_identity := identity != ""
	if settings.notary != "" && !real_identity {
		fmt.sbprintf(err, "A notary profile is set (`%s`), and notarising needs the app signed with a Developer ID. Add `identity` to the [macos] part of sketch.toml, or pass --sign.\n", settings.notary)
		return 2
	}
	say_step(.Sign, "Signing the app" if real_identity else "Signing the app for this Mac")
	entitlements := strings.concatenate({work, "/entitlements.plist"}, context.temp_allocator)
	_ = os.write_entire_file(entitlements, transmute([]byte)entitlements_plist(uses.microphone, uses.camera, !real_identity))
	sign_with := identity if real_identity else "-"
	// the hardened runtime goes on every signature, the one that only lets the app run on this Mac included: without it the
	// entitlements decide nothing, and an app that touches the microphone with no entitlement is asked about it (or ended) by macOS
	// instead of being refused; only a Developer ID signature gets the secure timestamp
	for dylib in ([]string{"libSDL3.0.dylib", "libSDL3_ttf.0.dylib"}) {
		whole := make([dynamic]string, context.temp_allocator)
		append(&whole, "codesign", "--force", "--sign", sign_with, "--options", "runtime")
		if real_identity {
			append(&whole, "--timestamp")
		}
		append(&whole, strings.concatenate({frameworks, "/", dylib}, context.temp_allocator))
		if _, signed := run_tool(err, "Signing a library", ..whole[:]); !signed {
			return 5
		}
	}
	{
		whole := make([dynamic]string, context.temp_allocator)
		append(&whole, "codesign", "--force", "--sign", sign_with, "--entitlements", entitlements, "--options", "runtime")
		if real_identity {
			append(&whole, "--timestamp")
		}
		append(&whole, app)
		if _, signed := run_tool(err, "Signing the app", ..whole[:]); !signed {
			return 5
		}
	}
	if _, verified := run_tool(err, "Checking the signature", "codesign", "--verify", "--deep", "--strict", app); !verified {
		return 5
	}

	// ---- a first run ----
	say_step(.Try, "Trying the app")
	smoke, ran := run_tool(err, "Running the app", installed, "--frames", "2")
	_ = smoke
	if !ran {
		fmt.sbprintf(err, "The app was made but would not run. The program is %s; run it from a terminal to see what it says.\n", installed)
		return 5
	}

	// ---- the app is zipped to be notarised first when asked, then put in a disk image, signed and notarised too ----
	zip := strings.concatenate({work, "/", names.zip}, context.temp_allocator)
	if _, zipped := run_tool(err, "Zipping the app", "ditto", "-c", "-k", "--keepParent", "--sequesterRsrc", app, zip); !zipped {
		return 5
	}
	notarised := false
	if settings.notary != "" {
		say_step(.Check, "Asking Apple to check the app")
		if text, accepted := run_tool(err, "Notarising", "xcrun", "notarytool", "submit", zip, "--keychain-profile", settings.notary, "--wait"); !accepted || !strings.contains(text, "status: Accepted") {
			fmt.sbprintf(err, "Apple did not accept the app.\n%s\n", text)
			return 5
		}
		if _, stapled := run_tool(err, "Attaching the notarisation to the app", "xcrun", "stapler", "staple", app); !stapled {
			return 5
		}
		_ = os.remove(zip)
		if _, zipped := run_tool(err, "Zipping the app again", "ditto", "-c", "-k", "--keepParent", "--sequesterRsrc", app, zip); !zipped {
			return 5
		}
		notarised = true
	}
	if !wants_zip {
		_ = os.remove(zip)
	}
	dmg := strings.concatenate({work, "/", names.dmg}, context.temp_allocator)
	if wants_dmg {
		say_step(.Bundle, "Making the disk image")
		stage := strings.concatenate({work, "/dmg"}, context.temp_allocator)
		_ = os.remove_all(stage)
		if !folder.ensure_directory(stage) {
			fmt.sbprintf(err, "I cannot make the folder `%s`.\n", stage)
			return 5
		}
		// the app, and a shortcut to Applications to drag it onto
		if _, copied := run_tool(err, "Putting the app in the disk image", "ditto", app, strings.concatenate({stage, "/", names.app}, context.temp_allocator)); !copied {
			return 5
		}
		if _, linked := run_tool(err, "Adding the Applications shortcut", "ln", "-s", "/Applications", strings.concatenate({stage, "/Applications"}, context.temp_allocator)); !linked {
			return 5
		}
		if _, made := run_tool(err, "Making the disk image", "hdiutil", "create", "-quiet", "-volname", names.volume, "-srcfolder", stage, "-fs", "HFS+", "-format", "UDZO", "-ov", dmg); !made {
			return 5
		}
		_ = os.remove_all(stage)
		if real_identity {
			if _, signed := run_tool(err, "Signing the disk image", "codesign", "--force", "--sign", identity, "--timestamp", dmg); !signed {
				return 5
			}
		}
		if settings.notary != "" {
			say_step(.Check, "Asking Apple to check the disk image")
			if text, accepted := run_tool(err, "Notarising the disk image", "xcrun", "notarytool", "submit", dmg, "--keychain-profile", settings.notary, "--wait"); !accepted || !strings.contains(text, "status: Accepted") {
				fmt.sbprintf(err, "Apple did not accept the disk image.\n%s\n", text)
				return 5
			}
			if _, stapled := run_tool(err, "Attaching the notarisation to the disk image", "xcrun", "stapler", "staple", dmg); !stapled {
				return 5
			}
		}
	}

	// the build number is spent now that an app exists
	settings.build = build_number
	_ = folder.write_settings(sketch_folder, settings)
	file_size :: proc(path: string) -> f64 {
		if info, stat_err := os.stat(path, context.temp_allocator); stat_err == nil {
			return f64(info.size) / 1048576
		}
		return 0
	}
	end_packaging(true)
	term.progress_result(&packaging, "app", app)
	if wants_dmg {
		term.progress_result(&packaging, "dmg", fmt.tprintf("%s (%.1f MB)", dmg, file_size(dmg)))
	}
	if wants_zip {
		term.progress_result(&packaging, "zip", fmt.tprintf("%s (%.1f MB)", zip, file_size(zip)))
	}
	fmt.println()
	fmt.println(gatekeeper_note(real_identity, notarised))
	fmt.println(term.out(fmt.tprintf("It runs on macOS %s or newer: the libraries it is made with are built for this Mac's system.", minimum), .Dim))
	say_icons(icons)
	_ = out
	return 0
}

// The first line of what a tool says, all of it: for tools whose output is the answer.
probe_all :: proc(command: ..string) -> (text: string, ok: bool) {
	state, stdout, _, run_err := os.process_exec({command = command}, context.temp_allocator)
	if run_err != nil || state.exit_code != 0 {
		return "", false
	}
	return string(stdout), true
}

// Makes the app's `AppIcon.icns` with `iconutil` from an `.iconset` folder of the ten pictures a Mac icon holds.
make_icns :: proc(iconset, resources: string, err: ^strings.Builder) -> bool {
	for size in ICON_SIZES {
		if !os.is_file(strings.concatenate({iconset, "/", size.file}, context.temp_allocator)) {
			fmt.sbprintf(err, "The icon folder `%s` has no `%s`. An .iconset holds ten pictures, from icon_16x16.png to icon_512x512@2x.png.\n", iconset, size.file)
			return false
		}
	}
	_, made := run_tool(err, "Making the icon", "iconutil", "-c", "icns", iconset, "-o", strings.concatenate({resources, "/AppIcon.icns"}, context.temp_allocator))
	return made
}
