// SPDX-License-Identifier: 0BSD
package main

import "../roci/codegen"
import "../roci/lang"
import "core:os"
import "core:strings"
import "core:testing"

@(test)
test_a_problem_names_the_file_it_is_in_and_the_line_in_that_file :: proc(t: ^testing.T) {
	files := []lang.File_Text{
		{name = "look.roci", text = "a = 1\nb = 2\nc = 3\n"},
		{name = "sketch.roci", text = "x = 1\ny = 2\n"},
	}
	src := lang.join_sources(files, context.temp_allocator)
	in_look := strings.index(src.text, "c = 3")
	in_sketch := strings.index(src.text, "y = 2")
	problems := []codegen.Problem{
		{span = lang.Span{start = in_look, end = in_look + 1}, what = "one thing"},
		{span = lang.Span{start = in_sketch, end = in_sketch + 1}, what = "another"},
	}
	out := strings.builder_make(context.temp_allocator)
	say_problems(problems, src, &out)
	said := strings.to_string(out)
	testing.expect(t, strings.contains(said, "look.roci, line 3, column 1: one thing"), said)
	testing.expect(t, strings.contains(said, "sketch.roci, line 2, column 1: another"), said)
}

@(test)
test_a_problem_of_a_sketch_of_one_file_names_only_the_line :: proc(t: ^testing.T) {
	src := lang.make_source("sketch.roci", "x = 1\ny = 2\n", 0, context.temp_allocator)
	at := strings.index(src.text, "y")
	out := strings.builder_make(context.temp_allocator)
	say_problems([]codegen.Problem{{span = lang.Span{start = at, end = at + 1}, what = "it"}}, src, &out)
	testing.expect(t, strings.contains(strings.to_string(out), "  line 2, column 1: it"), strings.to_string(out))
}

@(test)
test_a_compiler_that_fails_without_a_word_is_explained :: proc(t: ^testing.T) {
	// ended by the system: the kill of the out-of-memory killer, as a signal or as a shell gives it
	killed := compiler_silent(os.Process_State{exited = true, exit_code = 9}, nil)
	testing.expect(t, strings.contains(killed, "ran out of memory"), killed)
	testing.expect(t, strings.contains(compiler_silent(os.Process_State{exited = true, exit_code = 137}, nil), "ran out of memory"))
	// not started at all
	missing := compiler_silent(os.Process_State{}, os.General_Error.Not_Exist)
	testing.expect(t, strings.contains(missing, "could not be started") && strings.contains(missing, "roci doctor"), missing)
	// any other silent failure gives its code
	testing.expect_value(t, compiler_silent(os.Process_State{exited = true, exit_code = 3}, nil), "The compiler stopped with code 3 and said nothing.\n")
}

@(test)
test_the_source_is_found_above_a_folder_named_with_backslashes_or_slashes :: proc(t: ^testing.T) {
	cwd, _ := os.get_working_directory(context.temp_allocator)
	cwd, _ = strings.replace_all(cwd, "\\", "/", context.temp_allocator)
	root := strings.concatenate({cwd, "/output/tests/source-above"}, context.temp_allocator)
	os.remove_all(root)
	defer os.remove_all(root)
	testing.expect(t, os.make_directory_all(strings.concatenate({root, "/roci"}, context.temp_allocator)) == nil)
	testing.expect(t, os.make_directory_all(strings.concatenate({root, "/output/bin"}, context.temp_allocator)) == nil)
	testing.expect(t, os.write_entire_file(strings.concatenate({root, "/ODIN_VERSION"}, context.temp_allocator), transmute([]u8)string("dev-2026-11\n")) == nil)

	found, ok := source_above(strings.concatenate({root, "/output/bin"}, context.temp_allocator))
	testing.expect(t, ok)
	testing.expect_value(t, found, root)

	backslashed, _ := strings.replace_all(strings.concatenate({root, "/output/bin/"}, context.temp_allocator), "/", "\\", context.temp_allocator)
	found, ok = source_above(backslashed)
	testing.expect(t, ok, "a Windows folder, with backslashes, is walked up too")
	testing.expect_value(t, found, root)

	found, ok = source_above("/no/such/folder")
	testing.expect(t, !ok, "a folder with no source above it")

	// a release download: roci in bin, the source in share/rocinante
	kit := strings.concatenate({root, "/kit"}, context.temp_allocator)
	share := strings.concatenate({kit, "/share/rocinante"}, context.temp_allocator)
	testing.expect(t, os.make_directory_all(strings.concatenate({kit, "/bin"}, context.temp_allocator)) == nil)
	testing.expect(t, os.make_directory_all(strings.concatenate({share, "/roci"}, context.temp_allocator)) == nil)
	testing.expect(t, os.write_entire_file(strings.concatenate({share, "/ODIN_VERSION"}, context.temp_allocator), transmute([]u8)string("dev-2026-11\n")) == nil)
	found, ok = source_above(strings.concatenate({kit, "/bin"}, context.temp_allocator))
	testing.expect(t, ok, "the source of a release download is found from its bin folder")
	testing.expect_value(t, found, share)
}

@(test)
test_windows_says_why_it_could_not_start_a_program :: proc(t: ^testing.T) {
	testing.expect(t, strings.contains(windows_start_failure(-1073741515), "SDL3.dll"), "the code as a negative number")
	testing.expect(t, strings.contains(windows_start_failure(0xC0000135), "SDL3.dll"), "and as a positive one")
	testing.expect(t, strings.contains(windows_start_failure(0xC000007B), "wrong kind"))
	testing.expect_value(t, windows_start_failure(0), "")
	testing.expect_value(t, windows_start_failure(1), "")
	testing.expect_value(t, windows_start_failure(5), "")
}

@(test)
test_a_download_links_with_its_own_libraries_and_a_checkout_does_not :: proc(t: ^testing.T) {
	cwd, _ := os.get_working_directory(context.temp_allocator)
	cwd, _ = strings.replace_all(cwd, "\\", "/", context.temp_allocator)
	checkout := strings.concatenate({cwd, "/output/tests/kit-checkout"}, context.temp_allocator)
	kit := strings.concatenate({cwd, "/output/tests/kit-flags/share/rocinante"}, context.temp_allocator)
	os.remove_all(strings.concatenate({cwd, "/output/tests/kit-flags"}, context.temp_allocator))
	defer os.remove_all(strings.concatenate({cwd, "/output/tests/kit-flags"}, context.temp_allocator))
	testing.expect(t, os.make_directory_all(strings.concatenate({kit, "/.cache/package/macos/lib"}, context.temp_allocator)) == nil)
	testing.expect_value(t, kit_library_folder(checkout), "")
	extra := []string{"-minimum-os-version:12.0", "-extra-linker-flags:-Wl,-rpath,@executable_path/../Frameworks"}
	same := kit_link_flags(checkout, extra)
	testing.expect_value(t, len(same), 2)
	testing.expect_value(t, same[1], extra[1])
	when ODIN_OS == .Darwin {
		libs := strings.concatenate({kit, "/.cache/package/macos/lib"}, context.temp_allocator)
		testing.expect_value(t, kit_library_folder(kit), libs)
		joined := kit_link_flags(kit, extra)
		testing.expect_value(t, len(joined), 2)
		testing.expect(t, strings.has_prefix(joined[1], "-extra-linker-flags:-Wl,-rpath,@executable_path/../Frameworks -L"), joined[1])
		testing.expect(t, strings.has_suffix(joined[1], strings.concatenate({"-Wl,-rpath,", libs}, context.temp_allocator)), joined[1])
		added := kit_link_flags(kit, nil)
		testing.expect_value(t, len(added), 1)
		testing.expect(t, strings.has_prefix(added[0], "-extra-linker-flags:-L"))
	}
}
