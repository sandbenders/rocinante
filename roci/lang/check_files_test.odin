// SPDX-License-Identifier: 0BSD
//
// Whole sketches that must check cleanly, with what each name is expected to be:
// `tests/check/<name>.roci` with `<name>.types`, and every example written in the
// language, `examples/<name>/sketch.roci` with `sketch.types` beside it. They check
// against the real registry, so a verb that is removed or changed breaks them, and
// an example cannot rot. `ROCI_UPDATE_ERRORS=1` writes the `.types` files again.
package lang

import "../registry"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"

// A walker's full path with `/` between its parts, as these tests split it. Windows
// gives full paths with backslashes, and a split on `/` then panicked, which hung the
// test runner; elsewhere a backslash is part of a name and stays.
slashed :: proc(path: string) -> string {
	when ODIN_OS == .Windows {
		forward, _ := strings.replace_all(path, "\\", "/", context.temp_allocator)
		return forward
	} else {
		return path
	}
}

@(test)
test_a_walkers_path_is_split_on_slashes_everywhere :: proc(t: ^testing.T) {
	testing.expect_value(t, slashed("examples/text/sketch.roci"), "examples/text/sketch.roci")
	when ODIN_OS == .Windows {
		testing.expect_value(t, slashed("C:\\me\\examples\\text\\sketch.roci"), "C:/me/examples/text/sketch.roci")
	} else {
		testing.expect_value(t, slashed("/me/a\\b.roci"), "/me/a\\b.roci")
	}
}

// Checks every sketch under `root` (only files called sketch.roci when `only_sketch`),
// and compares what each name is with the `.types` file beside it. Gives how many.
@(private = "file")
check_corpus :: proc(t: ^testing.T, root: string, only_sketch: bool) -> int {
	update := os.get_env("ROCI_UPDATE_ERRORS", context.temp_allocator) != ""
	w: os.Walker
	os.walker_init(&w, root)
	defer os.walker_destroy(&w)
	count := 0
	for fi in os.walker_walk(&w) {
		if fi.type == .Directory || !strings.has_suffix(fi.name, ".roci") || (only_sketch && fi.name != "sketch.roci") {
			continue
		}
		count += 1
		base := strings.clone(strings.trim_suffix(slashed(fi.fullpath), ".roci"), context.temp_allocator) // the walker reuses its buffer
		data, err := os.read_entire_file(fmt.tprintf("%s.roci", base), context.temp_allocator)
		if !testing.expectf(t, err == nil, "cannot read %s.roci", base) {
			continue
		}
		src := make_source("sketch.roci", string(data), 0, context.temp_allocator)
		if only_sketch {
			// An example is the program of its whole folder, the way `roci run` reads it.
			src = program_source(t, base, string(data))
		}
		if only_sketch {
			use_folder_for_data(base[:strings.last_index_byte(base, '/')] if strings.contains_rune(base, '/') else ".")
		}
		checked := check(src, registry.ALL_VERBS, nil, context.temp_allocator)
		set_data_reader(nil)
		testing.expectf(t, len(checked.diagnostics) == 0, "%s.roci should check cleanly:\n%s", base, render_all(src, checked.diagnostics, context.temp_allocator))
		got := describe_names(checked, context.temp_allocator)
		path := fmt.tprintf("%s.types", base)
		if update {
			testing.expectf(t, os.write_entire_file(path, transmute([]byte)got) == nil, "cannot write %s", path)
			continue
		}
		want, want_err := os.read_entire_file(path, context.temp_allocator)
		if !testing.expectf(t, want_err == nil, "%s is missing: run with ROCI_UPDATE_ERRORS=1", path) {
			continue
		}
		testing.expectf(t, string(want) == got, "%s differs.\n--- expected\n%s\n--- got\n%s", path, string(want), got)
	}
	return count
}

@(test)
test_the_sketches_in_tests_check_check_cleanly_and_have_the_expected_types :: proc(t: ^testing.T) {
	testing.expect(t, check_corpus(t, "tests/check", false) > 0, "no sketches found: tests run from the repository root")
}

@(test)
test_the_examples_written_in_the_language_check_cleanly :: proc(t: ^testing.T) {
	// circle, two_windows and garden: the Phase 1 demos, now in the language.
	testing.expect(t, check_corpus(t, "examples", true) >= 3, "the examples written in the language are missing")
}

// The source of the program a `sketch.roci` stands for: the .roci files beside it, in
// joining order, with the sketch last.
@(private = "file")
program_source :: proc(t: ^testing.T, base: string, sketch_text: string) -> Source {
	folder := base[:strings.last_index_byte(base, '/')]
	files := make([dynamic]File_Text, context.temp_allocator)
	handle, open_err := os.open(folder)
	if !testing.expectf(t, open_err == nil, "cannot open %s", folder) {
		return make_source("sketch.roci", sketch_text, 0, context.temp_allocator)
	}
	defer os.close(handle)
	entries, _ := os.read_dir(handle, -1, context.temp_allocator)
	for entry in entries {
		if !strings.has_suffix(entry.name, ".roci") {
			continue
		}
		text := sketch_text
		if entry.name != "sketch.roci" {
			data, _ := os.read_entire_file(fmt.tprintf("%s/%s", folder, entry.name), context.temp_allocator)
			text = string(data)
		}
		append(&files, File_Text{name = strings.clone(entry.name, context.temp_allocator), text = text})
	}
	// The libraries in its libs folder, each file belonging to the folder it is in.
	w: os.Walker
	os.walker_init(&w, fmt.tprintf("%s/libs", folder))
	defer os.walker_destroy(&w)
	for fi in os.walker_walk(&w) {
		if fi.type == .Directory || !strings.has_suffix(fi.name, ".roci") {
			continue
		}
		data, _ := os.read_entire_file(slashed(fi.fullpath), context.temp_allocator)
		after := slashed(fi.fullpath)[strings.index(slashed(fi.fullpath), "/libs/") + len("/libs/"):]
		append(&files, File_Text{name = strings.clone(fmt.tprintf("libs/%s", after), context.temp_allocator), library = strings.clone(after[:strings.index_byte(after, '/')], context.temp_allocator), text = string(data)})
	}
	// The files of other places that a `use "../look.roci"` names, read from the folder, each once.
	for i := 0; i < len(files); i += 1 {
		for path in file_uses_in(files[i].name, files[i].text, context.temp_allocator) {
			known := false
			for f in files {
				known ||= use_file_path("", f.name, context.temp_allocator) == path
			}
			if known {
				continue
			}
			data, read_err := os.read_entire_file(fmt.tprintf("%s/%s", folder, path), context.temp_allocator)
			if read_err == nil {
				append(&files, File_Text{name = strings.clone(path, context.temp_allocator), text = string(data)})
			}
		}
	}
	order_files(files[:])
	return join_sources(files[:], context.temp_allocator)
}

// The newcomer test's reading sketches: group A sees each with one thing per
// argument, group B the same sketch in bare Logo nesting. A must check without an
// error and be in the house style, and B must be A with every round bracket taken
// out, so the two groups always read the same programs.
@(test)
test_the_newcomer_reading_sketches_are_the_same_in_both_styles :: proc(t: ^testing.T) {
	dir, err := os.open("tests/newcomer/reading/A")
	if !testing.expect(t, err == nil, "tests run from the repository root") {
		return
	}
	defer os.close(dir)
	entries, _ := os.read_dir(dir, -1, context.temp_allocator)
	found := 0
	for entry in entries {
		if !strings.has_suffix(entry.name, ".roci") {
			continue
		}
		found += 1
		a, a_err := os.read_entire_file(fmt.tprintf("tests/newcomer/reading/A/%s", entry.name), context.temp_allocator)
		b, b_err := os.read_entire_file(fmt.tprintf("tests/newcomer/reading/B/%s", entry.name), context.temp_allocator)
		if !testing.expectf(t, a_err == nil && b_err == nil, "%s needs a version in A and in B", entry.name) {
			continue
		}
		src := make_source(entry.name, string(a), 0, context.temp_allocator)
		checked := check(src, registry.ALL_VERBS, nil, context.temp_allocator)
		testing.expectf(t, !has_errors(checked.diagnostics), "A/%s has errors:\n%s", entry.name, render_all(src, checked.diagnostics, context.temp_allocator))
		formatted := format_text(entry.name, string(a), registry.ALL_VERBS, context.temp_allocator)
		testing.expectf(t, formatted.text == string(a), "A/%s is not in the house style: run roci fmt on it", entry.name)
		bare, _ := strings.remove_all(string(a), "(", context.temp_allocator)
		bare, _ = strings.remove_all(bare, ")", context.temp_allocator)
		testing.expectf(t, string(b) == bare, "B/%s is not A/%s without its round brackets", entry.name, entry.name)
	}
	testing.expect(t, found >= 3, "the reading sketches were found")
}

// Every `roci` block of a Markdown page checks with no error or warning, so a page
// people learn from never shows them something the language refuses. A hint is
// allowed: a guide may show one on purpose (the sharing hint after `b = a`).
// A block is written ```roci, ```roci picture (drawn whole) or ```roci gallery
// (each line drawn on its own, so each line must check on its own too).
// Gives how many blocks there were.
@(private = "file")
check_code_blocks :: proc(t: ^testing.T, path: string) -> int {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if !testing.expectf(t, err == nil, "cannot read %s: tests run from the repository root", path) {
		return 0
	}
	blocks := 0
	rest := string(data)
	for {
		start := strings.index(rest, "```roci")
		if start < 0 {
			break
		}
		rest = rest[start + len("```roci"):]
		line_end := strings.index_byte(rest, '\n')
		if !testing.expectf(t, line_end >= 0, "a code block of %s is never closed", path) {
			break
		}
		kind := rest[:line_end]
		testing.expectf(t, kind == "" || kind == " picture" || kind == " gallery", "%s has a block written ```roci%s; it can be ```roci, ```roci picture or ```roci gallery", path, kind)
		rest = rest[line_end + 1:]
		end := strings.index(rest, "```")
		if !testing.expectf(t, end >= 0, "a code block of %s is never closed", path) {
			break
		}
		code := rest[:end]
		rest = rest[end + 3:]
		blocks += 1
		check_block(t, path, blocks, code)
		if kind == " gallery" {
			for line in strings.split_lines(strings.trim_right_space(code), context.temp_allocator) {
				check_block(t, path, blocks, line)
			}
		}
	}
	return blocks
}

@(private = "file")
check_block :: proc(t: ^testing.T, path: string, block: int, code: string) {
	src := make_source("block.roci", code, 0, context.temp_allocator)
	checked := check(src, registry.ALL_VERBS, nil, context.temp_allocator)
	serious := make([dynamic]Diagnostic, context.temp_allocator)
	for d in checked.diagnostics {
		if severity_of(d) != .Hint {
			append(&serious, d)
		}
	}
	testing.expectf(t, len(serious) == 0, "block %d of %s:\n%s", block, path, render_all(src, serious[:], context.temp_allocator))
}

@(test)
test_every_example_on_the_newcomer_handout_checks_cleanly :: proc(t: ^testing.T) {
	testing.expect(t, check_code_blocks(t, "tests/newcomer/cheatsheet.md") >= 8, "the handout's examples were found")
}

@(test)
test_every_example_in_the_guides_checks_cleanly :: proc(t: ^testing.T) {
	dir, err := os.open("site/guides")
	if !testing.expectf(t, err == nil, "cannot open site/guides: tests run from the repository root, and the guides have not moved") {
		return
	}
	defer os.close(dir)
	entries, _ := os.read_dir(dir, -1, context.temp_allocator)
	guides := 0
	blocks := 0
	for entry in entries {
		if strings.has_suffix(entry.name, ".md") {
			guides += 1
			blocks += check_code_blocks(t, fmt.tprintf("site/guides/%s", entry.name))
		}
	}
	// a test that finds nothing to check must fail, not pass (there were 17 guides and 105 blocks)
	testing.expectf(t, guides >= 10, "only %d guides were found in site/guides", guides)
	testing.expectf(t, blocks >= 50, "only %d code blocks were found in the guides", blocks)
}

@(test)
test_every_example_on_the_sites_own_pages_checks_cleanly :: proc(t: ^testing.T) {
	testing.expect(t, check_code_blocks(t, "site/pages/faq.md") >= 2, "the FAQ's examples were found")
}

// Every word of the reference has an example in site/reference, in the house style
// and checking with no message (`use` needs a library beside it, so it is only read).
@(test)
test_every_word_of_the_reference_has_an_example_that_checks :: proc(t: ^testing.T) {
	found := 0
	for section in registry.REFERENCE_SECTIONS {
		for word in section.words {
			path := fmt.tprintf("site/reference/%s.roci", registry.reference_slug(word))
			data, err := os.read_entire_file(path, context.temp_allocator)
			if !testing.expectf(t, err == nil, "`%s` has no example: write %s", word, path) {
				continue
			}
			found += 1
			if word == "use" {
				continue
			}
			src := make_source(path, string(data), 0, context.temp_allocator)
			checked := check(src, registry.ALL_VERBS, nil, context.temp_allocator)
			testing.expectf(t, len(checked.diagnostics) == 0, "the example of `%s`:\n%s", word, render_all(src, checked.diagnostics, context.temp_allocator))
			formatted := format_text(path, string(data), registry.ALL_VERBS, context.temp_allocator)
			testing.expectf(t, formatted.text == string(data), "the example of `%s` is not in the house style: run roci fmt on %s", word, path)
		}
	}
	testing.expect(t, found > 100, "the examples were found: tests run from the repository root")
}

// The line a message gives for a name is the line in its own file, with the file's name, not a line counted through
// every file joined (a name given in sketch.roci below a verb of a.roci is on line 2 of sketch.roci).
@(private)
diagnostic_arg :: proc(got: Checked_Text, id: Message_Id, arg: int) -> (text: string, found: bool) {
	for d in got.checked.diagnostics {
		if d.id == id {
			return d.args[arg], true
		}
	}
	return "", false
}

@(test)
test_a_name_hiding_a_verb_says_the_file_and_line_where_it_is_given :: proc(t: ^testing.T) {
	got := check_files({
		{name = "a.roci", text = "learn first [\n  give 1\n]\n\nlearn grab herd [\n  n = count herd\n  give n\n]\n"},
		{name = "sketch.roci", text = "print (first)\ncount = 0\nprint (grab [ 1 2 ])\n"},
	})
	where_, found := diagnostic_arg(got, .Name_Hides_Verb, 1)
	testing.expect(t, found)
	testing.expect_value(t, where_, "sketch.roci line 2")
}

@(test)
test_a_verb_changing_a_name_of_the_sketch_says_the_file_and_line_where_it_is_given :: proc(t: ^testing.T) {
	got := check_files({
		{name = "a.roci", text = "learn first [\n  give 1\n]\n\nlearn swim n [\n  speed = n * 2\n  give speed + 1\n]\n"},
		{name = "sketch.roci", text = "print (first)\nspeed = 3\nprint (swim 4)\n"},
	})
	where_, found := diagnostic_arg(got, .Verb_Sets_Sketch_Name, 1)
	testing.expect(t, found)
	testing.expect_value(t, where_, "sketch.roci line 2")
}

@(test)
test_a_name_keeping_one_kind_says_the_file_and_line_where_it_was_set :: proc(t: ^testing.T) {
	got := check_files({
		{name = "a.roci", text = "learn first [\n  give 1\n]\n"},
		{name = "sketch.roci", text = "print (first)\nx = 10\nx = \"ten\"\n"},
	})
	where_, found := diagnostic_arg(got, .Kind_Conflict, 1)
	testing.expect(t, found)
	testing.expect_value(t, where_, "a number, set on sketch.roci line 2")
}
