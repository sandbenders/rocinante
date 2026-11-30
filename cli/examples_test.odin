// SPDX-License-Identifier: 0BSD
package main

import "core:os"
import "core:strings"
import "core:testing"

@(private = "file")
scratch :: proc(name: string) -> string {
	cwd, _ := os.get_working_directory(context.temp_allocator)
	cwd, _ = strings.replace_all(cwd, "\\", "/", context.temp_allocator)
	root := strings.concatenate({cwd, "/output/tests/", name}, context.temp_allocator)
	os.remove_all(root)
	os.make_directory_all(root)
	return root
}

@(private = "file")
write :: proc(path, text: string) {
	slash := strings.last_index_byte(path, '/')
	os.make_directory_all(path[:slash])
	_ = os.write_entire_file(path, transmute([]u8)text)
}

@(test)
test_examples_are_copied_with_their_assets_and_what_belongs_to_a_run_is_left_out :: proc(t: ^testing.T) {
	root := scratch("examples-copy")
	defer os.remove_all(root)
	from := strings.concatenate({root, "/from"}, context.temp_allocator)
	to := strings.concatenate({root, "/home/rocinante/examples"}, context.temp_allocator)
	write(strings.concatenate({from, "/circle/sketch.roci"}, context.temp_allocator), "circle at 1 1 radius 1\n")
	write(strings.concatenate({from, "/bricks/assets/sounds/hit.wav"}, context.temp_allocator), "RIFF")
	write(strings.concatenate({from, "/circle/vault.key"}, context.temp_allocator), "secret")
	write(strings.concatenate({from, "/circle/memory.toml"}, context.temp_allocator), "a = 1")
	write(strings.concatenate({from, "/circle/artifacts/x/build.log"}, context.temp_allocator), "log")
	write(strings.concatenate({from, "/.DS_Store"}, context.temp_allocator), "x")
	result: Examples_Result
	b := strings.builder_make(context.temp_allocator)
	testing.expect(t, copy_examples(from, to, &result, &b), strings.to_string(b))
	testing.expect_value(t, result, Examples_Result{copied = 2})
	testing.expect(t, os.exists(strings.concatenate({to, "/circle/sketch.roci"}, context.temp_allocator)))
	testing.expect(t, os.exists(strings.concatenate({to, "/bricks/assets/sounds/hit.wav"}, context.temp_allocator)))
	for left_out in ([]string{"/circle/vault.key", "/circle/memory.toml", "/circle/artifacts", "/.DS_Store"}) {
		testing.expectf(t, !os.exists(strings.concatenate({to, left_out}, context.temp_allocator)), "%s is not copied", left_out)
	}
}

@(test)
test_copying_again_never_writes_over_a_file_the_person_changed :: proc(t: ^testing.T) {
	root := scratch("examples-again")
	defer os.remove_all(root)
	from := strings.concatenate({root, "/from"}, context.temp_allocator)
	to := strings.concatenate({root, "/to"}, context.temp_allocator)
	write(strings.concatenate({from, "/a/sketch.roci"}, context.temp_allocator), "one\n")
	write(strings.concatenate({from, "/b/sketch.roci"}, context.temp_allocator), "two\n")
	first: Examples_Result
	b := strings.builder_make(context.temp_allocator)
	testing.expect(t, copy_examples(from, to, &first, &b))
	testing.expect_value(t, first, Examples_Result{copied = 2})
	mine := strings.concatenate({to, "/a/sketch.roci"}, context.temp_allocator)
	write(mine, "my own version\n")
	write(strings.concatenate({from, "/c/sketch.roci"}, context.temp_allocator), "three\n")
	second: Examples_Result
	testing.expect(t, copy_examples(from, to, &second, &b))
	testing.expect_value(t, second, Examples_Result{copied = 1, same = 1, kept = 1})
	data, _ := os.read_entire_file(mine, context.temp_allocator)
	testing.expect_value(t, string(data), "my own version\n")
}

@(test)
test_a_folder_that_is_not_there_is_said_not_made_up :: proc(t: ^testing.T) {
	root := scratch("examples-missing")
	defer os.remove_all(root)
	result: Examples_Result
	b := strings.builder_make(context.temp_allocator)
	testing.expect(t, !copy_examples(strings.concatenate({root, "/none"}, context.temp_allocator), strings.concatenate({root, "/to"}, context.temp_allocator), &result, &b))
	testing.expect(t, strings.contains(strings.to_string(b), "cannot read"))
	// a place that cannot be made: a file stands where the folder should be
	write(strings.concatenate({root, "/file"}, context.temp_allocator), "x")
	b2 := strings.builder_make(context.temp_allocator)
	testing.expect(t, !copy_examples(root, strings.concatenate({root, "/file/inside"}, context.temp_allocator), &result, &b2))
	testing.expect(t, strings.contains(strings.to_string(b2), "cannot make"))
}

@(test)
test_the_default_folder_is_rocinante_examples_in_the_home_folder_and_too_many_words_are_refused :: proc(t: ^testing.T) {
	testing.expect(t, strings.has_suffix(default_examples_folder(), "/rocinante/examples"))
	testing.expect(t, !strings.contains(default_examples_folder(), "\\"), "written with slashes, on Windows too")
	out, err := strings.builder_make(context.temp_allocator), strings.builder_make(context.temp_allocator)
	testing.expect_value(t, run_examples({"a", "b"}, &out, &err), 2)
	testing.expect(t, strings.contains(strings.to_string(err), "at most one folder"))
	for name in ([]string{"vault.key", "artifacts", ".git"}) {
		testing.expect(t, examples_skip(name))
	}
	testing.expect(t, !examples_skip("sketch.roci"))
}
