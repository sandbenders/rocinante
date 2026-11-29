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

// The file of `share/rocinante` that names the packages the download needs, one a line.
DIST_BSD_PACKAGES_FILE :: "freebsd-packages.txt"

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

// `README.txt` of a BSD download: what to install first, since the download carries no libraries. `packages` are the names, sorted.
dist_bsd_readme :: proc(name: string, packages: []string, odin_release: string, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	fmt.sbprintf(&b, "%s\n\nThis folder holds roci, the source a compiled sketch is built with and the examples. It carries no libraries: it uses the ones\nthe computer's own packages hold. Install them first (as root):\n\n  pkg install", name)
	for p in packages {
		fmt.sbprintf(&b, " %s", p)
	}
	fmt.sbprintf(&b, "\n\nCompiling a sketch and making apps need Odin %s: `pkg install odin-lang` when that package is this release, else build it from\nits source tag (https://odin-lang.org/docs/install/) and put it first on the PATH or set ROCI_ODIN to its folder. `roci doctor` says what is missing.\n", odin_release)
	return strings.to_string(b)
}

// FreeBSD (and OpenBSD): `roci` is built as it is and linked with what the computer has. The libraries it asks for itself must each be
// the base system's or owned by a package, which is looked up with `pkg which`; any other would send a computer without it
// looking for it, so it stops the download.
dist_program_freebsd :: proc(root: string) -> bool {
	program := fmt.tprintf("%s/bin/roci", root)
	if !step("build roci", {"odin", "build", "cli", "-o:speed", fmt.tprintf("-out:%s", program)}) {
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
	readme := dist_bsd_readme(fmt.tprintf("rocinante for %s", dist_system()), packages[:], strings.trim_space(string(odin_release)))
	if write_err := os.write_entire_file(fmt.tprintf("%s/README.txt", root), transmute([]byte)readme); write_err != nil {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot write the README: %v", write_err), .Bold_Red))
		return false
	}
	// the same names, a line each, for the package of `roci` that is made from the download
	listed := strings.concatenate({strings.join(packages[:], "\n", context.temp_allocator), "\n"}, context.temp_allocator)
	if write_err := os.write_entire_file(fmt.tprintf("%s/share/rocinante/%s", root, DIST_BSD_PACKAGES_FILE), transmute([]byte)listed); write_err != nil {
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
