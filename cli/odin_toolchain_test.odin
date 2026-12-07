// SPDX-License-Identifier: 0BSD
package main

import "core:os"
import "core:strings"
import "core:testing"

@(test)
test_odins_archive_is_named_by_release_system_and_processor :: proc(t: ^testing.T) {
	name, ok := odin_archive_name("dev-2026-11", "macos", "arm64")
	testing.expect(t, ok)
	testing.expect_value(t, name, "odin-macos-arm64-dev-2026-11.tar.gz")
	name, ok = odin_archive_name("dev-2026-11", "linux", "amd64")
	testing.expect_value(t, name, "odin-linux-amd64-dev-2026-11.tar.gz")
	name, ok = odin_archive_name("dev-2026-11", "linux", "arm64")
	testing.expect_value(t, name, "odin-linux-arm64-dev-2026-11.tar.gz")
	name, ok = odin_archive_name("dev-2026-11", "windows", "amd64")
	testing.expect_value(t, name, "odin-windows-amd64-dev-2026-11.zip")
	for pair in ([][2]string{{"freebsd", "amd64"}, {"openbsd", "amd64"}, {"macos", "amd64"}, {"windows", "arm64"}, {"linux", "other"}}) {
		_, ok = odin_archive_name("dev-2026-11", pair[0], pair[1])
		testing.expectf(t, !ok, "Odin publishes no archive for %s %s", pair[0], pair[1])
	}
}

@(test)
test_the_checksums_of_this_release_cover_every_archive_it_can_fetch :: proc(t: ^testing.T) {
	for pair in ([][2]string{{"macos", "arm64"}, {"linux", "amd64"}, {"linux", "arm64"}, {"windows", "amd64"}}) {
		name, _ := odin_archive_name(ODIN_VERSION, pair[0], pair[1])
		sum, found := odin_checksum_for(ODIN_CHECKSUMS, name)
		testing.expectf(t, found && len(sum) == 64, "ODIN_SHA256 has a checksum for %s", name)
	}
	for line in strings.split_lines(strings.trim_space(ODIN_CHECKSUMS), context.temp_allocator) {
		testing.expectf(t, strings.contains(line, ODIN_VERSION), "%s is an archive of the pinned release", line)
	}
}

@(test)
test_a_checksum_is_looked_up_by_the_archives_exact_name :: proc(t: ^testing.T) {
	text := "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  odin-a.tar.gz\nbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb  odin-a.tar.gz.sig\nshort  odin-c.tar.gz\n"
	sum, found := odin_checksum_for(text, "odin-a.tar.gz")
	testing.expect(t, found)
	testing.expect_value(t, sum[:4], "aaaa")
	_, found = odin_checksum_for(text, "odin-a")
	testing.expect(t, !found, "a part of a name is not the name")
	_, found = odin_checksum_for(text, "odin-c.tar.gz")
	testing.expect(t, !found, "a line whose checksum is not 64 characters is not one")
	_, found = odin_checksum_for("", "odin-a.tar.gz")
	testing.expect(t, !found)
}

@(test)
test_sha256_of_a_file_is_the_known_one :: proc(t: ^testing.T) {
	root := scratch_folder("sha256")
	defer os.remove_all(root)
	path := strings.concatenate({root, "/abc"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(path, transmute([]u8)string("abc")) == nil)
	sum, ok := sha256_of_file(path)
	testing.expect(t, ok)
	testing.expect_value(t, sum, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
	empty := strings.concatenate({root, "/empty"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(empty, nil) == nil)
	sum, ok = sha256_of_file(empty)
	testing.expect_value(t, sum, "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
	_, ok = sha256_of_file(strings.concatenate({root, "/none"}, context.temp_allocator))
	testing.expect(t, !ok, "a file that is not there has no checksum")
}

@(test)
test_the_data_folder_is_the_one_named_by_roci_data_when_there_is_one :: proc(t: ^testing.T) {
	// the environment is the process's, shared with the tests running beside this one: only read it
	if os.get_env("ROCI_DATA", context.temp_allocator) == "" {
		testing.expect(t, strings.has_suffix(data_folder(), "rocinante"))
	}
	testing.expect(t, strings.has_suffix(managed_odin_folder("dev-x"), "odin/dev-x"))
}

@(test)
test_an_unpacked_odin_is_found_at_the_top_or_one_folder_down :: proc(t: ^testing.T) {
	root := scratch_folder("odin-inside")
	defer os.remove_all(root)
	top := strings.concatenate({root, "/top"}, context.temp_allocator)
	nested := strings.concatenate({root, "/nested/odin-1"}, context.temp_allocator)
	empty := strings.concatenate({root, "/empty"}, context.temp_allocator)
	for folder in ([]string{top, nested, empty}) {
		testing.expect(t, os.make_directory_all(folder) == nil)
	}
	testing.expect(t, os.write_entire_file(odin_executable(top), nil) == nil)
	testing.expect(t, os.write_entire_file(odin_executable(nested), nil) == nil)
	found, ok := odin_folder_inside(top)
	testing.expect(t, ok)
	testing.expect_value(t, found, top)
	found, ok = odin_folder_inside(strings.concatenate({root, "/nested"}, context.temp_allocator))
	testing.expect(t, ok)
	testing.expect_value(t, found, nested)
	_, ok = odin_folder_inside(empty)
	testing.expect(t, !ok, "a folder with no odin in it")
	_, ok = odin_folder_inside(strings.concatenate({root, "/missing"}, context.temp_allocator))
	testing.expect(t, !ok, "a folder that is not there")
}

@(test)
test_unpacking_moves_the_folder_that_holds_odin_into_place_and_leaves_nothing_half_done :: proc(t: ^testing.T) {
	root := scratch_folder("odin-unpack")
	defer os.remove_all(root)
	pack := strings.concatenate({root, "/pack/odin-test"}, context.temp_allocator)
	testing.expect(t, os.make_directory_all(pack) == nil)
	testing.expect(t, os.write_entire_file(odin_executable(pack), transmute([]u8)string("#!/bin/sh\n")) == nil)
	archive := strings.concatenate({root, "/odin.tar.gz"}, context.temp_allocator)
	state, _, _, err := os.process_exec({command = {"tar", "-czf", archive, "-C", strings.concatenate({root, "/pack"}, context.temp_allocator), "odin-test"}}, context.temp_allocator)
	testing.expect(t, err == nil && state.exit_code == 0, "the test archive is made")
	b := strings.builder_make(context.temp_allocator)
	destination := strings.concatenate({root, "/data/odin/dev-test"}, context.temp_allocator)
	testing.expect(t, unpack_odin(archive, destination, &b), strings.to_string(b))
	testing.expect(t, os.exists(odin_executable(destination)), "odin is where it is looked for")
	testing.expect(t, !os.exists(strings.concatenate({destination, ".partial"}, context.temp_allocator)), "no half-made folder is left")

	// an archive with no odin in it is refused and leaves no destination
	other := strings.concatenate({root, "/other.tar.gz"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(strings.concatenate({root, "/pack/readme"}, context.temp_allocator), transmute([]u8)string("hi")) == nil)
	state, _, _, err = os.process_exec({command = {"tar", "-czf", other, "-C", strings.concatenate({root, "/pack"}, context.temp_allocator), "readme"}}, context.temp_allocator)
	nothing := strings.concatenate({root, "/data/odin/nothing"}, context.temp_allocator)
	b2 := strings.builder_make(context.temp_allocator)
	testing.expect(t, !unpack_odin(other, nothing, &b2))
	testing.expect(t, strings.contains(strings.to_string(b2), "no `odin`"))
	testing.expect(t, !os.exists(nothing))

	// something that is not an archive at all
	b3 := strings.builder_make(context.temp_allocator)
	testing.expect(t, !unpack_odin(strings.concatenate({root, "/pack/readme"}, context.temp_allocator), nothing, &b3))
	testing.expect(t, strings.contains(strings.to_string(b3), "could not unpack"))
}

@(test)
test_an_archive_that_is_not_the_one_expected_is_refused_before_it_is_unpacked :: proc(t: ^testing.T) {
	root := scratch_folder("odin-wrong")
	defer os.remove_all(root)
	path := strings.concatenate({root, "/odin.tar.gz"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(path, transmute([]u8)string("not odin")) == nil)
	b := strings.builder_make(context.temp_allocator)
	// the name check comes first; where Odin has no archive for this computer the refusal is the earlier one
	_, ok := install_odin(path, &b)
	testing.expect(t, !ok)
	text := strings.to_string(b)
	testing.expect(t, strings.contains(text, "not the archive I expected") || strings.contains(text, "publishes no download"), text)
	testing.expect(t, !os.exists(managed_odin_folder(ODIN_VERSION)) || os.exists(odin_executable(managed_odin_folder(ODIN_VERSION))), "nothing half-made was left in rocinante's folder")
}

@(private = "file")
scratch_folder :: proc(name: string) -> string {
	cwd, _ := os.get_working_directory(context.temp_allocator)
	cwd, _ = strings.replace_all(cwd, "\\", "/", context.temp_allocator)
	root := strings.concatenate({cwd, "/output/tests/", name}, context.temp_allocator)
	os.remove_all(root)
	os.make_directory_all(root)
	return root
}

@(test)
test_a_package_managers_folder_is_used_when_its_odin_is_the_pinned_release :: proc(t: ^testing.T) {
	root := scratch_folder("odin-known")
	defer os.remove_all(root)
	folder := strings.concatenate({root, "/bin"}, context.temp_allocator)
	testing.expect(t, os.make_directory_all(folder) == nil)
	_, found := find_known_odin({folder})
	testing.expect(t, !found, "no odin in the folder")
	// a stand-in that says it is the pinned release, and one that says it is another
	when ODIN_OS != .Windows {
		script := strings.concatenate({"#!/bin/sh\necho \"odin version ", ODIN_VERSION, ":abc\"\n"}, context.temp_allocator)
		testing.expect(t, os.write_entire_file(odin_executable(folder), transmute([]u8)script) == nil)
		testing.expect(t, os.chmod(odin_executable(folder), {.Read_User, .Write_User, .Execute_User}) == nil)
		got, ok := find_known_odin({strings.concatenate({root, "/missing"}, context.temp_allocator), folder})
		testing.expect(t, ok, "the first folder that has the pinned release is the one used")
		testing.expect_value(t, got, folder)
		other := strings.concatenate({root, "/other"}, context.temp_allocator)
		testing.expect(t, os.make_directory_all(other) == nil)
		testing.expect(t, os.write_entire_file(odin_executable(other), transmute([]u8)string("#!/bin/sh\necho \"odin version dev-2020-01\"\n")) == nil)
		testing.expect(t, os.chmod(odin_executable(other), {.Read_User, .Write_User, .Execute_User}) == nil)
		_, ok = find_known_odin({other})
		testing.expect(t, !ok, "another release is not used")
	}
	testing.expect(t, len(known_odin_folders()) > 0 || ODIN_OS == .Windows)
	when ODIN_OS == .Darwin {
		testing.expect_value(t, known_odin_folders()[0], "/opt/homebrew/bin")
	}
}

@(test)
test_the_words_about_odin_say_what_is_installed_before_what_to_install :: proc(t: ^testing.T) {
	none := odin_help("freebsd", "dev-2026-11", "")
	testing.expect(t, strings.has_prefix(none, "Odin publishes no download for this computer. "), none)
	testing.expect(t, strings.contains(none, "pkg install git gmake llvm19") && !strings.contains(none, "pinned to"), none)
	older := odin_help("freebsd", "dev-2026-11", "dev-2026-10")
	testing.expect(t, strings.contains(older, "The Odin on the PATH is dev-2026-10, and this rocinante is pinned to dev-2026-11"), older)
	testing.expect(t, strings.contains(older, "ROCI_ODIN") && strings.contains(older, "built once from its source"), older)
	openbsd := odin_help("openbsd", "dev-2026-11", "")
	testing.expect(t, strings.contains(openbsd, "built once from its source") && strings.contains(openbsd, "pkg_add git gmake llvm%19") && !strings.contains(openbsd, "pkg install"), openbsd)
	other := odin_help("somewhere", "dev-2026-11", "dev-2026-09")
	testing.expect(t, strings.contains(other, "your system's packages") && strings.contains(other, "dev-2026-09"), other)
}

@(test)
test_the_pinned_commit_is_a_whole_commit_name :: proc(t: ^testing.T) {
	testing.expect(t, is_commit_name(odin_commit()), odin_commit())
	testing.expect(t, is_commit_name("e28f5d1ff420ce2cfd7f1f5a9a91f8b37956445e"))
	for bad in ([]string{"", "e28f5d1", "E28F5D1FF420CE2CFD7F1F5A9A91F8B37956445E", "e28f5d1ff420ce2cfd7f1f5a9a91f8b37956445g", "e28f5d1ff420ce2cfd7f1f5a9a91f8b37956445e0"}) {
		testing.expectf(t, !is_commit_name(bad), "%q is not a commit name", bad)
	}
	testing.expect_value(t, odin_commit("abc\n"), "abc")
}

@(test)
test_llvm_config_is_looked_for_by_every_name_odins_script_knows :: proc(t: ^testing.T) {
	names := llvm_config_names()
	testing.expect_value(t, names[0], "llvm-config22") // newest first, as FreeBSD names it, then as Linux and OpenBSD do
	testing.expect_value(t, names[1], "llvm-config-22")
	testing.expect_value(t, names[len(names) - 1], "llvm-config")
	testing.expect_value(t, len(names), 6 * 2 + 1)
}

@(test)
test_the_words_about_missing_build_tools_name_them_and_the_packages :: proc(t: ^testing.T) {
	text := odin_build_tools_help("dev-2026-11", {"git", "llvm-config"}, "freebsd")
	testing.expect(t, strings.contains(text, "Odin dev-2026-11") && strings.contains(text, "needs git, llvm-config"), text)
	testing.expect(t, strings.has_suffix(text, "pkg install git gmake llvm19"), text)
	testing.expect(t, strings.has_suffix(odin_build_tools_help("dev-2026-11", {"gmake"}, "openbsd"), "pkg_add git gmake llvm%19"))
}


@(test)
test_the_install_line_for_the_build_tools_is_the_systems_own :: proc(t: ^testing.T) {
	testing.expect_value(t, odin_build_install_line("freebsd"), "pkg install git gmake llvm19")
	testing.expect_value(t, odin_build_install_line("openbsd"), "pkg_add git gmake llvm%19")
	testing.expect_value(t, odin_build_install_line("linux"), "pkg install git gmake llvm19")
}

@(test)
test_a_version_gets_a_v_unless_it_is_a_word :: proc(t: ^testing.T) {
	testing.expect_value(t, v_prefixed("2026.1.0-alpha"), "v2026.1.0-alpha")
	testing.expect_value(t, v_prefixed("dev"), "dev")
	testing.expect_value(t, v_prefixed(""), "")
}

@(test)
test_the_version_is_the_one_in_the_version_file_marked_dev_unless_the_build_was_told :: proc(t: ^testing.T) {
	if CONFIGURED_VERSION == "" {
		testing.expect(t, strings.has_suffix(version_text(), " dev"), version_text())
		testing.expect(t, strings.has_prefix(version_text(), "v2026."), version_text())
	} else {
		testing.expect_value(t, version_text(), v_prefixed(CONFIGURED_VERSION))
	}
}

@(test)
test_the_version_line_does_not_go_before_json :: proc(t: ^testing.T) {
	testing.expect(t, shows_version_line({"check", "sketch.roci"}))
	testing.expect(t, shows_version_line({"run", "--errors", "text"}))
	testing.expect(t, !shows_version_line({"check", "--errors", "json", "sketch.roci"}))
	testing.expect(t, shows_version_line({"check", "--errors"}))
	testing.expect_value(t, version_line(false), strings.concatenate({"rocinante version ", version_text()}, context.temp_allocator))
}

@(test)
test_the_appimage_runtime_is_kept_in_the_data_folder_and_not_where_rocinante_is_installed :: proc(t: ^testing.T) {
	testing.expect_value(t, appimage_cache_folder(), strings.concatenate({data_folder(), "/appimage"}, context.temp_allocator))
}

@(test)
test_a_clone_keeps_the_phones_builds_beside_the_source_and_an_install_in_the_home_folder :: proc(t: ^testing.T) {
	root := scratch_folder("phone-cache")
	defer os.remove_all(root)
	cache, wanted := phone_cache_assignment(root)
	testing.expect(t, wanted, "a folder with no .git is an install")
	testing.expect_value(t, cache, strings.concatenate({"ROCI_CACHE=", build_cache_folder()}, context.temp_allocator))
	testing.expect(t, os.make_directory_all(strings.concatenate({root, "/.git"}, context.temp_allocator)) == nil)
	_, wanted = phone_cache_assignment(root)
	testing.expect(t, !wanted, "a clone keeps them where they were")
}

@(test)
test_the_build_cache_of_an_install_has_no_space_in_its_path :: proc(t: ^testing.T) {
	// the scripts that build the libraries are handed it in lists of words (a Mac's `Application Support` broke the phones' libraries)
	folder := build_cache_folder()
	home := os.get_env("HOME", context.temp_allocator)
	if !strings.contains(home, " ") && os.get_env("ROCI_DATA", context.temp_allocator) == "" {
		testing.expectf(t, !strings.contains(folder, " "), "the cache folder %q has a space in it", folder)
	}
	testing.expect(t, strings.has_suffix(folder, "rocinante") || strings.has_suffix(folder, "/cache"))
}
