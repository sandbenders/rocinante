// SPDX-License-Identifier: 0BSD
//
// The FreeBSD download: `roci` built here and linked with the libraries the computer's own packages hold, so nothing is carried (a
// FreeBSD computer installs SDL3, SDL3_ttf, shaderc and SPIRV-Cross with `pkg`, and an app made by `roci package freebsd` asks for
// the same packages). The download says which packages the program needs, found by asking `pkg` who owns each library it asks for.
package build

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

import "../tools/term"

// The file of `share/rocinante` that names the packages the download needs, one a line: `freebsd-packages.txt`, `openbsd-packages.txt`.
dist_bsd_packages_file :: proc(system: string) -> string {
	return strings.concatenate({system, "-packages.txt"}, context.temp_allocator)
}

// The libraries a program asks for by name, from `readelf -d`: each `Shared library: [libSDL3.so.0]`. Only those it asks for
// itself, not what they ask for in turn, which `ldd` lists as well.
dist_needed_libraries :: proc(readelf_output: string, allocator := context.temp_allocator) -> []string {
	found := make([dynamic]string, allocator)
	for line in strings.split_lines(readelf_output, context.temp_allocator) {
		open := strings.index(line, "Shared library: [")
		if open < 0 {
			continue
		}
		name := line[open + len("Shared library: ["):]
		if close := strings.index_byte(name, ']'); close >= 0 {
			append(&found, strings.clone(name[:close], allocator))
		}
	}
	return found[:]
}

// Whether a library is in a folder of the base system, which every computer of the system has.
dist_is_base_path :: proc(path: string) -> bool {
	return strings.has_prefix(path, "/lib/") || strings.has_prefix(path, "/usr/lib/")
}

// Whether a library is in the folder the system's packages install into, so a package owns it.
dist_is_packaged_path :: proc(path: string) -> bool {
	return strings.has_prefix(path, "/usr/local/")
}

// The name of the package in what `pkg which -q` says (`sdl3-3.4.16`, alone on a line) without the version, which `pkg query '%n'`
// gives for it.
dist_package_name :: proc(query_output: string) -> string {
	line, _, _ := strings.partition(strings.trim_space(query_output), "\n")
	return strings.trim_space(line)
}

// `README.txt` of a BSD download: what to install first, since the download carries no libraries of the packages. `packages` are the
// names, sorted; `install` is how that system installs them (`pkg install`, `pkg_add`) and `build_line` what building Odin needs.
dist_bsd_readme :: proc(name: string, packages: []string, odin_release, install, build_line: string, carried := "", allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	fmt.sbprintf(&b, "%s\n\nThis folder holds roci, the source a compiled sketch is built with and the examples. ", name)
	if carried != "" {
		fmt.sbprintf(&b, "It carries %s, and uses the libraries of the computer's own packages for the rest. ", carried)
	} else {
		fmt.sbprintf(&b, "It carries no libraries: it uses the ones the computer's own packages hold. ")
	}
	fmt.sbprintf(&b, "Install them first (as root):\n\n  %s", install)
	for p in packages {
		fmt.sbprintf(&b, " %s", p)
	}
	fmt.sbprintf(&b, "\n\nThe first time a sketch is compiled, roci builds Odin %s from its source, once, into its own folder (a few minutes, with the network; it asks first), and never touches an Odin you may have. That needs git, gmake and LLVM:\n\n  %s\n\n`roci doctor` says what is missing.\n", odin_release, build_line)
	return strings.to_string(b)
}

// FreeBSD (and OpenBSD): `roci` is built as it is and linked with what the computer has. The libraries it asks for itself must each be
// the base system's or owned by a package, which is looked up with `pkg which`; any other would send a computer without it
// looking for it, so it stops the download.
dist_program_freebsd :: proc(root: string) -> bool {
	program := fmt.tprintf("%s/bin/roci", root)
	if !step("build roci", {"odin", "build", "cli", "-o:speed", fmt.tprintf("-out:%s", program), version_define()}) {
		return false
	}
	state, dynamic_section, _, err := os.process_exec({command = {"readelf", "-d", program}}, context.temp_allocator)
	if err != nil || state.exit_code != 0 {
		fmt.eprintfln("%s", term.err("dist: cannot read what roci asks for (readelf -d)", .Bold_Red))
		return false
	}
	listing: []byte
	state, listing, _, err = os.process_exec({command = {"ldd", program}}, context.temp_allocator)
	if err != nil || state.exit_code != 0 {
		fmt.eprintfln("%s", term.err("dist: cannot read what roci links with (ldd)", .Bold_Red))
		return false
	}
	resolved := make(map[string]string, 16, context.temp_allocator)
	for dependency in dist_ldd_dependencies(string(listing)) {
		resolved[dependency.name] = dependency.path
	}
	fmt.printfln("%s", term.out("== find the packages roci needs", .Bold_Cyan))
	packages := make([dynamic]string, context.temp_allocator)
	for name in dist_needed_libraries(string(dynamic_section)) {
		path, found := resolved[name]
		switch {
		case !found || path == "":
			fmt.eprintfln("%s", term.err(fmt.tprintf("dist: roci asks for %s and the loader cannot find it", name), .Bold_Red))
			return false
		case dist_is_base_path(path):
			continue
		case !dist_is_packaged_path(path):
			fmt.eprintfln("%s", term.err(fmt.tprintf("dist: roci asks for %s, found at %s, which neither the base system nor a package holds", name, path), .Bold_Red))
			return false
		}
		which_state, owner, _, which_err := os.process_exec({command = {"pkg", "which", "-q", path}}, context.temp_allocator)
		if which_err != nil || which_state.exit_code != 0 {
			fmt.eprintfln("%s", term.err(fmt.tprintf("dist: no package owns %s (pkg which)", path), .Bold_Red))
			return false
		}
		query_state, query, _, query_err := os.process_exec({command = {"pkg", "query", "%n", dist_package_name(string(owner))}}, context.temp_allocator)
		if query_err != nil || query_state.exit_code != 0 {
			fmt.eprintfln("%s", term.err(fmt.tprintf("dist: pkg does not know the package %s", dist_package_name(string(owner))), .Bold_Red))
			return false
		}
		package_name := dist_package_name(string(query))
		if !slice.contains(packages[:], package_name) {
			append(&packages, package_name)
		}
	}
	slice.sort(packages[:])
	odin_release, _ := os.read_entire_file("ODIN_VERSION", context.temp_allocator)
	readme := dist_bsd_readme(fmt.tprintf("rocinante for %s", dist_system()), packages[:], strings.trim_space(string(odin_release)), "pkg install", "pkg install git gmake llvm19")
	if write_err := os.write_entire_file(fmt.tprintf("%s/README.txt", root), transmute([]byte)readme); write_err != nil {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot write the README: %v", write_err), .Bold_Red))
		return false
	}
	// the same names, a line each, for the package of `roci` that is made from the download
	listed := strings.concatenate({strings.join(packages[:], "\n", context.temp_allocator), "\n"}, context.temp_allocator)
	if write_err := os.write_entire_file(fmt.tprintf("%s/share/rocinante/%s", root, dist_bsd_packages_file(dist_system())), transmute([]byte)listed); write_err != nil {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot write the list of packages: %v", write_err), .Bold_Red))
		return false
	}
	fmt.printfln("   %s%s", term.out_icon(.Ok), term.out(strings.join(packages[:], " ", context.temp_allocator), .Green))
	return true
}

// The line of `SHA256SUMS` for an archive, as `shasum -a 256` writes it, from the sum alone that `sha256 -q` prints.
dist_checksum_line :: proc(sum, archive: string, allocator := context.temp_allocator) -> string {
	return fmt.aprintf("%s  %s\n", strings.trim_space(sum), archive, allocator = allocator)
}

// ---- OpenBSD ----
//
// Like FreeBSD's, with one library carried: OpenBSD has no package of SDL3_ttf, so `roci` is linked with the one that
// `tools/package-libs.sh openbsd` builds (FreeType and HarfBuzz inside it) and finds it in `lib` beside `bin` through a RUNPATH of
// `$ORIGIN/../lib`, which OpenBSD's loader expands. The rest (SDL3, shaderc, SPIRV-Cross) are packages the download names.

// The library `roci` and every app carry on OpenBSD.
DIST_OPENBSD_CARRIED :: "libSDL3_ttf.so.0"

// Where `ldd` on OpenBSD says each library a program asks for is: its lines are columns (`start end type ref sym_ref full_name`) with the path last,
// not `name => path`. The key is the file's own name.
dist_parse_openbsd_ldd :: proc(text: string, allocator := context.temp_allocator) -> map[string]string {
	found := make(map[string]string, 8, allocator)
	for line in strings.split_lines(text, context.temp_allocator) {
		fields := strings.fields(line, context.temp_allocator)
		if len(fields) < 7 || fields[2] == "exe" || !strings.has_prefix(fields[len(fields) - 1], "/") {
			continue
		}
		path := fields[len(fields) - 1]
		found[strings.clone(path[strings.last_index_byte(path, '/') + 1:], allocator)] = strings.clone(path, allocator)
	}
	return found
}

// Whether an OpenBSD library is the base system's (whose libraries every computer of it has), a package's, or neither.
Dist_Library_Home :: enum {
	Base,
	Package,
	Elsewhere,
}

dist_openbsd_home :: proc(path: string) -> Dist_Library_Home {
	switch {
	case strings.has_prefix(path, "/usr/lib/"), strings.has_prefix(path, "/usr/X11R6/lib/"): return .Base
	case strings.has_prefix(path, "/usr/local/lib/"):                                       return .Package
	}
	return .Elsewhere
}

// The package `pkg_info -E file` says owns a file, without its version: its line is `/usr/local/lib/libSDL3.so.0.1: sdl3-3.4.20`, and
// the name is `sdl3`. The version starts at the last hyphen followed by a digit. Empty when the text names no package with a version.
dist_openbsd_package_stem :: proc(text: string) -> string {
	line, _, _ := strings.partition(strings.trim_space(text), "\n")
	colon := strings.last_index(line, ": ")
	if colon < 0 {
		return ""
	}
	name := strings.trim_space(line[colon + 2:])
	for i := len(name) - 2; i > 0; i -= 1 {
		if name[i] == '-' && name[i + 1] >= '0' && name[i + 1] <= '9' {
			return name[:i]
		}
	}
	return ""
}

// OpenBSD: `roci` is linked with the SDL3_ttf of `.cache/package/openbsd/lib`, told to look for it in `../lib`, and that library is put in
// `lib`. What else `roci` asks for must be the base system's or owned by a package, which is looked up with `pkg_info -E`.
dist_program_openbsd :: proc(root: string) -> bool {
	program := fmt.tprintf("%s/bin/roci", root)
	cwd, _ := os.get_working_directory(context.temp_allocator)
	libs := fmt.tprintf("%s/.cache/package/openbsd/lib", cwd)
	flags := fmt.tprintf("-extra-linker-flags:-Wl,-rpath,$ORIGIN/../lib -L%s", libs)
	if !step("build roci", {"odin", "build", "cli", "-o:speed", fmt.tprintf("-out:%s", program), flags, version_define()}) {
		return false
	}
	state, dynamic_section, _, err := os.process_exec({command = {"readelf", "-d", program}}, context.temp_allocator)
	if err != nil || state.exit_code != 0 {
		fmt.eprintfln("%s", term.err("dist: cannot read what roci asks for (readelf -d)", .Bold_Red))
		return false
	}
	// the program is not yet beside its `lib`, so the loader is told where the carried library is, as it will find it later
	listing: []byte
	state, listing, _, err = os.process_exec({command = {"env", fmt.tprintf("LD_LIBRARY_PATH=%s", libs), "ldd", program}}, context.temp_allocator)
	if err != nil || state.exit_code != 0 {
		fmt.eprintfln("%s", term.err("dist: cannot read what roci links with (ldd)", .Bold_Red))
		return false
	}
	resolved := dist_parse_openbsd_ldd(string(listing))
	fmt.printfln("%s", term.out("== find the packages roci needs", .Bold_Cyan))
	packages := make([dynamic]string, context.temp_allocator)
	for name in dist_needed_libraries(string(dynamic_section)) {
		path, found := resolved[name]
		if !found {
			fmt.eprintfln("%s", term.err(fmt.tprintf("dist: roci asks for %s and the loader cannot find it", name), .Bold_Red))
			return false
		}
		if name == DIST_OPENBSD_CARRIED {
			if !dist_copy_file(path, fmt.tprintf("%s/lib/%s", root, name)) {
				return false
			}
			continue
		}
		switch dist_openbsd_home(path) {
		case .Base:
			continue
		case .Elsewhere:
			fmt.eprintfln("%s", term.err(fmt.tprintf("dist: roci asks for %s, found at %s, which neither the base system nor a package holds", name, path), .Bold_Red))
			return false
		case .Package:
		}
		owner_state, owner, _, owner_err := os.process_exec({command = {"pkg_info", "-E", path}}, context.temp_allocator)
		stem := dist_openbsd_package_stem(string(owner))
		if owner_err != nil || owner_state.exit_code != 0 || stem == "" {
			fmt.eprintfln("%s", term.err(fmt.tprintf("dist: no package owns %s (pkg_info -E)", path), .Bold_Red))
			return false
		}
		if !slice.contains(packages[:], stem) {
			append(&packages, stem)
		}
	}
	slice.sort(packages[:])
	odin_release, _ := os.read_entire_file("ODIN_VERSION", context.temp_allocator)
	readme := dist_bsd_readme("rocinante for openbsd", packages[:], strings.trim_space(string(odin_release)), "pkg_add", "pkg_add git gmake llvm%19", "SDL3_ttf (FreeType and HarfBuzz inside it)")
	if write_err := os.write_entire_file(fmt.tprintf("%s/README.txt", root), transmute([]byte)readme); write_err != nil {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot write the README: %v", write_err), .Bold_Red))
		return false
	}
	listed := strings.concatenate({strings.join(packages[:], "\n", context.temp_allocator), "\n"}, context.temp_allocator)
	if write_err := os.write_entire_file(fmt.tprintf("%s/share/rocinante/%s", root, dist_bsd_packages_file(dist_system())), transmute([]byte)listed); write_err != nil {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot write the list of packages: %v", write_err), .Bold_Red))
		return false
	}
	fmt.printfln("   %s%s", term.out_icon(.Ok), term.out(strings.join(packages[:], " ", context.temp_allocator), .Green))
	return dist_check_openbsd_library(root)
}

// The library the download carries must ask only for SDL3 and the base system, as `package-libs.sh` checked when it was built; a copy
// that asks for more would send a computer without it looking.
dist_check_openbsd_library :: proc(root: string) -> bool {
	library := fmt.tprintf("%s/lib/%s", root, DIST_OPENBSD_CARRIED)
	state, section, _, err := os.process_exec({command = {"readelf", "-d", library}}, context.temp_allocator)
	if err != nil || state.exit_code != 0 {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot read what %s asks for (readelf -d)", DIST_OPENBSD_CARRIED), .Bold_Red))
		return false
	}
	for name in dist_needed_libraries(string(section)) {
		allowed := false
		for prefix in ([]string{"libSDL3.so", "libc.so", "libm.so", "libpthread.so", "libc++.so", "libc++abi.so"}) {
			allowed ||= strings.has_prefix(name, prefix)
		}
		if !allowed {
			fmt.eprintfln("%s", term.err(fmt.tprintf("dist: %s asks for %s, which the download neither carries nor can count on the system for", DIST_OPENBSD_CARRIED, name), .Bold_Red))
			return false
		}
	}
	return true
}
