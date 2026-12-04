// SPDX-License-Identifier: 0BSD
//
// The Windows download, made by `dist` on Windows: the folder with `bin\roci.exe` and the two libraries it needs beside it (SDL3
// and SDL3_ttf, from the pinned Odin's `vendor/sdl3`, which `roci package windows` carries in an app too), zipped by the `tar`
// Windows has, and an installer of it, `rocinante-<version>-windows-amd64-setup.exe`: the setup program of `roci/install/setup`
// with the folder appended, which puts it in Program Files and `bin` on the PATH of everyone on the computer. A compiled sketch
// needs nothing else: Odin is fetched by `roci` with SDL3's import libraries in it, and Windows compiles shaders itself.
//
// Everything here builds on every system, so the parts that are only names and bytes are tested everywhere; only Windows calls it.
package build

import "core:crypto/sha2"
import "core:encoding/hex"
import "core:fmt"
import "core:os"
import "core:strings"

import "../roci/install"
import "../tools/term"

// The libraries `roci.exe` loads that Windows does not have, where the pinned Odin keeps them, and their names beside the program.
DIST_WINDOWS_LIBRARIES := [?][2]string{
	{"vendor/sdl3/SDL3.dll", "SDL3.dll"},
	{"vendor/sdl3/ttf/SDL3_ttf.dll", "SDL3_ttf.dll"},
}

// The installer's name beside the zip: `rocinante-2026.1.0-alpha-windows-amd64-setup.exe`, as the winget manifest expects it.
dist_setup_name :: proc(name: string, allocator := context.temp_allocator) -> string {
	return strings.concatenate({name, "-setup.exe"}, allocator)
}

// What the installer says about what it carries: rocinante, a command whose `roci.exe` is in `bin`, in Program Files\rocinante.
dist_setup_app :: proc(version: string, size_bytes: int) -> install.App {
	return install.App{
		name = "rocinante",
		id = "rocinante",
		version = version,
		publisher = "rocinante",
		folder = "rocinante",
		executable = "roci.exe",
		command = "bin",
		size_kb = (size_bytes + 1023) / 1024,
	}
}

// A line of `SHA256SUMS` for a file's bytes: the sum in lowercase hexadecimal, two spaces and the name, as `shasum -a 256` writes it.
dist_sha256_line :: proc(data: []byte, name: string, allocator := context.temp_allocator) -> string {
	ctx: sha2.Context_256
	sha2.init_256(&ctx)
	sha2.update(&ctx, data)
	digest: [sha2.DIGEST_SIZE_256]byte
	sha2.final(&ctx, digest[:])
	return fmt.aprintf("%s  %s\n", string(hex.encode(digest[:], context.temp_allocator)), name, allocator = allocator)
}

// The resource script of the setup program: its manifest, which asks Windows for an administrator.
dist_setup_rc :: proc(manifest_path: string, allocator := context.temp_allocator) -> string {
	escaped, _ := strings.replace_all(manifest_path, `\`, `\\`, context.temp_allocator)
	return fmt.aprintf("#pragma code_page(65001)\n1 24 \"%s\"\n", escaped, allocator = allocator) // 24 is RT_MANIFEST, 1 the program's own
}

// The files of a folder and the folders in it, with their paths from it written with slashes, for the installer's archive.
dist_collect_files :: proc(base, path: string, files: ^[dynamic]install.File) -> bool {
	folder := base if path == "" else fmt.tprintf("%s/%s", base, path)
	entries, err := os.read_all_directory_by_path(folder, context.temp_allocator)
	if err != nil {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot read %s: %v", folder, err), .Bold_Red))
		return false
	}
	for entry in entries {
		child := entry.name if path == "" else fmt.tprintf("%s/%s", path, entry.name)
		if entry.type == .Directory {
			if !dist_collect_files(base, child, files) {
				return false
			}
		} else if entry.type == .Regular {
			data, read_err := os.read_entire_file(fmt.tprintf("%s/%s", base, child), context.temp_allocator)
			if read_err != nil {
				fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot read %s/%s: %v", base, child, read_err), .Bold_Red))
				return false
			}
			append(files, install.File{path = child, data = data})
		}
	}
	return true
}

// `roci.exe`, built optimised, with the libraries it loads beside it.
dist_program_windows :: proc(root: string) -> bool {
	program := fmt.tprintf("%s/bin/roci.exe", root)
	if !step("build roci", {"odin", "build", "cli", "-o:speed", fmt.tprintf("-out:%s", program), version_define()}) {
		return false
	}
	odin_root, found := dist_odin_root()
	if !found {
		return false
	}
	for library in DIST_WINDOWS_LIBRARIES {
		if !dist_copy_file(fmt.tprintf("%s/%s", odin_root, library[0]), fmt.tprintf("%s/bin/%s", root, library[1])) {
			return false
		}
	}
	return true
}

// The folder of the Odin on the PATH (`odin root`), which `check_odin` has found to be the pinned release.
dist_odin_root :: proc() -> (root: string, ok: bool) {
	state, stdout, _, err := os.process_exec({command = {"odin", "root"}}, context.temp_allocator)
	if err != nil || state.exit_code != 0 {
		fmt.eprintfln("%s", term.err("dist: cannot ask Odin where it is (odin root)", .Bold_Red))
		return "", false
	}
	root, _ = strings.replace_all(strings.trim_space(string(stdout)), `\`, "/", context.temp_allocator)
	return strings.trim_right(root, "/"), true
}

// The `tar` Windows itself has (bsdtar, which writes zips), not the one Git Bash puts first on the PATH.
dist_windows_tar :: proc() -> string {
	system := os.get_env("SystemRoot", context.temp_allocator)
	if system == "" {
		system = `C:\Windows`
	}
	return fmt.tprintf(`%s\System32\tar.exe`, strings.trim_right(system, `\`))
}

// Writes the checksum of a file of `output/dist` beside it, as `<file>.sha256`.
dist_write_checksum :: proc(file: string) -> bool {
	data, err := os.read_entire_file(fmt.tprintf("%s/%s", DIST_OUT, file), context.temp_allocator)
	if err != nil {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot read %s/%s: %v", DIST_OUT, file, err), .Bold_Red))
		return false
	}
	if write_err := os.write_entire_file(fmt.tprintf("%s/%s.sha256", DIST_OUT, file), transmute([]byte)dist_sha256_line(data, file)); write_err != nil {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot write the checksum: %v", write_err), .Bold_Red))
		return false
	}
	return true
}

// The zip of the folder and the installer, each with its checksum.
dist_archive_windows :: proc(name, version: string) -> bool {
	zip := fmt.tprintf("%s.zip", name)
	os.remove(fmt.tprintf("%s/%s", DIST_OUT, zip))
	if !step("zip it", {dist_windows_tar(), "-a", "-c", "-f", fmt.tprintf("%s/%s", DIST_OUT, zip), "-C", DIST_OUT, name}) {
		return false
	}
	if !dist_write_checksum(zip) {
		return false
	}
	fmt.printfln("%s%s", term.out_icon(.Ok), term.out(fmt.tprintf("dist: %s/%s", DIST_OUT, zip), .Bold))
	setup := dist_setup_name(name)
	if !dist_setup(name, version, setup) || !dist_write_checksum(setup) {
		return false
	}
	fmt.printfln("%s%s", term.out_icon(.Ok), term.out(fmt.tprintf("dist: %s/%s", DIST_OUT, setup), .Bold))
	return true
}

// The installer: the setup program, built with a manifest that asks for an administrator; a copy of it as `uninstall.exe`; and the
// archive of `setup.ini`, the download's folder and that uninstaller, appended to the program with the trailer that finds it.
dist_setup :: proc(name, version, setup: string) -> bool {
	work := fmt.tprintf("%s/setup-work", DIST_OUT)
	os.remove_all(work)
	if err := os.make_directory_all(work); err != nil {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot make %s: %v", work, err), .Bold_Red))
		return false
	}
	defer os.remove_all(work)
	cwd, _ := os.get_working_directory(context.temp_allocator)
	manifest := fmt.tprintf("%s/%s/setup.manifest", cwd, work)
	rc := fmt.tprintf("%s/%s/setup.rc", cwd, work)
	if os.write_entire_file(manifest, transmute([]byte)string(install.SETUP_MANIFEST)) != nil || os.write_entire_file(rc, transmute([]byte)dist_setup_rc(manifest)) != nil {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot write the installer's resources in %s", work), .Bold_Red))
		return false
	}
	program := fmt.tprintf("%s/setup-program.exe", work)
	if !step("build the installer", {"odin", "build", "roci/install/setup", "-o:speed", fmt.tprintf("-out:%s", program), fmt.tprintf("-resource:%s", rc), "-subsystem:windows"}) {
		return false
	}
	program_bytes, program_err := os.read_entire_file(program, context.temp_allocator)
	if program_err != nil {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot read %s", program), .Bold_Red))
		return false
	}

	fmt.printfln("%s", term.out("== pack the download into the installer", .Bold_Cyan))
	tree := make([dynamic]install.File, context.temp_allocator)
	if !dist_collect_files(fmt.tprintf("%s/%s", DIST_OUT, name), "", &tree) {
		return false
	}
	size := len(program_bytes)
	for f in tree {
		size += len(f.data)
	}
	files := make([dynamic]install.File, context.temp_allocator)
	append(&files, install.File{path = install.SETUP_INI, data = transmute([]u8)install.write_ini(dist_setup_app(version, size), context.temp_allocator)})
	append(&files, ..tree[:])
	append(&files, install.File{path = "uninstall.exe", data = program_bytes})
	archive := install.pack(files[:], context.temp_allocator)

	whole := make([dynamic]u8, 0, len(program_bytes) + len(archive) + install.TRAILER_SIZE, context.temp_allocator)
	append(&whole, ..program_bytes)
	append(&whole, ..archive)
	append(&whole, ..install.trailer(len(program_bytes), len(archive), context.temp_allocator))
	path := fmt.tprintf("%s/%s", DIST_OUT, setup)
	if err := os.write_entire_file(path, whole[:]); err != nil {
		fmt.eprintfln("%s", term.err(fmt.tprintf("dist: cannot write %s: %v", path, err), .Bold_Red))
		return false
	}
	// read back as the installer will
	found, has := install.find_archive(whole[:])
	entries, read_ok := install.read_archive(found, context.temp_allocator)
	if !has || !read_ok || len(entries) != len(files) {
		fmt.eprintfln("%s", term.err("dist: the installer was made, but what it carries cannot be read back from it", .Bold_Red))
		return false
	}
	return true
}
