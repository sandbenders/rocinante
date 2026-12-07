// SPDX-License-Identifier: 0BSD
//
// `dist [version]`: the download of this computer's system, a folder that runs wherever it is unpacked and a `.tar.gz` of it.
//
//     rocinante-<version>-<system>-<arch>/
//       bin/roci                 the program, pointed at ../lib for the libraries it needs
//       lib/                     SDL3 and SDL3_ttf, the copies built by tools/package-libs.sh (not the computer's own)
//       share/rocinante/         the source a compiled sketch is built with (ODIN_VERSION, roci, vendor, shaders, the notices
//                                and the libraries those link, at the same places under .cache) and the examples, which
//                                `roci examples` copies to the person's home folder
//
// `roci` looks for `share/rocinante` beside its own `bin` folder, so `roci run` needs nothing installed and packaging needs only
// Odin and the system's own tools. On Windows the program is `bin/roci.exe` with its two libraries beside it, there is no `lib`,
// and the folder is zipped and put in an installer (dist_windows_parts.odin).
package build

import "core:fmt"
import "core:os"
import "core:strings"

import "../tools/term"

DIST_OUT :: "output/dist"

// What `share/rocinante` holds besides the folders: single files, from the repository root.
DIST_FILES :: []string{
	"ODIN_VERSION", "LICENSE", "docs/packaged-notices.txt", "docs/logo/rocinante-logo.svg", "tools/package-libs.sh",
	// what `roci package ios|android` and `roci run --compile --target` run: the phones' scripts and the scripts they call to fetch and build
	// the libraries (SDL, Dear ImGui, libcurl, Box2D, the sound decoders, bundletool) for the phone
	"tools/mobile-ios.sh", "tools/mobile-android.sh", "tools/mobile-sdl.sh", "tools/stamps.sh",
	"tools/fetch-bundle-tools.sh", "tools/fetch-net.sh", "tools/fetch-opus.sh", "tools/fetch-video.sh", "tools/video-libs.sh", "tools/fetch-physics.sh",
	"tools/net-libs.sh", "tools/physics-libs.sh", "tools/sound-libs.sh",
}

// The folders copied whole (without tests and what a system leaves about). `site/reference` is the hand-written example of each word,
// which the program loads into itself when it is built.
DIST_FOLDERS :: []string{"roci", "vendor", "shaders", "site/reference", "tools/mobile", "spikes/mobile"}

// The libraries a compiled sketch links, by where the source looks for them under the repository root (the foreign imports of
// vendor/imgui, accesskit, sound, curl and box2d).
DIST_STATIC_LIBRARIES := [?]string{
	".cache/ui/libroci_ui.a",
	".cache/ui/accesskit/libaccesskit.a",
	".cache/sound/libroci_sound.a",
	".cache/net/lib/libcurl.a",
	".cache/net/lib/libmbedcrypto.a",
	".cache/net/lib/libmbedtls.a",
	".cache/net/lib/libmbedx509.a",
	".cache/net/lib/libtfpsacrypto.a",
	".cache/physics/lib/libbox2d.a",
} when ODIN_OS != .Windows else [?]string{
	".cache/ui/roci_ui.lib",
	".cache/ui/accesskit/accesskit.lib",
	".cache/sound/roci_sound.lib",
	".cache/net/lib/libcurl.lib",
	".cache/physics/lib/box2d.lib",
}

// Whether a file of the source goes into a download: tests and the leavings of a file manager stay behind.
dist_ships :: proc(name: string) -> bool {
	return !strings.has_suffix(name, "_test.odin") && name != ".DS_Store" && !strings.has_suffix(name, ".bin")
}

// The name of the download's folder: `rocinante-2026.1.0-alpha-macos-arm64`.
dist_name :: proc(version, system, arch: string, allocator := context.temp_allocator) -> string {
	return strings.concatenate({"rocinante-", version, "-", system, "-", arch}, allocator)
}

dist_system :: proc() -> string {
	when ODIN_OS == .Darwin {
		return "macos"
	} else when ODIN_OS == .Windows {
		return "windows"
	} else when ODIN_OS == .Linux {
		return "linux"
	} else when ODIN_OS == .FreeBSD {
		return "freebsd"
	} else when ODIN_OS == .OpenBSD {
		return "openbsd"
	} else {
		return "unknown"
	}
}

dist_arch :: proc() -> string {
	when ODIN_ARCH == .arm64 {
		return "arm64"
	} else {
		return "amd64"
	}
}

// The libraries a Mac's `roci` asks the computer for: every dependency that `otool -L` lists which is not the system's and is not
// found through the program's own folder. The program itself is the first line and is left out.
dist_foreign_dependencies :: proc(otool_output: string, allocator := context.temp_allocator) -> []string {
	found := make([dynamic]string, allocator)
	for line, i in strings.split_lines(otool_output, context.temp_allocator) {
		if i == 0 || !strings.has_prefix(line, "\t") {
			continue
		}
		path, _, _ := strings.partition(strings.trim_space(line), " (")
		if path == "" || strings.has_prefix(path, "/System/") || strings.has_prefix(path, "/usr/lib/") || strings.has_prefix(path, "@") {
			continue
		}
		append(&found, strings.clone(path, allocator))
	}
	return found[:]
}

// The release being made, which the program is built to report (`dist` sets it once, before anything is built).
dist_version := "dev"

// The flag that makes `roci` say which release it is.
version_define :: proc() -> string {
	return fmt.tprintf("-define:ROCI_VERSION=%s", dist_version)
}

dist :: proc(version: string) -> bool {
	dist_version = version
	when ODIN_OS != .Darwin && ODIN_OS != .Linux && ODIN_OS != .FreeBSD && ODIN_OS != .OpenBSD && ODIN_OS != .Windows {
		fmt.eprintfln("%s", term.err("dist: downloads are made on macOS, Linux, FreeBSD, OpenBSD and Windows; this system has none", .Bold_Red))
		return false
	}
	if !check_odin() || !check_ui() || !check_accesskit() || !check_sound() || !check_net() || !check_physics() {
		return false
	}
	name := dist_name(version, dist_system(), dist_arch())
	root := fmt.tprintf("%s/%s", DIST_OUT, name)
	os.remove_all(root)
	// a FreeBSD download carries no libraries (the computer's packages hold them), and a Windows one keeps them beside roci.exe
	folders := []string{"bin", "share/rocinante"} when ODIN_OS == .FreeBSD || ODIN_OS == .Windows else []string{"bin", "lib", "share/rocinante"}
	for sub in folders {
		if err := os.make_directory_all(fmt.tprintf("%s/%s", root, sub)); err != nil {
			fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot make %s/%s: %v", root, sub, err), .Bold_Red))
			return false
		}
	}
	when ODIN_OS == .Windows {
		return dist_program(root) && dist_source(root) && dist_archive_windows(name, version)
	}
	return dist_libraries(root) && dist_program(root) && dist_source(root) && dist_archive(name)
}

// The libraries `roci` is linked with, from tools/package-libs.sh: SDL3_ttf with its own FreeType and HarfBuzz (and, on a Mac, SDL3
// too), not the computer's own, whose SDL3_ttf pulls in HarfBuzz's glib, which is LGPL.
dist_libraries :: proc(root: string) -> bool {
	when ODIN_OS == .FreeBSD {
		return true
	}
	if !step("build the libraries the download carries", {"sh", "tools/package-libs.sh", dist_system()}) {
		return false
	}
	when ODIN_OS == .Darwin {
		source := fmt.tprintf(".cache/package/%s/lib", dist_system())
		for library in ([]string{"libSDL3.0.dylib", "libSDL3_ttf.0.dylib"}) {
			if err := os.copy_file(fmt.tprintf("%s/lib/%s", root, library), fmt.tprintf("%s/%s", source, library)); err != nil {
				fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot copy %s/%s: %v", source, library, err), .Bold_Red))
				return false
			}
		}
	}
	return true
}

// `roci`, built optimised, then pointed at the libraries beside it instead of the computer's.
dist_program :: proc(root: string) -> bool {
	when ODIN_OS == .Darwin {
		return dist_program_mac(root)
	} else when ODIN_OS == .FreeBSD {
		return dist_program_freebsd(root)
	} else when ODIN_OS == .OpenBSD {
		return dist_program_openbsd(root)
	} else when ODIN_OS == .Windows {
		return dist_program_windows(root)
	} else {
		return dist_program_linux(root)
	}
}

// The system's own libraries on Linux, which a download does not carry: the C library and the compiler's runtime, which every
// system has. Everything else `roci` asks for (SDL3, SDL3_ttf, shaderc, SPIRV-Cross) is carried.
DIST_LINUX_SYSTEM_LIBRARIES := [?]string{"libc.so", "libm.so", "libdl.so", "libpthread.so", "librt.so", "libutil.so", "ld-linux", "libgcc_s.so", "libstdc++.so", "linux-vdso"}

dist_is_system_library :: proc(name: string) -> bool {
	for prefix in DIST_LINUX_SYSTEM_LIBRARIES {
		if strings.has_prefix(name, prefix) {
			return true
		}
	}
	return false
}

Dist_Dependency :: struct {
	name: string, // libSDL3.so.0
	path: string, // where the loader found it ("" when it did not)
}

// The libraries a program asks for, from what `ldd` says: lines of `\tlibSDL3.so.0 => /opt/sdl3/lib/libSDL3.so.0 (0x...)`, or `=> not found`.
// The loader itself and the kernel's pseudo library have no `=>` and are left out.
dist_ldd_dependencies :: proc(ldd_output: string, allocator := context.temp_allocator) -> []Dist_Dependency {
	found := make([dynamic]Dist_Dependency, allocator)
	for line in strings.split_lines(ldd_output, context.temp_allocator) {
		name, arrow, rest := strings.partition(strings.trim_space(line), " => ")
		if arrow == "" || name == "" {
			continue
		}
		path, _, _ := strings.partition(rest, " (")
		path = strings.trim_space(path)
		if path == "not found" {
			path = ""
		}
		append(&found, Dist_Dependency{name = strings.clone(name, allocator), path = strings.clone(path, allocator)})
	}
	return found[:]
}

// The name a linker looks for a library by, from the one a program loads: `libSDL3.so.0` is found as `libSDL3.so`.
dist_dev_name :: proc(name: string, allocator := context.temp_allocator) -> string {
	if at := strings.index(name, ".so."); at >= 0 {
		return strings.concatenate({name[:at], ".so"}, allocator)
	}
	return strings.clone(name, allocator)
}

// Linux: `roci` is linked with the libraries of `.cache/package/linux/lib` first and told to look for them in `../lib`; what it then
// asks for that is not the system's is copied into `lib`.
dist_program_linux :: proc(root: string) -> bool {
	program := fmt.tprintf("%s/bin/roci", root)
	cwd, _ := os.get_working_directory(context.temp_allocator)
	libs := fmt.tprintf("%s/.cache/package/linux/lib", cwd)
	flags := fmt.tprintf("-extra-linker-flags:-Wl,-rpath,$ORIGIN/../lib -L%s", libs)
	if !step("build roci", {"odin", "build", "cli", "-o:speed", fmt.tprintf("-out:%s", program), flags, version_define()}) {
		return false
	}
	// ldd finds a library the way the program would, and the program is not yet beside its `lib`, so the folder with our own SDL3_ttf
	// is put first: the one the computer keeps (with its own HarfBuzz, and glib behind that) must not be the one that is copied
	state, stdout, _, err := os.process_exec({command = {"env", fmt.tprintf("LD_LIBRARY_PATH=%s", libs), "ldd", program}}, context.temp_allocator)
	if err != nil || state.exit_code != 0 {
		fmt.eprintfln("%s", term.err("dist: cannot read what roci links with (ldd)", .Bold_Red))
		return false
	}
	fmt.printfln("%s", term.out("== copy the libraries roci asks for", .Bold_Cyan))
	for dependency in dist_ldd_dependencies(string(stdout)) {
		if dist_is_system_library(dependency.name) {
			continue
		}
		if dependency.path == "" {
			fmt.eprintfln("%s", term.err(fmt.tprintf("dist: roci asks for %s and the loader cannot find it", dependency.name), .Bold_Red))
			return false
		}
		if !dist_copy_file(dependency.path, fmt.tprintf("%s/lib/%s", root, dependency.name)) {
			return false
		}
	}
	return dist_check_linux_libraries(root)
}

// Every library the download carries must find what it needs in the download or the system: SDL3_ttf asks for SDL3, and a library
// that asks for anything else (HarfBuzz, FreeType, glib) would send a computer that lacks it to look for it.
dist_check_linux_libraries :: proc(root: string) -> bool {
	entries, err := os.read_all_directory_by_path(fmt.tprintf("%s/lib", root), context.temp_allocator)
	if err != nil {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot read %s/lib", root), .Bold_Red))
		return false
	}
	cwd, _ := os.get_working_directory(context.temp_allocator)
	for entry in entries {
		state, stdout, _, run_err := os.process_exec({command = {"env", fmt.tprintf("LD_LIBRARY_PATH=%s/%s/lib", cwd, root), "ldd", fmt.tprintf("%s/lib/%s", root, entry.name)}}, context.temp_allocator)
		if run_err != nil || state.exit_code != 0 {
			fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot read what %s links with (ldd)", entry.name), .Bold_Red))
			return false
		}
		for dependency in dist_ldd_dependencies(string(stdout)) {
			carried := os.exists(fmt.tprintf("%s/lib/%s", root, dependency.name))
			if !carried && !dist_is_system_library(dependency.name) {
				fmt.eprintfln("%s", term.err(fmt.tprintf("dist: %s asks for %s, which the download neither carries nor can count on the system for", entry.name, dependency.name), .Bold_Red))
				return false
			}
		}
	}
	return true
}

dist_program_mac :: proc(root: string) -> bool {
	program := fmt.tprintf("%s/bin/roci", root)
	if !step("build roci", {"odin", "build", "cli", "-o:speed", fmt.tprintf("-out:%s", program), version_define()}) {
		return false
	}
	state, stdout, _, err := os.process_exec({command = {"otool", "-L", program}}, context.temp_allocator)
	if err != nil || state.exit_code != 0 {
		fmt.eprintfln("%s", term.err("dist: cannot read what roci links with (otool -L)", .Bold_Red))
		return false
	}
	for dependency in dist_foreign_dependencies(string(stdout)) {
		file := dependency[strings.last_index_byte(dependency, '/') + 1:]
		if !step(fmt.tprintf("point roci at its own %s", file), {"install_name_tool", "-change", dependency, fmt.tprintf("@rpath/%s", file), program}) {
			return false
		}
	}
	if !step("let roci find lib beside bin", {"install_name_tool", "-add_rpath", "@executable_path/../lib", program}) {
		return false
	}
	// changing a program or a library takes its signature away, and a program of an Apple silicon Mac does not start unsigned
	return step("sign what it carries so it starts", {"codesign", "--force", "--sign", "-", fmt.tprintf("%s/lib/libSDL3.0.dylib", root), fmt.tprintf("%s/lib/libSDL3_ttf.0.dylib", root), program})
}

// `share/rocinante`: the source and the libraries a compiled sketch is built with.
dist_source :: proc(root: string) -> bool {
	share := fmt.tprintf("%s/share/rocinante", root)
	fmt.printfln("%s", term.out("== copy the source a compiled sketch needs", .Bold_Cyan))
	for file in DIST_FILES {
		if !dist_copy_file(file, fmt.tprintf("%s/%s", share, file)) {
			return false
		}
	}
	for folder in DIST_FOLDERS {
		if !dist_copy_folder(folder, fmt.tprintf("%s/%s", share, folder)) {
			return false
		}
	}
	// the examples: the files git tracks, so nothing a run left in a folder (a vault, a memory, artifacts) goes out
	listed, listed_ok := dist_tracked_files("examples")
	if !listed_ok {
		return false
	}
	for file in listed {
		if !dist_copy_file(file, fmt.tprintf("%s/%s", share, file)) {
			return false
		}
	}
	for library in DIST_STATIC_LIBRARIES {
		if !dist_copy_file(library, fmt.tprintf("%s/%s", share, library)) {
			return false
		}
	}
	return dist_platform_libraries(root, share)
}

// What a sketch is linked with that the computer may not have, put in `share/rocinante` at the places the compiler is told to look.
dist_platform_libraries :: proc(root, share: string) -> bool {
	when ODIN_OS == .Darwin {
		return dist_mac_libraries(share)
	} else when ODIN_OS == .FreeBSD {
		return true // the computer's packages hold them
	} else when ODIN_OS == .Windows {
		return true // the fetched Odin has SDL3's import libraries, and Windows compiles shaders itself
	} else {
		return dist_linux_libraries(root, share)
	}
}

// Linux: the libraries copied into `lib` (the same ones `roci` asks for, which a sketch is linked with too), with the names the linker
// looks for them by.
dist_linux_libraries :: proc(root, share: string) -> bool {
	entries, err := os.read_all_directory_by_path(fmt.tprintf("%s/lib", root), context.temp_allocator)
	if err != nil {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot read %s/lib", root), .Bold_Red))
		return false
	}
	target := fmt.tprintf("%s/.cache/package/%s/lib", share, dist_system())
	for entry in entries {
		if !dist_copy_file(fmt.tprintf("%s/lib/%s", root, entry.name), fmt.tprintf("%s/%s", target, entry.name)) {
			return false
		}
		link := fmt.tprintf("%s/%s", target, dist_dev_name(entry.name))
		if link != fmt.tprintf("%s/%s", target, entry.name) {
			if symlink_err := os.symlink(entry.name, link); symlink_err != nil {
				fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot link %s: %v", link, symlink_err), .Bold_Red))
				return false
			}
		}
	}
	return true
}

dist_mac_libraries :: proc(share: string) -> bool {
	// what `roci package macos` carries in an app, so packaging needs no CMake
	source := fmt.tprintf(".cache/package/%s/lib", dist_system())
	for library in ([]string{"libSDL3.0.dylib", "libSDL3_ttf.0.dylib"}) {
		if !dist_copy_file(fmt.tprintf("%s/%s", source, library), fmt.tprintf("%s/%s/%s", share, source, library)) {
			return false
		}
	}
	// the linker asks for `libSDL3.dylib` and `libSDL3_ttf.dylib`, which are links to those
	for link in ([][2]string{{"libSDL3.dylib", "libSDL3.0.dylib"}, {"libSDL3_ttf.dylib", "libSDL3_ttf.0.dylib"}}) {
		path := fmt.tprintf("%s/%s/%s", share, source, link[0])
		if err := os.symlink(link[1], path); err != nil {
			fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot link %s: %v", path, err), .Bold_Red))
			return false
		}
	}
	// shaderc and SPIRV-Cross are linked into a sketch as static libraries, found where Homebrew keeps them
	prefix := dist_homebrew_lib()
	if prefix == "" {
		fmt.eprintfln("%s", term.err("dist: I cannot find Homebrew's lib folder with shaderc and SPIRV-Cross in it (brew install shaderc spirv-cross)", .Bold_Red))
		return false
	}
	for library in DIST_MAC_STATIC_LIBRARIES {
		if !dist_copy_file(fmt.tprintf("%s/%s", prefix, library), fmt.tprintf("%s/%s/%s", share, source, library)) {
			return false
		}
	}
	return true
}

// The static libraries of shaderc and SPIRV-Cross that vendor/shaderc and vendor/spirvcross link on a Mac.
DIST_MAC_STATIC_LIBRARIES := [?]string{
	"libshaderc_combined.a",
	"libspirv-cross-c.a",
	"libspirv-cross-glsl.a",
	"libspirv-cross-msl.a",
	"libspirv-cross-hlsl.a",
	"libspirv-cross-cpp.a",
	"libspirv-cross-reflect.a",
	"libspirv-cross-util.a",
	"libspirv-cross-core.a",
}

// Homebrew's lib folder that has them: the one on an Apple silicon Mac, else the Intel one.
dist_homebrew_lib :: proc() -> string {
	for folder in ([]string{"/opt/homebrew/lib", "/usr/local/lib"}) {
		if os.exists(fmt.tprintf("%s/%s", folder, DIST_MAC_STATIC_LIBRARIES[0])) {
			return folder
		}
	}
	return ""
}

// The files git tracks under a folder of the repository, by their paths from its root.
dist_tracked_files :: proc(folder: string) -> (files: []string, ok: bool) {
	state, stdout, _, err := os.process_exec({command = {"git", "ls-files", folder}}, context.temp_allocator)
	if err != nil || state.exit_code != 0 {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot list the files of %s (git ls-files)", folder), .Bold_Red))
		return nil, false
	}
	return strings.split_lines(strings.trim_space(string(stdout)), context.temp_allocator), true
}

dist_copy_file :: proc(from, to: string) -> bool {
	slash := strings.last_index_byte(to, '/')
	if err := os.make_directory_all(to[:slash]); err != nil && err != .Exist {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot make %s: %v", to[:slash], err), .Bold_Red))
		return false
	}
	if err := os.copy_file(to, from); err != nil {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot copy %s: %v", from, err), .Bold_Red))
		return false
	}
	return true
}

dist_copy_folder :: proc(from, to: string) -> bool {
	entries, err := os.read_all_directory_by_path(from, context.temp_allocator)
	if err != nil {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot read %s: %v", from, err), .Bold_Red))
		return false
	}
	for entry in entries {
		if !dist_ships(entry.name) {
			continue
		}
		source := fmt.tprintf("%s/%s", from, entry.name)
		target := fmt.tprintf("%s/%s", to, entry.name)
		if entry.type == .Directory {
			if !dist_copy_folder(source, target) {
				return false
			}
		} else if entry.type == .Regular {
			if !dist_copy_file(source, target) {
				return false
			}
		}
	}
	return true
}

// The folder as a `.tar.gz` beside it, and a line for it in `SHA256SUMS`.
dist_archive :: proc(name: string) -> bool {
	archive := fmt.tprintf("%s.tar.gz", name)
	if !step("pack it", {"tar", "-czf", fmt.tprintf("%s/%s", DIST_OUT, archive), "-C", DIST_OUT, name}) {
		return false
	}
	// the BSDs have no `shasum` in their base systems, but `sha256 -q` writes the sum alone
	command := []string{"sha256", "-q", archive} when ODIN_OS == .FreeBSD || ODIN_OS == .OpenBSD else []string{"shasum", "-a", "256", archive}
	state, stdout, _, run_err := os.process_exec({command = command, working_dir = DIST_OUT}, context.temp_allocator)
	if run_err != nil || state.exit_code != 0 {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot work out the checksum (%s)", command[0]), .Bold_Red))
		return false
	}
	when ODIN_OS == .FreeBSD || ODIN_OS == .OpenBSD {
		stdout = transmute([]byte)dist_checksum_line(string(stdout), archive)
	}
	if err := os.write_entire_file(fmt.tprintf("%s/%s.sha256", DIST_OUT, archive), stdout); err != nil {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot write the checksum: %v", err), .Bold_Red))
		return false
	}
	fmt.printfln("%s%s", term.out_icon(.Ok), term.out(fmt.tprintf("dist: %s/%s", DIST_OUT, archive), .Bold))
	return true
}
