// SPDX-License-Identifier: 0BSD
package lang

import "../registry"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"

// What the formatter makes of `text`; fails the test when it cannot, or when
// formatting the result again changes anything.
formatted :: proc(t: ^testing.T, text: string, loc := #caller_location) -> string {
	first := format_text("test.roci", text, registry.ALL_VERBS, context.temp_allocator)
	if !testing.expectf(t, first.ok, "could not format:\n%s", render_all(first.src, first.diagnostics, context.temp_allocator), loc = loc) {
		return ""
	}
	again := format_text("test.roci", first.text, registry.ALL_VERBS, context.temp_allocator)
	testing.expect(t, again.ok, loc = loc)
	testing.expectf(t, again.text == first.text, "formatting twice changed it.\n--- once\n%s\n--- twice\n%s", first.text, again.text, loc = loc)
	return first.text
}

expect_formatted :: proc(t: ^testing.T, text, want: string, loc := #caller_location) {
	testing.expect_value(t, formatted(t, text, loc), want, loc = loc)
}

@(test)
test_spacing_is_one_space_and_binary_operators_have_spaces_around_them :: proc(t: ^testing.T) {
	expect_formatted(t, "x=1+2*3\ny   =   x-10\nz = -10\nw = not   true\n", "x = 1 + 2 * 3\ny = x - 10\nz = -10\nw = not true\n")
	expect_formatted(t, "if x<=3 and y is not 2 [ quit ]\n", "if x <= 3 and y is not 2 [ quit ]\n")
}

@(test)
test_blend_and_clip_are_written_the_way_they_are_read :: proc(t: ^testing.T) {
	expect_formatted(t, "blend   add\nno   clip\nclip at 1 2 size 3 4\n", "blend add\nno clip\nclip at 1 2 size 3 4\n")
	expect_formatted(t, "circle at 1 1 radius 1 blend add fill red\n", "circle at 1 1 radius 1 blend add fill red\n") // style words stay where they were written
	expect_formatted(t, "with blend add [ circle at 1 1 radius 1 ]\n", "with blend add [ circle at 1 1 radius 1 ]\n")
}

@(test)
test_the_pixel_verbs_are_written_the_way_they_are_read :: proc(t: ^testing.T) {
	expect_formatted(t, "photo=load \"a.png\"\nc  =  pixel photo   at 1 2\n", "photo = load \"a.png\"\nc = pixel photo at 1 2\n")
	expect_formatted(t, "x = filter photo   as blur by 3\ny = crop photo at 1 2 size 3 4\n", "x = filter photo as blur by 3\ny = crop photo at 1 2 size 3 4\n")
	expect_formatted(t, "p = picture from colors size 2 1\nm = mask photo by p\nr = resize photo size 8 0 as nearest\n", "p = picture from colors size 2 1\nm = mask photo by p\nr = resize photo size 8 0 as nearest\n")
}

@(test)
test_literals_are_written_as_they_were_and_brackets_have_one_space_inside :: proc(t: ^testing.T) {
	expect_formatted(t, "v={1,2}\nl=[1   2 3]\nr={a:1,b:\"x\"}\nc=#FF8800\n", "v = { 1, 2 }\nl = [ 1 2 3 ]\nr = { a: 1, b: \"x\" }\nc = #FF8800\n")
	expect_formatted(t, "e=[]\nf={}\n", "e = []\nf = {}\n")
	expect_formatted(t, "n =   0.50\n", "n = 0.50\n") // numbers keep their digits
}

@(test)
test_blocks_are_indented_two_spaces_a_level :: proc(t: ^testing.T) {
	expect_formatted(t, "repeat 3 [\ncircle at 1 1 radius 2\n   if x is 1 [\nquit\n]\n]\n", "repeat 3 [\n  circle at 1 1 radius 2\n  if x is 1 [\n    quit\n  ]\n]\n")
}

@(test)
test_a_short_block_written_on_one_line_stays_there_with_two_spaces_between_statements :: proc(t: ^testing.T) {
	expect_formatted(t, "learn s p [ title p    circle at p radius 3 ]\n", "learn s p [ title p  circle at p radius 3 ]\n")
	expect_formatted(t, "if a [ quit ] else [ fullscreen ]\n", "if a [ quit ] else [ fullscreen ]\n")
}

@(test)
test_a_block_written_over_lines_stays_over_lines :: proc(t: ^testing.T) {
	expect_formatted(t, "if a [\nquit\n]\n", "if a [\n  quit\n]\n")
}

@(test)
test_a_one_line_block_that_is_too_long_is_broken_over_lines :: proc(t: ^testing.T) {
	long := "repeat 3 [ circle at 100 100 radius 50 fill red  circle at 200 200 radius 50 fill red  circle at 300 300 radius 50 fill red ]\n"
	out := formatted(t, long)
	testing.expect(t, strings.has_prefix(out, "repeat 3 [\n  circle at 100 100 radius 50 fill red\n"))
}

@(test)
test_else_and_else_if_are_kept :: proc(t: ^testing.T) {
	expect_formatted(t, "if a [\nquit\n]\nelse if c [\nfullscreen\n]\nelse [\nquit\n]\n", "if a [\n  quit\n] else if c [\n  fullscreen\n] else [\n  quit\n]\n")
}

@(test)
test_label_words_come_in_their_canonical_order_ahead_of_style_words :: proc(t: ^testing.T) {
	expect_formatted(t, "circle radius 50 at 100 100\n", "circle at 100 100 radius 50\n")
	expect_formatted(t, "rect fill red size 3 4 at 1 2 stroke white\n", "rect at 1 2 size 3 4 fill red stroke white\n")
	expect_formatted(t, "line to 5 5 from 0 0\n", "line from 0 0 to 5 5\n")
	expect_formatted(t, "arc to 90 from 0 size 5 5 at 1 1\n", "arc at 1 1 size 5 5 from 0 to 90\n")
	expect_formatted(t, "w = window title \"t\" size 100 100 at 5 5\n", "w = window size 100 100 title \"t\" at 5 5\n")
}

@(test)
test_a_missing_pair_of_round_brackets_is_added :: proc(t: ^testing.T) {
	expect_formatted(t, "circle at random width random height radius 5\n", "circle at (random width) (random height) radius 5\n")
	out := format_text("test.roci", "repeat 3 [\n  circle at random width 5 radius 5\n]\n", registry.ALL_VERBS, context.temp_allocator)
	testing.expect(t, out.ok)
	testing.expect_value(t, out.bracketed, 1)
	testing.expect_value(t, out.text, "repeat 3 [\n  circle at (random width) 5 radius 5\n]\n")
}

@(test)
test_comments_stay_where_they_were_and_after_code_stay_after_it :: proc(t: ^testing.T) {
	text := "// A sketch.\n\n//   about circles\nx=1 //   one\n\nif x is 1 [\n  // inside\n  y = 2 // two\n  // last\n]\n// the end\n"
	expect_formatted(t, text, "// A sketch.\n\n//   about circles\nx = 1  //   one\n\nif x is 1 [\n  // inside\n  y = 2  // two\n  // last\n]\n// the end\n")
}

@(test)
test_a_block_with_a_comment_is_never_put_on_one_line :: proc(t: ^testing.T) {
	expect_formatted(t, "if a [ quit ] // why\n", "if a [ quit ]  // why\n")
	expect_formatted(t, "if a [ // first\n quit ]\n", "if a [\n  // first\n  quit\n]\n")
}

@(test)
test_one_blank_line_is_kept_and_more_are_cut_to_one :: proc(t: ^testing.T) {
	expect_formatted(t, "a = 1\nb = 2\n\n\n\nc = 3\n", "a = 1\nb = 2\n\nc = 3\n")
}

@(test)
test_a_list_or_record_that_is_too_long_is_broken_one_item_to_a_line_without_commas :: proc(t: ^testing.T) {
	text := "colours = [ red orange yellow green blue indigo violet pink brown black white gray silver gold teal navy ]\n"
	want := "colours = [\n  red\n  orange\n  yellow\n  green\n  blue\n  indigo\n  violet\n  pink\n  brown\n  black\n  white\n  gray\n  silver\n  gold\n  teal\n  navy\n]\n"
	expect_formatted(t, text, want)
	expect_formatted(t, "p = {\n  name: \"dusk\"\n  size: 3\n}\n", "p = {\n  name: \"dusk\"\n  size: 3\n}\n")
	expect_formatted(t, "p = { name: \"dusk\", size: 3 }\n", "p = { name: \"dusk\", size: 3 }\n")
}

@(test)
test_nested_records_in_a_list_that_was_written_over_lines_stay_over_lines :: proc(t: ^testing.T) {
	text := "ps = [\n  { a: 1 }\n  { a: 2 }\n]\n"
	expect_formatted(t, text, text)
}

@(test)
test_every_kind_of_statement_is_written_in_its_one_form :: proc(t: ^testing.T) {
	text := `hidden learn star size with points 5 spin 0 [
  give size * 2
]

for i from 1 to 10 by 2 [ quit ]
for each p in ps [ quit ]
while x < 3 [ x = x + 1 ]
with fill cyan thickness 2 [ circle at 1 1 radius 1 ]
with glow [ circle at 1 1 radius 1 ]
every 2 seconds [ x = 1 ]
on key "space" [ x = 1 ]
on w key "a" [ x = 1 ]
on mouse down [ x = 1 ]
on w receive m [ x = m ]
draw [ circle at 1 1 radius 1 ]
draw w [ circle at 1 1 radius 1 ]
ui [ label "a" ]
ui w [ n = slider "n" 1 5 start 2 ]
ui hide
ui show
ui key "f1"
ui theme dark
ui accent tomato
ui size 22
ui font "Inter Bold"
use "flocking"
`
	expect_formatted(t, text, text)
}

@(test)
test_a_sketch_with_mistakes_it_cannot_fix_is_not_formatted :: proc(t: ^testing.T) {
	result := format_text("test.roci", "circel at 1 1 radius 5\n", registry.ALL_VERBS, context.temp_allocator)
	testing.expect(t, !result.ok)
	testing.expect_value(t, len(result.diagnostics), 1)
}

@(test)
test_an_empty_sketch_and_one_of_only_comments_format_to_themselves :: proc(t: ^testing.T) {
	expect_formatted(t, "", "")
	expect_formatted(t, "// only a note\n", "// only a note\n")
}

// ---- every sketch in the repository ----

@(private = "file")
sketch_paths :: proc() -> []string {
	paths := make([dynamic]string, context.temp_allocator)
	for dir in ([]string{"examples", "tests/check"}) {
		w: os.Walker
		os.walker_init(&w, dir)
		defer os.walker_destroy(&w)
		for fi in os.walker_walk(&w) {
			if fi.type != .Directory && strings.has_suffix(fi.name, ".roci") {
				append(&paths, strings.clone(slashed(fi.fullpath), context.temp_allocator))
			}
		}
	}
	return paths[:]
}

@(test)
test_formatting_every_example_and_check_sketch_is_stable_and_changes_no_meaning :: proc(t: ^testing.T) {
	paths := sketch_paths()
	testing.expect(t, len(paths) > 5)
	for path in paths {
		data, err := os.read_entire_file(path, context.temp_allocator)
		if !testing.expectf(t, err == nil, "cannot read %s", path) {
			continue
		}
		original := string(data)
		extra := taught_by_siblings(path)
		first := format_text(path, original, registry.ALL_VERBS, context.temp_allocator, extra)
		if !testing.expectf(t, first.ok, "%s: %s", path, render_all(first.src, first.diagnostics, context.temp_allocator)) {
			continue
		}
		again := format_text(path, first.text, registry.ALL_VERBS, context.temp_allocator, extra)
		testing.expectf(t, again.ok && again.text == first.text, "%s: formatting twice changed it", path)
		// The same tree, and the same comments.
		a := parse(make_source(path, original, 0, context.temp_allocator), registry.ALL_VERBS, extra, context.temp_allocator)
		b := parse(make_source(path, first.text, 0, context.temp_allocator), registry.ALL_VERBS, extra, context.temp_allocator)
		before := dump(make_source(path, original, 0, context.temp_allocator), a.program, context.temp_allocator)
		after := dump(make_source(path, first.text, 0, context.temp_allocator), b.program, context.temp_allocator)
		testing.expectf(t, before == after, "%s: the formatted sketch reads differently:\n%s", path, fmt.tprintf("--- before\n%s\n--- after\n%s", before, after))
		testing.expect_value(t, len(a.lexed.comments), len(b.lexed.comments))
	}
}

@(test)
test_every_example_of_the_manual_is_a_sketch_that_checks :: proc(t: ^testing.T) {
	for &verb in registry.ALL_VERBS {
		for entry in registry.manual_page(&verb).entries {
			// The examples name a window `w`, a number `x`, a picture `photo` and a sound `rain`, so they are made first.
			text := fmt.tprintf("w = window size 100 100\nx = 0\nphoto = load \"cat.png\"\nrain = load \"rain.wav\"\nremember \"hello\" 100\nscene \"hello\" [ draw [ background 0 ] ]\n%s\n", entry.example)
			parsed := check_text(text)
			for d in parsed.checked.diagnostics {
				testing.expectf(t, severity_of(d) != .Error, "`%s`: %v", entry.example, d.id)
			}
		}
	}
}

@(test)
test_every_example_of_a_statement_in_the_manual_reads_without_a_syntax_error :: proc(t: ^testing.T) {
	for doc in registry.STATEMENT_DOCS {
		src := make_source("man.roci", fmt.tprintf("%s\n", doc.example), 0, context.temp_allocator)
		parsed := parse(src, registry.ALL_VERBS, nil, context.temp_allocator)
		for d in parsed.diagnostics {
			testing.expectf(t, severity_of(d) != .Error, "`%s`: %v", doc.example, d.id)
		}
	}
}

@(test)
test_arithmetic_after_the_last_value_of_a_call_is_put_in_brackets_and_spaced :: proc(t: ^testing.T) {
	expect_formatted(t, "rect at 0 0 size 800 600/0.4 fill blue\n", "rect at 0 0 size 800 (600 / 0.4) fill blue\n")
	expect_formatted(t, "print 600/0.4\n", "print (600 / 0.4)\n")
	expect_formatted(t, "print 600 / 0.4 + 1\n", "print (600 / 0.4 + 1)\n")
}

@(test)
test_a_block_over_several_lines_gets_a_blank_line_before_and_after :: proc(t: ^testing.T) {
	text := "x = 1\nlearn star size [\n  give size * 2\n]\ny = 2\ndraw [\n  circle at 1 1 radius 2\n]\non key \"a\" [\n  quit\n]\nevery 2 seconds [\n  y = 1\n]\nz = 3\n"
	want := "x = 1\n\nlearn star size [\n  give size * 2\n]\n\ny = 2\n\ndraw [\n  circle at 1 1 radius 2\n]\n\non key \"a\" [\n  quit\n]\n\nevery 2 seconds [\n  y = 1\n]\n\nz = 3\n"
	expect_formatted(t, text, want)
}

@(test)
test_one_line_blocks_next_to_each_other_stay_together :: proc(t: ^testing.T) {
	text := "on key \"a\" [ quit ]\non key \"b\" [ quit ]\non key \"c\" [ quit ]\n"
	expect_formatted(t, text, text)
	// And a one-line block next to a statement that is not a block gets no blank line.
	expect_formatted(t, "x = 1\non key \"a\" [ quit ]\ny = 2\n", "x = 1\non key \"a\" [ quit ]\ny = 2\n")
}

@(test)
test_a_one_line_block_that_is_too_long_is_broken_and_then_gets_its_blank_lines :: proc(t: ^testing.T) {
	long := "x = 1\non key \"a\" [ circle at 100 100 radius 50 fill red  circle at 200 200 radius 50 fill red  circle at 300 300 radius 50 fill red ]\ny = 2\n"
	out := formatted(t, long)
	testing.expect(t, strings.contains(out, "x = 1\n\non key \"a\" [\n"))
	testing.expect(t, strings.contains(out, "]\n\ny = 2\n"))
}

@(test)
test_two_blocks_in_a_row_have_one_blank_line_between_and_no_blank_lines_at_the_edges_of_a_block :: proc(t: ^testing.T) {
	text := "draw [\n  on key \"a\" [\n    quit\n  ]\n  on key \"b\" [\n    quit\n  ]\n]\ndraw [\n  background 0\n]\n"
	want := "draw [\n  on key \"a\" [\n    quit\n  ]\n\n  on key \"b\" [\n    quit\n  ]\n]\n\ndraw [\n  background 0\n]\n"
	expect_formatted(t, text, want)
	// More blank lines in the sketch are cut to one.
	expect_formatted(t, "draw [\n  background 0\n]\n\n\n\ndraw [\n  background 1\n]\n", "draw [\n  background 0\n]\n\ndraw [\n  background 1\n]\n")
}

@(test)
test_a_comment_right_above_a_block_stays_with_it_and_the_blank_line_goes_above_the_comment :: proc(t: ^testing.T) {
	text := "x = 1\n// the star\n// verb\nlearn star size [\n  give size * 2\n]\n// after\ny = 2\n"
	want := "x = 1\n\n// the star\n// verb\nlearn star size [\n  give size * 2\n]\n\n// after\ny = 2\n"
	expect_formatted(t, text, want)
	// A comment with a blank line between it and the block is its own thing.
	expect_formatted(t, "// about the sketch\n\ndraw [\n  background 0\n]\n", "// about the sketch\n\ndraw [\n  background 0\n]\n")
}

@(test)
test_a_trailing_comment_on_a_block_stays_and_the_blank_line_follows_it :: proc(t: ^testing.T) {
	expect_formatted(t, "draw [\n  background 0\n] // the picture\ny = 1\n", "draw [\n  background 0\n]  // the picture\n\ny = 1\n")
}

@(test)
test_control_flow_does_not_get_blank_lines :: proc(t: ^testing.T) {
	text := "x = 1\nif x is 1 [\n  quit\n]\nrepeat 3 [\n  quit\n]\ny = 2\n"
	expect_formatted(t, text, text)
}

// The verbs the other .roci files in a sketch's folder teach, which its calls may use.
@(private = "file")
taught_by_siblings :: proc(path: string) -> []Taught_Verb {
	folder := path[:strings.last_index_byte(path, '/')]
	taught := make([dynamic]Taught_Verb, context.temp_allocator)
	handle, open_err := os.open(folder)
	if open_err != nil {
		return nil
	}
	defer os.close(handle)
	entries, _ := os.read_dir(handle, -1, context.temp_allocator)
	for entry in entries {
		other := fmt.tprintf("%s/%s", folder, entry.name)
		if other == path || !strings.has_suffix(entry.name, ".roci") || !strings.contains(folder, "examples") {
			continue
		}
		if data, err := os.read_entire_file(other, context.temp_allocator); err == nil {
			append(&taught, ..taught_in(other, string(data), context.temp_allocator))
		}
	}
	// And the files of other places it names with `use`.
	if own, own_err := os.read_entire_file(path, context.temp_allocator); own_err == nil && strings.contains(folder, "examples") {
		for other in file_uses_in(path, string(own), context.temp_allocator) {
			if data, err := os.read_entire_file(other, context.temp_allocator); err == nil {
				append(&taught, ..taught_in(other, string(data), context.temp_allocator))
			}
		}
	}
	// And the libraries of its libs folder.
	w: os.Walker
	os.walker_init(&w, fmt.tprintf("%s/libs", folder))
	defer os.walker_destroy(&w)
	for fi in os.walker_walk(&w) {
		if fi.type == .Directory || !strings.has_suffix(fi.name, ".roci") || !strings.contains(folder, "examples") {
			continue
		}
		if data, err := os.read_entire_file(slashed(fi.fullpath), context.temp_allocator); err == nil {
			after := slashed(fi.fullpath)[strings.index(slashed(fi.fullpath), "/libs/") + len("/libs/"):]
			append(&taught, ..taught_in(slashed(fi.fullpath), string(data), context.temp_allocator, strings.clone(after[:strings.index_byte(after, '/')], context.temp_allocator)))
		}
	}
	return taught[:]
}

@(test)
test_a_check_is_formatted_like_the_verb_it_tests :: proc(t: ^testing.T) {
	expect_formatted(
		t,
		"learn double n [ give n*2 ]\ncheck   \"double\" [\nexpect   double 21   is 42\nexpect (double -1) is -2\n]\n",
		"learn double n [ give n * 2 ]\n\ncheck \"double\" [\n  expect double 21 is 42\n  expect (double -1) is -2\n]\n",
	)
}

@(test)
test_text_keeps_its_words_first_and_puts_at_before_the_style_words :: proc(t: ^testing.T) {
	expect_formatted(t, "text \"hi\" fill red at 1 2\n", "text \"hi\" at 1 2 fill red\n")
	expect_formatted(t, "text   \"hi\"   at {1,2}   size 20   align center\n", "text \"hi\" at { 1, 2 } size 20 align center\n")
	expect_formatted(t, "text (\"a\" + \"b\") at 1 2 width 100\n", "text (\"a\" + \"b\") at 1 2 width 100\n")
}

@(test)
test_the_words_of_a_paint_stay_with_it_and_the_label_words_go_first :: proc(t: ^testing.T) {
	expect_formatted(t, "rect size 5 5 at 0 0 fill photo   as tile size 64\n", "rect at 0 0 size 5 5 fill photo as tile size 64\n")
	expect_formatted(t, "with fill   photo as fit [ circle at 1 2 radius 3 ]\n", "with fill photo as fit [ circle at 1 2 radius 3 ]\n")
}

@(test)
test_effect_is_written_with_its_values_after_by :: proc(t: ^testing.T) {
	expect_formatted(t, "effect   \"wave.hlsl\"   by   { amount:0.5, tint:red }\n", "effect \"wave.hlsl\" by { amount: 0.5, tint: red }\n")
	expect_formatted(t, "draw [ effect \"a.hlsl\" ]\n", "draw [ effect \"a.hlsl\" ]\n")
}

@(test)
test_shade_is_written_with_its_values_after_by :: proc(t: ^testing.T) {
	expect_formatted(t, "shade   \"a.hlsl\"   by   { arms:3 }\n", "shade \"a.hlsl\" by { arms: 3 }\n")
}

// A grid of numbers keeps its rows, as written, however many rows or items there are; a list written
// one item to a line stays that way, and a list that was one line stays one line.
@(test)
test_a_list_written_in_rows_keeps_its_rows :: proc(t: ^testing.T) {
	grid := "GRID = [\n  0 1 0\n  1 1 1\n  0 1 0\n]\n"
	expect_formatted(t, grid, grid)
	expect_formatted(t, "GRID = [\n   0   1 0\n 1 1    1\n]\n", "GRID = [\n  0 1 0\n  1 1 1\n]\n")
	column := "NAMES = [\n  \"a\"\n  \"b\"\n]\n"
	expect_formatted(t, column, column)
	// rows of different lengths are rows too
	uneven := "ROWS = [\n  1 2 3\n  4\n  5 6\n]\n"
	expect_formatted(t, uneven, uneven)
	expect_formatted(t, "ONE = [ 1 2 3 ]\n", "ONE = [ 1 2 3 ]\n")
}

// Text with holes is kept as it was written, braces and all, and formatting it again changes nothing.
@(test)
test_text_with_holes_is_kept_as_written :: proc(t: ^testing.T) {
	expect_formatted(t, "n = 3\ntitle   \"you have {n} left, {n + 1}\"\n", "n = 3\ntitle \"you have {n} left, {n + 1}\"\n")
	expect_formatted(t, "title \"\\{plain\\}\"\n", "title \"\\{plain\\}\"\n")
}

@(test)
test_a_power_is_written_with_spaces_and_keeps_its_brackets :: proc(t: ^testing.T) {
	expect_formatted(t, "x = 2^3\n", "x = 2 ^ 3\n")
	expect_formatted(t, "x = (a + 1)^2 * 3\n", "x = (a + 1) ^ 2 * 3\n")
}

@(test)
test_a_table_of_records_stays_one_record_a_row_up_to_120_columns :: proc(t: ^testing.T) {
	// the second and third rows are 101 and 103 columns, past the 100 of a plain line
	table := "stages = [\n  { name: \"alpha stage\", speed: 12, power: 30, color: red, label: \"first of the six stages here\" }\n  { name: \"beta stage\", speed: 14, power: 35, color: green, label: \"second of the six stages here\" }\n  { name: \"gamma stage\", speed: 16, power: 40, color: blue, label: \"third of the six stages here ok\" }\n]\n"
	expect_formatted(t, table, table)
}

@(test)
test_a_row_past_120_columns_and_records_of_different_fields_break_at_the_old_limit :: proc(t: ^testing.T) {
	long := "stages = [\n  { name: \"a\", note: \"a very long note that goes on that goes on that goes on that goes on that goes on that goes on that goes on that goes on that goes on that goes on\" }\n  { name: \"b\", note: \"short\" }\n]\n"
	expect_formatted(t, long, "stages = [\n  {\n    name: \"a\"\n    note: \"a very long note that goes on that goes on that goes on that goes on that goes on that goes on that goes on that goes on that goes on that goes on\"\n  }\n  { name: \"b\", note: \"short\" }\n]\n")
	// not a table: the fields differ, so the rows keep the old limit of 100
	mixed := "things = [\n  { name: \"alpha stage\", speed: 12, power: 30, color: red, label: \"first of the six stages here\" }\n  { name: \"beta stage\", other: 14, power: 35, color: green, label: \"second of the six stages here and more\" }\n]\n"
	expect_formatted(t, mixed, "things = [\n  { name: \"alpha stage\", speed: 12, power: 30, color: red, label: \"first of the six stages here\" }\n  {\n    name: \"beta stage\"\n    other: 14\n    power: 35\n    color: green\n    label: \"second of the six stages here and more\"\n  }\n]\n")
}

@(test)
test_a_comment_inside_a_record_or_a_list_stays_before_the_item_that_follows_it :: proc(t: ^testing.T) {
	record := "cursed = []\nadd {\n  phase: random 360\n  // where it aims\n  aim: { 1, 2 }\n} to cursed\n"
	expect_formatted(t, record, record)
	// a comment at the end of a line stays there, and one before the closing bracket stays inside
	both := "x = {\n  a: 1  // one\n  b: 2\n  // the last\n}\n"
	expect_formatted(t, both, both)
	list := "L = [\n  // first\n  1\n  2  // two\n  3\n]\n"
	expect_formatted(t, list, list)
	// a record with no comment still goes on one line
	expect_formatted(t, "x = { a: 1, b: 2 }\n", "x = { a: 1, b: 2 }\n")
}

@(test)
test_for_down_to_is_kept :: proc(t: ^testing.T) {
	expect_formatted(t, "for i from 10  down   to 1 by 2 [ print i ]\n", "for i from 10 down to 1 by 2 [ print i ]\n")
}
