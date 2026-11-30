// SPDX-License-Identifier: 0BSD
//
// The Odin that compiling a sketch needs: the release this rocinante is pinned to, whatever the computer has.
//
// `prepare_odin` finds it, in this order, and puts its folder first on the PATH of this program (and so of everything it starts,
// the compiler, the build scripts), never on the person's own PATH:
//
//   1. `ROCI_ODIN`: a folder holding `odin`, or an archive of the release, for a computer with no network;
//   2. rocinante's own folder (`odin/<release>` in its data folder), where a release fetched before was put;
//   3. the Odin on the PATH, or in the places a package manager puts it (Homebrew's `/opt/homebrew/bin` and `/usr/local/bin` on a
//      Mac, `/usr/local/bin` elsewhere) when the PATH of a program started from a menu does not name them, when it is the pinned
//      release;
//   4. otherwise the release is fetched from Odin's own releases on GitHub (after asking, where someone can answer), checked
//      against the SHA-256 in `ODIN_SHA256` and unpacked into rocinante's own folder.
//
// An Odin the person installed is never changed, and another release of it is never used, so a sketch is built the same
// everywhere. Odin publishes no archive for FreeBSD or OpenBSD, so those say how to get the release (their package, or a build
// from source) instead of fetching.
package main

import "core:crypto/sha2"
import "core:encoding/hex"
import "core:fmt"
import "core:os"
import "core:strings"

import "../tools/term"

// The SHA-256 of each archive of the pinned release, one per line as `shasum -a 256` writes it: the checksum, two spaces,
// the archive's name. Read into the program, so the checksums travel with the release they belong to.
ODIN_CHECKSUMS :: #load("../ODIN_SHA256", string)

ODIN_RELEASES_URL :: "https://github.com/odin-lang/Odin/releases/download"

// The name of Odin's archive for this computer, from its release's name: `odin-macos-arm64-dev-2026-11.tar.gz`. False for a
// system or processor Odin publishes none for.
odin_archive_name :: proc(release: string, system: string = SYSTEM_NAME, arch: string = ARCH_NAME, allocator := context.temp_allocator) -> (name: string, ok: bool) {
	switch {
	case system == "macos" && arch == "arm64", system == "linux" && (arch == "arm64" || arch == "amd64"):
		return strings.concatenate({"odin-", system, "-", arch, "-", release, ".tar.gz"}, allocator), true
	case system == "windows" && arch == "amd64":
		return strings.concatenate({"odin-windows-amd64-", release, ".zip"}, allocator), true
	}
	return "", false
}

SYSTEM_NAME :: "macos" when ODIN_OS == .Darwin else "windows" when ODIN_OS == .Windows else "linux" when ODIN_OS == .Linux else "freebsd" when ODIN_OS == .FreeBSD else "openbsd" when ODIN_OS == .OpenBSD else "unknown"
ARCH_NAME :: "arm64" when ODIN_ARCH == .arm64 else "amd64" when ODIN_ARCH == .amd64 else "other"

// The checksum written for an archive in `text`, in the form of `ODIN_SHA256`.
odin_checksum_for :: proc(text, name: string) -> (checksum: string, found: bool) {
	for line in strings.split_lines(text, context.temp_allocator) {
		sum, _, rest := strings.partition(strings.trim_space(line), " ")
		if rest != "" && strings.trim_space(rest) == name && len(sum) == 64 {
			return sum, true
		}
	}
	return "", false
}

// The SHA-256 of a file, as lower-case hex.
sha256_of_file :: proc(path: string) -> (hex_text: string, ok: bool) {
	file, open_err := os.open(path)
	if open_err != nil {
		return "", false
	}
	defer os.close(file)
	ctx: sha2.Context_256
	sha2.init_256(&ctx)
	buffer := make([]byte, 1 << 20, context.temp_allocator)
	for {
		n, read_err := os.read(file, buffer)
		if n > 0 {
			sha2.update(&ctx, buffer[:n])
		}
		if read_err != nil || n <= 0 {
			break
		}
	}
	digest: [sha2.DIGEST_SIZE_256]byte
	sha2.final(&ctx, digest[:])
	return string(hex.encode(digest[:], context.temp_allocator)), true
}

// rocinante's own folder for what it fetches: `ROCI_DATA`, else the system's place for a program's data.
data_folder :: proc() -> string {
	if env := os.get_env("ROCI_DATA", context.temp_allocator); env != "" {
		return strings.trim_right(env, "/\\")
	}
	when ODIN_OS == .Windows {
		local := os.get_env("LOCALAPPDATA", context.temp_allocator)
		return strings.concatenate({strings.trim_right(local, "\\"), "\\rocinante"}, context.temp_allocator)
	} else when ODIN_OS == .Darwin {
		home := os.get_env("HOME", context.temp_allocator)
		return strings.concatenate({home, "/Library/Application Support/rocinante"}, context.temp_allocator)
	} else {
		home := os.get_env("HOME", context.temp_allocator)
		if xdg := os.get_env("XDG_DATA_HOME", context.temp_allocator); xdg != "" {
			return strings.concatenate({strings.trim_right(xdg, "/"), "/rocinante"}, context.temp_allocator)
		}
		return strings.concatenate({home, "/.local/share/rocinante"}, context.temp_allocator)
	}
}

odin_executable :: proc(folder: string) -> string {
	return strings.concatenate({folder, "/odin.exe" if ODIN_OS == .Windows else "/odin"}, context.temp_allocator)
}

// Where the fetched copy of a release lives.
managed_odin_folder :: proc(release: string) -> string {
	return strings.concatenate({data_folder(), "/odin/", release}, context.temp_allocator)
}

// Puts a folder first on the PATH of this program, so every program it starts finds that Odin before any other.
put_first_on_path :: proc(folder: string) {
	separator := ";" if ODIN_OS == .Windows else ":"
	old := os.get_env("PATH", context.temp_allocator)
	_ = os.set_env("PATH", strings.concatenate({folder, separator, old}, context.temp_allocator))
}

// Where a package manager puts Odin, for a program whose PATH does not name them (one started from a menu or a launcher).
known_odin_folders :: proc() -> []string {
	when ODIN_OS == .Darwin {
		return KNOWN_ODIN_FOLDERS_MAC[:]
	} else when ODIN_OS == .Windows {
		return nil
	} else {
		return KNOWN_ODIN_FOLDERS_UNIX[:]
	}
}

@(private = "file")
KNOWN_ODIN_FOLDERS_MAC := [?]string{"/opt/homebrew/bin", "/usr/local/bin"}
@(private = "file")
KNOWN_ODIN_FOLDERS_UNIX := [?]string{"/usr/local/bin"}

// The first of those folders (or of `folders`) whose `odin` is the pinned release.
find_known_odin :: proc(folders: []string) -> (folder: string, found: bool) {
	for candidate in folders {
		if odin_is_pinned(odin_executable(candidate)) {
			return candidate, true
		}
	}
	return "", false
}

// Makes `odin` of a shared folder such as Homebrew's available to what this program starts without putting the whole folder
// first on the PATH (it holds other programs too): a link to it in rocinante's own `bin` folder, which goes first instead. Where
// a link cannot be made the shared folder goes first.
put_known_odin_on_path :: proc(folder: string) {
	shim := strings.concatenate({data_folder(), "/bin"}, context.temp_allocator)
	link := odin_executable(shim)
	if os.make_directory_all(shim) == nil {
		os.remove(link)
		if os.symlink(odin_executable(folder), link) == nil && odin_is_pinned(link) {
			put_first_on_path(shim)
			return
		}
	}
	put_first_on_path(folder)
}

// Whether the Odin at `executable` (or on the PATH, when it is empty) is the pinned release.
odin_is_pinned :: proc(executable := "odin") -> bool {
	state, stdout, _, err := os.process_exec({command = {executable, "version"}}, context.temp_allocator)
	return err == nil && state.exit_code == 0 && strings.contains(string(stdout), ODIN_VERSION)
}

// The folder that holds `odin` in an unpacked archive: the folder itself, or the one folder inside it (Odin's archives are
// packed either way).
odin_folder_inside :: proc(root: string) -> (folder: string, found: bool) {
	if os.exists(odin_executable(root)) {
		return root, true
	}
	entries, err := os.read_all_directory_by_path(root, context.temp_allocator)
	if err != nil {
		return "", false
	}
	for entry in entries {
		if entry.type == .Directory {
			inside := strings.concatenate({root, "/", entry.name}, context.temp_allocator)
			if os.exists(odin_executable(inside)) {
				return inside, true
			}
		}
	}
	return "", false
}

// Unpacks an archive of Odin into `destination` (made if it is not there): the archive goes into a folder beside it first and
// the folder that holds `odin` is moved into place, so a stopped unpacking never leaves a half Odin where one is looked for.
unpack_odin :: proc(archive, destination: string, err: ^strings.Builder) -> bool {
	partial := strings.concatenate({destination, ".partial"}, context.temp_allocator)
	os.remove_all(partial)
	if make_err := os.make_directory_all(partial); make_err != nil {
		fmt.sbprintf(err, "I cannot make the folder %s for Odin: %v.\n", partial, make_err)
		return false
	}
	state, _, stderr, run_err := os.process_exec({command = {"tar", "-xzf", archive, "-C", partial}}, context.temp_allocator)
	if run_err != nil || state.exit_code != 0 {
		fmt.sbprintf(err, "I could not unpack Odin from %s (`tar -xzf` said: %s).\n", archive, strings.trim_space(string(stderr)))
		os.remove_all(partial)
		return false
	}
	inside, found := odin_folder_inside(partial)
	if !found {
		fmt.sbprintf(err, "The archive %s has no `odin` in it, so I did not use it.\n", archive)
		os.remove_all(partial)
		return false
	}
	os.remove_all(destination)
	if parent_end := strings.last_index_byte(destination, '/'); parent_end > 0 {
		os.make_directory_all(destination[:parent_end])
	}
	if move_err := os.rename(inside, destination); move_err != nil {
		fmt.sbprintf(err, "I could not move Odin into %s: %v.\n", destination, move_err)
		os.remove_all(partial)
		return false
	}
	os.remove_all(partial)
	return true
}

// Fetches the pinned Odin, checks it and unpacks it into rocinante's folder. `archive_path` is an archive already on the
// computer (from `ROCI_ODIN`), or empty to download one.
install_odin :: proc(archive_path: string, err: ^strings.Builder) -> (folder: string, ok: bool) {
	name, has_archive := odin_archive_name(ODIN_VERSION)
	if !has_archive {
		fmt.sbprintf(err, "%s\n", odin_help(SYSTEM_NAME, ODIN_VERSION, installed_odin_release()))
		return "", false
	}
	want, has_sum := odin_checksum_for(ODIN_CHECKSUMS, name)
	if !has_sum {
		fmt.sbprintf(err, "This rocinante has no checksum for %s, so I will not use it.\n", name)
		return "", false
	}
	destination := managed_odin_folder(ODIN_VERSION)
	archive := archive_path
	downloaded := archive_path == ""
	defer if downloaded {os.remove(archive)}
	if downloaded {
		url := strings.concatenate({ODIN_RELEASES_URL, "/", ODIN_VERSION, "/", name}, context.temp_allocator)
		if !confirm_odin_download(url) {
			fmt.sbprintf(err, "Compiling needs Odin %s. Say yes to fetching it, or get it yourself and set ROCI_ODIN to its folder or its archive (`roci doctor` has the steps). To fetch it without being asked, set ROCI_ASSUME_YES=1.\n", ODIN_VERSION)
			return "", false
		}
		if make_err := os.make_directory_all(data_folder()); make_err != nil {
			fmt.sbprintf(err, "I cannot make the folder %s: %v.\n", data_folder(), make_err)
			return "", false
		}
		archive = strings.concatenate({data_folder(), "/", name, ".download"}, context.temp_allocator)
		fmt.eprintfln("%s", term.err(fmt.tprintf("Fetching Odin %s (%s)", ODIN_VERSION, name), .Bold_Cyan))
		state, _, stderr, run_err := os.process_exec({command = {"curl", "--fail", "--location", "--silent", "--show-error", "--output", archive, url}}, context.temp_allocator)
		if run_err != nil {
			fmt.sbprintf(err, "I need `curl` to fetch Odin and cannot run it. Install it, or get Odin yourself and set ROCI_ODIN.\n")
			return "", false
		}
		if state.exit_code != 0 {
			fmt.sbprintf(err, "I could not download %s: %s\nCheck the network, or get Odin yourself and set ROCI_ODIN to its folder or its archive.\n", url, strings.trim_space(string(stderr)))
			return "", false
		}
	}
	got, hashed := sha256_of_file(archive)
	if !hashed || got != want {
		fmt.sbprintf(err, "%s is not the archive I expected (its SHA-256 is %s, and I was told %s), so I did not use it.\n", archive, got, want)
		return "", false
	}
	if !unpack_odin(archive, destination, err) {
		return "", false
	}
	return destination, true
}

// Asks, where someone can answer, before the first download. `ROCI_ASSUME_YES` answers for a script.
confirm_odin_download :: proc(url: string) -> bool {
	if os.get_env("ROCI_ASSUME_YES", context.temp_allocator) != "" {
		return true
	}
	if !term.in_terminal() {
		return false
	}
	fmt.eprintfln("%s", term.err(fmt.tprintf("Compiling a sketch needs Odin %s, which this computer does not have. It is fetched once from Odin's own releases (%s), checked, and kept in rocinante's folder; the Odin you may have is not touched.", ODIN_VERSION, url), .Bold_Cyan))
	return ask_yes_no("Fetch it now? It is about 60 to 160 MB.")
}

// Finds the pinned Odin and puts its folder first on this program's PATH. False, with what to do in `err`, when it cannot.
prepare_odin :: proc(err: ^strings.Builder) -> bool {
	if env := os.get_env("ROCI_ODIN", context.temp_allocator); env != "" {
		if os.is_directory(env) {
			if !odin_is_pinned(odin_executable(strings.trim_right(env, "/\\"))) {
				fmt.sbprintf(err, "The Odin in ROCI_ODIN (%s) is not the release %s this rocinante is pinned to.\n", env, ODIN_VERSION)
				return false
			}
			put_first_on_path(strings.trim_right(env, "/\\"))
			return true
		}
		folder, installed := install_odin(env, err)
		if !installed {
			return false
		}
		put_first_on_path(folder)
		return true
	}
	managed := managed_odin_folder(ODIN_VERSION)
	if odin_is_pinned(odin_executable(managed)) {
		put_first_on_path(managed)
		return true
	}
	if odin_is_pinned() {
		return true
	}
	if known, found := find_known_odin(known_odin_folders()); found {
		put_known_odin_on_path(known)
		return true
	}
	folder: string
	installed: bool
	if _, fetchable := odin_archive_name(ODIN_VERSION); !fetchable && ODIN_BUILDS_FROM_SOURCE {
		folder, installed = build_odin(err)
	} else {
		folder, installed = install_odin("", err)
	}
	if !installed {
		return false
	}
	if !odin_is_pinned(odin_executable(folder)) {
		fmt.sbprintf(err, "The Odin I %s does not say it is %s, so I did not use it.\n", "built" if ODIN_BUILDS_FROM_SOURCE else "fetched", ODIN_VERSION)
		return false
	}
	put_first_on_path(folder)
	return true
}

// Where the pinned Odin is without fetching anything, for `roci doctor`: the folder, or "" when there is none yet.
find_pinned_odin :: proc() -> (where_: string, found: bool) {
	if env := os.get_env("ROCI_ODIN", context.temp_allocator); env != "" && os.is_directory(env) && odin_is_pinned(odin_executable(strings.trim_right(env, "/\\"))) {
		return env, true
	}
	managed := managed_odin_folder(ODIN_VERSION)
	if odin_is_pinned(odin_executable(managed)) {
		return managed, true
	}
	if odin_is_pinned() {
		return "the PATH", true
	}
	if known, in_known := find_known_odin(known_odin_folders()); in_known {
		return known, true
	}
	return "", false
}

// What to do about Odin on a system where Odin publishes no download to fetch: `installed` is what `odin version` says of the Odin on
// the PATH ("" when there is none), `release` the pinned one. A person with another release is told so before being told what to
// install, since "install Odin" would sound as if there were none.
odin_help :: proc(system, release, installed: string, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	fmt.sbprintf(&b, "Odin publishes no download for this computer. ")
	if installed != "" {
		fmt.sbprintf(&b, "The Odin on the PATH is %s, and this rocinante is pinned to %s, so that every sketch is built the same everywhere. ", installed, release)
	}
	switch system {
	case "freebsd", "openbsd":
		// rocinante builds the release itself from its source when it is not there, so this is for an archive given by hand
		fmt.sbprintf(&b, "Leave out ROCI_ODIN to have it built once from its source (that needs git, gmake and LLVM installed: %s), or set ROCI_ODIN to a folder with Odin %s in it.", odin_build_install_line(system), release)
	case:
		fmt.sbprintf(&b, "Install the release %s from your system's packages or build it from source (https://odin-lang.org/docs/install/), and put it first on the PATH or set ROCI_ODIN to its folder.", release)
	}
	return strings.to_string(b)
}

// The release the Odin on the PATH says it is (`dev-2026-10`), or "" when there is none.
installed_odin_release :: proc() -> string {
	line, ok := probe("odin", "version")
	if !ok {
		return ""
	}
	if at := strings.index(line, "version "); at >= 0 {
		return strings.trim_space(line[at + len("version "):])
	}
	return strings.trim_space(line)
}

// ---- building the pinned Odin from its source, where Odin publishes no download ----
//
// FreeBSD has no archive of Odin to fetch, and the package of Odin is whatever release the repository has. So `roci` builds the pinned
// release itself, once, from the source at the tag, into its own folder (`odin/<release>` beside the fetched ones) and never touches
// the Odin a person has: the build is cloned and made in `odin/<release>.build`, only `odin` and the folders it needs are kept, and
// the whole thing is moved into place when it works. It takes a few minutes (about two and a half on a fast computer) and needs git,
// gmake and LLVM, which the package of `roci` depends on. The tag's commit is checked against `ODIN_COMMIT`, since Odin's version
// is made from the date of the commit it was built from: a tarball without git would call itself by the day it was built.

// The commit the pinned release's tag points to, one line, read into the program. **Update the file with every new pin**; a test
// fails when it is not a full commit name.
ODIN_COMMIT :: #load("../ODIN_COMMIT", string)

ODIN_SOURCE_URL :: "https://github.com/odin-lang/Odin"

// Whether this system builds the pinned Odin from source when it has none.
ODIN_BUILDS_FROM_SOURCE :: ODIN_OS == .FreeBSD || ODIN_OS == .OpenBSD

// The line that installs what the build needs, as each system says it: git, gmake and LLVM (a release of it that has all of the
// targets Odin links, which on OpenBSD is the package and not the base system's own).
odin_build_install_line :: proc(system: string) -> string {
	if system == "openbsd" {
		return "pkg_add git gmake llvm%19"
	}
	return "pkg install git gmake llvm19"
}

// Whether OpenBSD's C library of this release is the one the pinned Odin's bindings do not know: from 7.8 `__sF`, which they use for
// `stdin`, `stdout` and `stderr`, is gone, and the flags of `waitid` differ. Odin's `master` has the fix (commit 5598075b1, 2026-11-17)
// and no release does yet, so the source of the pinned release is patched before it is built (`tools/odin-openbsd-8.patch`, those two
// files of that commit) until a pin carries it.
openbsd_needs_libc_patch :: proc(release: string) -> bool {
	major, minor := 0, 0
	rest := strings.trim_space(release)
	at := 0
	for at < len(rest) && rest[at] >= '0' && rest[at] <= '9' {
		major = major * 10 + int(rest[at] - '0')
		at += 1
	}
	if at == 0 || at >= len(rest) || rest[at] != '.' {
		return false
	}
	at += 1
	start := at
	for at < len(rest) && rest[at] >= '0' && rest[at] <= '9' {
		minor = minor * 10 + int(rest[at] - '0')
		at += 1
	}
	return at > start && (major > 7 || (major == 7 && minor >= 8))
}

// The patch for that, read into the program so a download needs no file beside it.
ODIN_OPENBSD_PATCH :: #load("../tools/odin-openbsd-8.patch", string)

// The commit in `ODIN_COMMIT` without its line ending.
odin_commit :: proc(text: string = ODIN_COMMIT) -> string {
	return strings.trim_space(text)
}

// Whether a text is a whole git commit name: forty hexadecimal digits.
is_commit_name :: proc(text: string) -> bool {
	if len(text) != 40 {
		return false
	}
	for c in text {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f') {
			return false
		}
	}
	return true
}

// The names `llvm-config` goes by on the systems that build Odin from source, newest release first: Odin's own script knows these
// LLVM releases, and finds the first of them itself; this is only to say whether there is one.
llvm_config_names :: proc(allocator := context.temp_allocator) -> []string {
	found := make([dynamic]string, allocator)
	for version in ([]string{"22", "21", "20", "19", "18", "17"}) {
		append(&found, strings.concatenate({"llvm-config", version}, allocator), strings.concatenate({"llvm-config-", version}, allocator))
	}
	append(&found, "llvm-config")
	return found[:]
}

// What is missing of what building Odin needs: the names of the tools (`git`, `gmake`, `llvm-config`), none when it can be built.
missing_odin_build_tools :: proc() -> []string {
	missing := make([dynamic]string, context.temp_allocator)
	for tool in ([]string{"git", "gmake", "clang"}) {
		if _, here := probe("sh", "-c", strings.concatenate({"command -v ", tool}, context.temp_allocator)); !here {
			append(&missing, tool)
		}
	}
	has_llvm := false
	for name in llvm_config_names() {
		if _, here := probe("sh", "-c", strings.concatenate({"command -v ", name}, context.temp_allocator)); here {
			has_llvm = true
			break
		}
	}
	if !has_llvm {
		append(&missing, "llvm-config")
	}
	return missing[:]
}

// What to say when the build cannot start for want of tools.
odin_build_tools_help :: proc(release: string, missing: []string, system: string = SYSTEM_NAME, allocator := context.temp_allocator) -> string {
	return fmt.aprintf("Compiling a sketch needs Odin %s, which rocinante builds once from its source, and that needs %s, which this computer lacks. Install them (as root): %s", release, strings.join(missing, ", ", context.temp_allocator), odin_build_install_line(system), allocator = allocator)
}

// Asks, where someone can answer, before the first build. `ROCI_ASSUME_YES` answers for a script.
confirm_odin_build :: proc() -> bool {
	if os.get_env("ROCI_ASSUME_YES", context.temp_allocator) != "" {
		return true
	}
	if !term.in_terminal() {
		return false
	}
	fmt.eprintfln("%s", term.err(fmt.tprintf("Compiling a sketch needs Odin %s, which this computer does not have and which has no download here. It is built once from its source (%s, a few minutes), and kept in rocinante's folder; the Odin you may have is not touched.", ODIN_VERSION, ODIN_SOURCE_URL), .Bold_Cyan))
	return ask_yes_no("Build it now?")
}

// Runs a command in a folder and keeps what it says. False, with the last of it in `err`, when it fails.
run_in :: proc(err: ^strings.Builder, what, working_dir: string, command: ..string) -> (output: string, ok: bool) {
	state, stdout, stderr, run_err := os.process_exec({command = command, working_dir = working_dir}, context.temp_allocator)
	text := strings.concatenate({string(stdout), string(stderr)}, context.temp_allocator)
	if run_err != nil || state.exit_code != 0 {
		fmt.sbprintf(err, "%s did not work.\n", what)
		lines := strings.split_lines(strings.trim_space(text), context.temp_allocator)
		for line in lines[max(len(lines) - 12, 0):] {
			fmt.sbprintf(err, "  %s\n", line)
		}
		return text, false
	}
	return text, true
}

// Builds the pinned Odin from its source tag into rocinante's folder. False, with what to do in `err`, when it cannot.
build_odin :: proc(err: ^strings.Builder) -> (folder: string, ok: bool) {
	if missing := missing_odin_build_tools(); len(missing) > 0 {
		fmt.sbprintf(err, "%s\n", odin_build_tools_help(ODIN_VERSION, missing))
		return "", false
	}
	if !confirm_odin_build() {
		fmt.sbprintf(err, "Compiling needs Odin %s. Say yes to building it, or get it yourself and set ROCI_ODIN to its folder. To build it without being asked, set ROCI_ASSUME_YES=1.\n", ODIN_VERSION)
		return "", false
	}
	destination := managed_odin_folder(ODIN_VERSION)
	work := strings.concatenate({destination, ".build"}, context.temp_allocator)
	os.remove_all(work)
	if parent_end := strings.last_index_byte(destination, '/'); parent_end > 0 {
		os.make_directory_all(destination[:parent_end])
	}
	defer os.remove_all(work)
	fmt.eprintfln("%s", term.err(fmt.tprintf("Fetching the source of Odin %s", ODIN_VERSION), .Bold_Cyan))
	if _, cloned := run_in(err, "Fetching Odin's source (git clone)", "", "git", "clone", "--quiet", "--depth", "1", "--branch", ODIN_VERSION, ODIN_SOURCE_URL, work); !cloned {
		fmt.sbprintf(err, "Check the network, or get Odin yourself and set ROCI_ODIN to its folder.\n")
		return "", false
	}
	head, have_head := run_in(err, "Reading which commit that is", work, "git", "rev-parse", "HEAD")
	if !have_head {
		return "", false
	}
	if strings.trim_space(head) != odin_commit() {
		fmt.sbprintf(err, "The source at Odin's tag %s is commit %s, and this rocinante expects %s, so I did not build it.\n", ODIN_VERSION, strings.trim_space(head), odin_commit())
		return "", false
	}
	if ODIN_OS == .OpenBSD {
		if !patch_odin_for_openbsd(work, err) {
			return "", false
		}
		// the base system's LLVM has only the host as a target, so Odin is pointed at the package's
		if config := openbsd_llvm_config(); config != "" {
			os.set_env("LLVM_CONFIG", config)
		}
	}
	fmt.eprintfln("%s", term.err(fmt.tprintf("Building Odin %s: this takes a few minutes, once", ODIN_VERSION), .Bold_Cyan))
	if _, built := run_in(err, "Building Odin", work, "gmake", "release-native"); !built {
		return "", false
	}
	if !odin_is_pinned(strings.concatenate({work, "/odin"}, context.temp_allocator)) {
		fmt.sbprintf(err, "The Odin I built does not say it is %s, so I did not use it.\n", ODIN_VERSION)
		return "", false
	}
	// only what Odin needs to compile: itself, its licence and the folders of its own library
	partial := strings.concatenate({destination, ".partial"}, context.temp_allocator)
	os.remove_all(partial)
	if make_err := os.make_directory_all(partial); make_err != nil {
		fmt.sbprintf(err, "I cannot make the folder %s for Odin: %v.\n", partial, make_err)
		return "", false
	}
	for part in ([]string{"odin", "LICENSE", "base", "core", "vendor"}) {
		if _, copied := run_in(err, "Keeping what Odin needs", "", "cp", "-R", strings.concatenate({work, "/", part}, context.temp_allocator), partial); !copied {
			os.remove_all(partial)
			return "", false
		}
	}
	os.remove_all(destination)
	if move_err := os.rename(partial, destination); move_err != nil {
		fmt.sbprintf(err, "I could not move Odin into %s: %v.\n", destination, move_err)
		os.remove_all(partial)
		return "", false
	}
	return destination, true
}

// The `llvm-config` of an LLVM package on OpenBSD, by the names the packages give it (`llvm-config-19`), newest release first; empty
// when there is none, so Odin's own script looks for one.
openbsd_llvm_config :: proc() -> string {
	for name in llvm_config_names() {
		if strings.has_prefix(name, "llvm-config-") {
			if path, here := probe("sh", "-c", strings.concatenate({"command -v ", name}, context.temp_allocator)); here {
				return path
			}
		}
	}
	return ""
}

// Makes the source of the pinned Odin work on OpenBSD 7.8 and later: applies `tools/odin-openbsd-8.patch` to the clone in `work`. A
// system before 7.8 needs nothing, and a source that has the fix already (a later pin) is left as it is.
patch_odin_for_openbsd :: proc(work: string, err: ^strings.Builder) -> bool {
	release, have_release := probe("uname", "-r")
	if !have_release || !openbsd_needs_libc_patch(release) {
		return true
	}
	file := strings.concatenate({work, "/openbsd-8.patch"}, context.temp_allocator)
	if os.write_entire_file(file, transmute([]byte)string(ODIN_OPENBSD_PATCH)) != nil {
		fmt.sbprintf(err, "I cannot write the patch for Odin into %s.\n", work)
		return false
	}
	if _, already := run_in(&strings.Builder{}, "Checking whether Odin has the OpenBSD fix", work, "git", "apply", "--reverse", "--check", "openbsd-8.patch"); already {
		return true
	}
	if _, applied := run_in(err, "Making Odin's source work on this OpenBSD", work, "git", "apply", "openbsd-8.patch"); !applied {
		return false
	}
	return true
}
