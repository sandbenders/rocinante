// SPDX-License-Identifier: 0BSD
package lang

import "../registry"
import "core:fmt"
import "core:strings"
import "core:testing"

@(private = "file")
types_of :: proc(text: string) -> (names: string, ids: []Message_Id) {
	got := check_text(text)
	list := make([dynamic]Message_Id, context.temp_allocator)
	for d in got.checked.diagnostics {
		append(&list, d.id)
	}
	return describe_names(got.checked, context.temp_allocator), list[:]
}

@(private = "file")
expect_types :: proc(t: ^testing.T, text, want: string, loc := #caller_location) {
	names, ids := types_of(text)
	testing.expectf(t, len(ids) == 0, "`%s` gave %v", text, ids, loc = loc)
	testing.expect_value(t, strings.trim_space(names), strings.trim_space(want), loc = loc)
}

@(private = "file")
expect_errors :: proc(t: ^testing.T, text: string, want: []Message_Id, loc := #caller_location) {
	_, ids := types_of(text)
	if !testing.expectf(t, len(ids) == len(want), "`%s`: got %v, want %v", text, ids, want, loc = loc) {
		return
	}
	for id, i in want {
		testing.expectf(t, ids[i] == id, "`%s` message %d: got %v, want %v", text, i, ids[i], id, loc = loc)
	}
}

// ---- types ----

@(test)
test_unify_binds_variables_and_rejects_different_kinds :: proc(t: ^testing.T) {
	ts := types_init(context.temp_allocator)
	v := fresh(&ts)
	testing.expect(t, unify(&ts, v, T_NUMBER))
	testing.expect_value(t, resolve(&ts, v), T_NUMBER)
	testing.expect(t, unify(&ts, v, T_NUMBER))
	testing.expect(t, !unify(&ts, v, T_TEXT))
	testing.expect(t, !unify(&ts, T_NUMBER, T_COLOUR))
	// Two variables become one.
	a, b := fresh(&ts), fresh(&ts)
	testing.expect(t, unify(&ts, a, b))
	testing.expect(t, unify(&ts, b, T_TEXT))
	testing.expect_value(t, resolve(&ts, a), T_TEXT)
}

// A variable meeting a record that holds its own kind must end, and answer false only
// when the variable really is inside it.
@(test)
test_a_record_that_holds_its_own_kind_does_not_loop_forever :: proc(t: ^testing.T) {
	ts := types_init(context.temp_allocator)
	shape := new_shape(&ts, context.temp_allocator)
	node := record_of(&ts, shape)
	add_field(&ts, shape, "next", node)
	add_field(&ts, shape, "value", T_NUMBER)
	v := fresh(&ts)
	testing.expect(t, unify(&ts, v, node))
	testing.expect_value(t, resolve(&ts, v), node)
	// two shapes that hold each other
	other := new_shape(&ts, context.temp_allocator)
	second := record_of(&ts, other)
	add_field(&ts, other, "next", node)
	add_field(&ts, shape, "friend", second)
	w := fresh(&ts)
	testing.expect(t, unify(&ts, w, second))
	// a variable inside a record that holds itself is still found
	inner := fresh(&ts)
	holder := new_shape(&ts, context.temp_allocator)
	holding := record_of(&ts, holder)
	add_field(&ts, holder, "self", holding)
	add_field(&ts, holder, "part", inner)
	testing.expect(t, !unify(&ts, inner, holding))
	// and two such shapes made one stay finite
	third := new_shape(&ts, context.temp_allocator)
	add_field(&ts, third, "next", record_of(&ts, third))
	testing.expect(t, merge_shapes(&ts, shape, third))
}

@(test)
test_unify_treats_errors_and_boxed_values_as_fitting_everything :: proc(t: ^testing.T) {
	ts := types_init(context.temp_allocator)
	for type in ([]Type_Id{T_NUMBER, T_TEXT, T_COLOUR, T_BOOLEAN, T_WINDOW}) {
		testing.expect(t, unify(&ts, T_ERROR, type))
		testing.expect(t, unify(&ts, type, T_ERROR))
		testing.expect(t, unify(&ts, T_BOXED, type))
	}
}

@(test)
test_a_mix_remembers_where_it_began :: proc(t: ^testing.T) {
	ts := types_init(context.temp_allocator)
	here, there := Span{0, 4, 9}, Span{0, 20, 25}
	a := mix_at(&ts, here, "one reason")
	b := mix_at(&ts, there, "one reason")
	c := mix_at(&ts, here, "another reason")
	// the same place and reason are the same type, and any other is a type of its own
	testing.expect_value(t, mix_at(&ts, here, "one reason"), a)
	testing.expect(t, a != b && a != c && b != c)
	for type in ([]Type_Id{a, b, c}) {
		testing.expect_value(t, kind_of(&ts, type), Type_Kind.Boxed)
	}
	// the reason is kept even when the text it was made from goes
	text := fmt.aprintf("made %d", 7)
	d := mix_at(&ts, there, text)
	delete(text)
	origin, found := mix_origin_of(&ts, d)
	testing.expect(t, found)
	testing.expect_value(t, origin.reason, "made 7")
	testing.expect_value(t, origin.span, there)
	// found through a list, a table and a name that stands for it, and not for what is no mix or has no origin
	origin, found = mix_origin_of(&ts, list_of(&ts, a))
	testing.expect(t, found && origin.span == here && origin.reason == "one reason")
	origin, found = mix_origin_of(&ts, table_of(&ts, list_of(&ts, b)))
	testing.expect(t, found && origin.span == there)
	variable := fresh(&ts)
	testing.expect(t, unify(&ts, variable, a))
	_, found = mix_origin_of(&ts, variable)
	testing.expect(t, found)
	_, found = mix_origin_of(&ts, list_of(&ts, T_NUMBER))
	testing.expect(t, !found)
	_, found = mix_origin_of(&ts, T_BOXED)
	testing.expect(t, !found)
	// every mix fits every type, whatever its origin
	testing.expect(t, unify(&ts, a, b))
	testing.expect(t, unify(&ts, a, T_NUMBER))
	testing.expect(t, unify(&ts, list_of(&ts, a), list_of(&ts, T_TEXT)))
}

@(test)
test_vectors_unify_only_with_the_same_size_and_lists_by_element :: proc(t: ^testing.T) {
	ts := types_init(context.temp_allocator)
	v2, v3 := vector_of(&ts, 2), vector_of(&ts, 3)
	testing.expect_value(t, v2, vector_of(&ts, 2))
	testing.expect(t, v2 != v3)
	testing.expect(t, !unify(&ts, v2, v3))
	testing.expect(t, unify(&ts, v2, vector_of(&ts, 2)))
	x := fresh(&ts)
	testing.expect(t, unify(&ts, list_of(&ts, x), list_of(&ts, T_NUMBER)))
	testing.expect_value(t, resolve(&ts, x), T_NUMBER)
	testing.expect(t, !unify(&ts, list_of(&ts, T_NUMBER), list_of(&ts, T_TEXT)))
}

@(test)
test_a_type_cannot_contain_itself :: proc(t: ^testing.T) {
	ts := types_init(context.temp_allocator)
	v := fresh(&ts)
	testing.expect(t, !unify(&ts, v, list_of(&ts, v)))
}

@(test)
test_types_are_described_in_plain_words :: proc(t: ^testing.T) {
	ts := types_init(context.temp_allocator)
	testing.expect_value(t, describe(&ts, T_NUMBER), "a number")
	testing.expect_value(t, describe(&ts, T_TEXT), "text")
	testing.expect_value(t, describe(&ts, T_BOOLEAN), "true or false")
	testing.expect_value(t, describe(&ts, vector_of(&ts, 3)), "a vector of 3 numbers")
	testing.expect_value(t, describe(&ts, list_of(&ts, T_COLOUR)), "a list of colors")
	testing.expect_value(t, describe(&ts, list_of(&ts, vector_of(&ts, 2))), "a list of vectors of 2 numbers")
	testing.expect_value(t, describe(&ts, list_of(&ts, fresh(&ts))), "a list")
	testing.expect_value(t, describe(&ts, T_NONE), "nothing")
}

// ---- names and their types ----

@(test)
test_names_take_the_type_of_what_they_are_given :: proc(t: ^testing.T) {
	expect_types(t, `
x = 10
name = "Ada"
v = { 3, 4 }
c = rgb 255 0 0
ok = x > 3
p = mouse
`, `
x: a number
name: text
v: a vector of 2 numbers
c: a color
ok: true or false
p: a vector of 2 numbers
`)
}

@(test)
test_the_smallest_program_checks_cleanly :: proc(t: ^testing.T) {
	expect_types(t, "circle at 100 100 radius 50", "")
}

@(test)
test_arithmetic_follows_the_array_programming_rules :: proc(t: ^testing.T) {
	expect_types(t, `
a = 1 + 2 * 3
b = { 1, 2 } + { 3, 4 }
c = { 1, 2 } * 2
d = 2 * { 1, 2, 3 }
e = { 1, 2 } * { 3, 4 }
f = red * 0.5
g = "fps: " + fps
h = 7 % 2
i = -a
j = not true
k = a is 3 and b is { 0, 0 }
`, `
a: a number
b: a vector of 2 numbers
c: a vector of 2 numbers
d: a vector of 3 numbers
e: a vector of 2 numbers
f: a color
g: text
h: a number
i: a number
j: true or false
k: true or false
`)
}

@(test)
test_swizzles_and_colour_channels :: proc(t: ^testing.T) {
	expect_types(t, `
p = { 1, 2, 3 }
a = p.x
b = p.xy
c = p.zyx
d = red.r
`, `
p: a vector of 3 numbers
a: a number
b: a vector of 2 numbers
c: a vector of 3 numbers
d: a number
`)
	expect_errors(t, "p = { 1, 2 }\nq = p.z", {.Bad_Field})
	expect_errors(t, "p = { 1, 2 }\nq = p.xyz", {.Bad_Field})
	expect_errors(t, "q = red.x", {.Bad_Field})
	expect_errors(t, "x = 1\ny = x.z", {.Bad_Field})
}

@(test)
test_a_name_is_read_before_it_is_written_only_when_the_sketch_runs_it_first :: proc(t: ^testing.T) {
	expect_errors(t, "a = b\nb = 1", {.No_Value_Yet})
	// Blocks that run later may use names given further down.
	expect_errors(t, "draw [ circle at x 100 radius 50 ]\nx = 10", {})
	expect_errors(t, "on key \"a\" [ y = x ]\nx = 1\ny = 2", {})
	expect_errors(t, "every 1 second [ circle at x 1 radius 2 ]\nx = 1", {})
	// A loop runs where it is written.
	expect_errors(t, "repeat 2 [ y = x ]\nx = 1\ny = 2", {.No_Value_Yet})
}

@(test)
test_unknown_names_get_a_suggestion_from_the_sketch_first :: proc(t: ^testing.T) {
	got := check_text("speed = 3\nx = sped + 1")
	d := got.checked.diagnostics[0]
	testing.expect_value(t, d.id, Message_Id.Unknown_Name)
	testing.expect_value(t, d.args[0], "sped")
	testing.expect_value(t, d.args[3], "x = speed + 1")
	far := check_text("circle at zzz 100 radius 50")
	testing.expect_value(t, far.checked.diagnostics[0].args[3], "zzz = 0\ncircle at zzz 100 radius 50")
}

@(test)
test_colour_names_and_built_in_values_are_names :: proc(t: ^testing.T) {
	expect_errors(t, "fill red\ncircle at mouse.x mouse.y radius 5\nx = pi + tau + fps + frame + time + width + height\nk = key\nflag = true", {})
}

@(test)
test_a_name_keeps_one_kind_of_value :: proc(t: ^testing.T) {
	got := check_text("x = 10\nx = \"ten\"")
	d := got.checked.diagnostics[0]
	testing.expect_value(t, d.id, Message_Id.Kind_Conflict)
	testing.expect_value(t, d.args[1], "a number, set on line 1")
	testing.expect_value(t, d.args[2], "text")
	testing.expect_value(t, d.args[3], "x2 = \"ten\"")
	expect_errors(t, "x = 1\nx = 2\nx = x + 1", {})
	expect_errors(t, "x = { 1, 2 }\nx = { 1, 2, 3 }", {.Kind_Conflict})
	expect_errors(t, "c = red\nc = 5", {.Kind_Conflict})
}

@(test)
test_a_name_used_in_a_block_before_its_value_settles_its_type_from_the_first_write :: proc(t: ^testing.T) {
	expect_types(t, "draw [ y = x + 1 ]\nx = 10", "y: a number\nx: a number")
}

@(test)
test_capital_names_are_constants :: proc(t: ^testing.T) {
	expect_errors(t, "SPEED = 4\nSPEED = 5", {.Constant_Changed})
	expect_errors(t, "SPEED = 4\nx = SPEED * 2", {})
	expect_errors(t, "P = { 1, 2 }\nP.x = 3", {.Constant_Changed})
	expect_errors(t, "MAX_PARTICLES = 200\nGRID_2 = 4", {})
}

@(test)
test_names_the_language_already_uses_cannot_be_assigned :: proc(t: ^testing.T) {
	// only the keywords and the words that shape every statement are kept; any other word is a name where a value is due
	expect_errors(t, "at = 3", {.Reserved_Name})
	expect_errors(t, "it = 3", {.Reserved_Name})
	expect_errors(t, "result = 3", {.Reserved_Name})
	expect_errors(t, "circle = 3", {})
	expect_errors(t, "width = 3", {})
	expect_errors(t, "red = 3", {})
	expect_errors(t, "size = 3", {})
}

@(test)
test_two_names_that_differ_only_in_capitals_get_a_warning :: proc(t: ^testing.T) {
	got := check_text("speed = 1\nSpeed = 2")
	if testing.expect_value(t, len(got.checked.diagnostics), 1) {
		testing.expect_value(t, got.checked.diagnostics[0].id, Message_Id.Case_Only_Difference)
		testing.expect(t, !has_errors(got.checked.diagnostics))
	}
}

@(test)
test_field_assignment_checks_the_part_and_its_type :: proc(t: ^testing.T) {
	expect_errors(t, "p = { 1, 2 }\np.x = 5\np.y = p.x + 1", {})
	expect_errors(t, "p = { 1, 2 }\np.z = 5", {.Bad_Field})
	expect_errors(t, "p = { 1, 2 }\np.x = \"a\"", {.Wrong_Kind_Here})
}

// ---- vectors and lists ----

@(test)
test_vectors_need_two_to_four_numbers :: proc(t: ^testing.T) {
	expect_errors(t, "v = { 1 }", {.Wrong_Kind_Here})
	expect_errors(t, "v = { 1, 2, 3, 4, 5 }", {.Wrong_Kind_Here})
	expect_errors(t, "v = {}", {.Wrong_Kind_Here})
	expect_errors(t, "v = { 1, \"a\" }", {.Wrong_Kind_Here})
	expect_errors(t, "v = { 1, 2, 3, 4 }", {})
}

@(test)
test_lists_have_one_element_type_or_hold_mixed_values :: proc(t: ^testing.T) {
	expect_types(t, "a = [ 1 2 3 ]\nb = [ red teal ]\nc = [ { 1, 2 } { 3, 4 } ]\nd = []\ne = [ 1 \"a\" ]", `
a: a list of numbers
b: a list of colors
c: a list of vectors of 2 numbers
d: a list
e: a list of mixed values
`)
}

// ---- operators ----

@(test)
test_operators_that_do_not_fit_are_one_error_with_a_fix :: proc(t: ^testing.T) {
	got := check_text("v = { 1, 2 } + { 1, 2, 3 }")
	d := got.checked.diagnostics[0]
	testing.expect_value(t, d.id, Message_Id.Operator_Types)
	testing.expect_value(t, d.args[0], "+")
	testing.expect_value(t, d.args[3], "v = { 1, 2 } + { 0, 0 }")
	testing.expect_value(t, check_text("w = \"a\" - 1").checked.diagnostics[0].args[3], "w = 1 - 1")
	testing.expect_value(t, check_text("x = 3\ny = x - \"a\"").checked.diagnostics[0].args[3], "y = x - 1")
	testing.expect_value(t, check_text("x = 3\ny = x and true").checked.diagnostics[0].args[3], "y = true and true")
	expect_errors(t, "x = 1 < \"a\"", {.Operator_Types})
	expect_errors(t, "x = 1 is \"a\"", {.Operator_Types})
	expect_errors(t, "x = 1 % \"a\"", {.Operator_Types})
	expect_errors(t, "x = red + 1", {.Operator_Types})
	expect_errors(t, "x = not 3", {.Operator_Types})
	expect_errors(t, "x = -\"a\"", {.Operator_Types})
	expect_errors(t, "x = true or 3", {.Operator_Types})
}

@(test)
test_a_mistake_inside_an_expression_is_reported_once :: proc(t: ^testing.T) {
	expect_errors(t, "x = (yy + 1) * 2 + 3", {.Unknown_Name})
	expect_errors(t, "circle at yy 1 radius 2 fill zz", {.Unknown_Name, .Unknown_Name})
}

// ---- control flow ----

@(test)
test_conditions_have_to_be_true_or_false :: proc(t: ^testing.T) {
	expect_errors(t, "x = 1\nif x [ ]", {.Condition_Not_Boolean})
	expect_errors(t, "x = 1\nwhile x [ ]", {.Condition_Not_Boolean})
	expect_errors(t, "x = 1\nif x > 0 [ ] else [ ]", {})
	expect_errors(t, "ok = true\nif ok [ ]\nwhile not ok [ ]", {})
	got := check_text("x = 1\nif x [ ]")
	testing.expect_value(t, got.checked.diagnostics[0].args[3], "if x > 0 [ ]")
	got = check_text("s = \"a\"\nif s [ ]")
	testing.expect_value(t, got.checked.diagnostics[0].args[3], "if s is \"hello\" [ ]")
}

@(test)
test_counts_and_bounds_have_to_be_numbers :: proc(t: ^testing.T) {
	expect_errors(t, "repeat \"x\" [ ]", {.Wrong_Kind_Here})
	expect_errors(t, "for i from \"a\" to 3 [ ]", {.Wrong_Kind_Here})
	expect_errors(t, "for i from 1 to 3 by red [ ]", {.Wrong_Kind_Here})
	expect_errors(t, "every \"x\" seconds [ ]", {.Wrong_Kind_Here})
	expect_errors(t, "repeat 3 [ ]\nfor i from 1 to 3 by 2 [ ]", {})
}

@(test)
test_a_loop_variable_exists_only_inside_its_loop :: proc(t: ^testing.T) {
	expect_errors(t, "for i from 1 to 3 [ circle at i i radius 5 ]", {})
	expect_errors(t, "for i from 1 to 3 [ ]\ncircle at i 1 radius 2", {.Unknown_Name})
	// The same name may be used again by another loop.
	expect_errors(t, "for i from 1 to 3 [ ]\nfor i from 1 to 3 [ circle at i 1 radius 2 ]", {})
}

@(test)
test_for_each_gives_its_name_the_type_of_the_items :: proc(t: ^testing.T) {
	expect_errors(t, "ps = [ { 1, 2 } { 3, 4 } ]\nfor each p in ps [ circle at p radius 5 ]", {})
	expect_errors(t, "ps = [ { 1, 2 } { 3, 4 } ]\nfor each p in ps [ circle at p radius \"a\" ]", {.Wrong_Argument_Kind})
	expect_errors(t, "for each p in 5 [ ]", {.Wrong_Kind_Here})
}

@(test)
test_ui_blocks_and_their_widgets_are_checked :: proc(t: ^testing.T) {
	expect_errors(t, "ui [ label \"hi\" ]", {})
	expect_errors(t, "w = window size 400 300\nui w [ ]", {})
	expect_errors(t, "ui 3 [ ]", {.Wrong_Kind_Here})
	expect_errors(t, "ui [ if button \"go\" [ x = 1 ] ]\nx = 0", {})
	expect_types(t, "ui [ n = slider \"n\" 1 5 start 2\n  on_off = toggle \"t\" start true\n  hit = button \"b\" ]", "n: a number\non_off: true or false\nhit: true or false")
	expect_errors(t, "ui [ n = slider \"n\" 1 ]", {.Wrong_Argument_Count})
	expect_errors(t, "ui [ n = toggle \"t\" start 3 ]", {.Wrong_Argument_Kind})
	expect_types(t, "ui [ a = number \"n\" 1 5 start 2\n  b = textbox \"t\" start \"x\" lines 3\n  c = dropdown \"d\" [ \"a\" \"b\" ] start \"b\"\n  d = choice \"e\" [ \"a\" ]\n  progress 0.5\n  separator\n  tip \"hi\" ]", "a: a number\nb: text\nc: text\nd: text")
	expect_types(t, "ui [ c = colorpicker \"c\" start orange\n  k = knob \"k\" 0 1 start 0.5\n  r = range \"r\" 0 10 start 2 8\n  p = xypad \"p\" start 0.2 0.8\n  q = xypad \"q\" start { 0.1, 0.9 } ]", "c: a color\nk: a number\nr: a vector of 2 numbers\np: a vector of 2 numbers\nq: a vector of 2 numbers")
	expect_errors(t, "ui [ n = dropdown \"d\" 3 ]", {.Wrong_Argument_Kind})
	expect_errors(t, "ui [ x = separator ]", {.Value_Of_Nothing})
	expect_errors(t, "ui hide\nui show\nui key \"f1\"\nui [ if button \"x\" [ ui hide ] ]", {})
	expect_errors(t, "ui key 3", {.Wrong_Argument_Kind})
	expect_errors(t, "ui theme dark\nui theme light\nui theme system\nui [ if button \"x\" [ ui theme light ] ]", {})
	expect_errors(t, "ui theme drak", {.Unknown_Choice})
	expect_errors(t, "ui accent tomato\nui accent (rgb 10 20 30)\nui size 22\nui size 0\nui font \"Inter Bold\"\nui [ if button \"x\" [\n ui accent red\n ui size 30\n ui font \"Inter\"\n ] ]", {})
	expect_errors(t, "ui accent \"red\"", {.Wrong_Argument_Kind})
	expect_errors(t, "ui size \"big\"", {.Wrong_Argument_Kind})
	expect_errors(t, "ui font 3", {.Wrong_Argument_Kind})
	expect_errors(t, "size = 3\nfont = 4\naccent = 5\nprint (size + font + accent)", {}) // the words stay free as names
	expect_errors(t, "box at 0 0 0 size 10 as wireframe thickness 2 fill red\nsphere at 0 0 0 radius 5 as solid\nplane at 0 0 0 size 5 5 as wireframe\ncone at 0 0 0 radius 3 height 4 as wireframe\ncylinder at 0 0 0 radius 3 height 4 as wireframe\ncapsule at 0 0 0 radius 3 height 8 as wireframe\ntorus at 0 0 0 radius 8 tube 2 as wireframe\nicosphere at 0 0 0 radius 5 as wireframe\nmodel \"a.glb\" at 0 0 0 size 5 as wireframe thickness 1 fill gold", {}) // the model file is not looked for by the checker
	expect_errors(t, "box at 0 0 0 size 10 as dotted", {.Unknown_Choice})
	expect_errors(t, "model \"a.glb\" at 0 0 0 size 5 as dotted", {.Unknown_Choice})
	expect_errors(t, "theme = 3\nprint theme", {}) // the word stays free as a name
	expect_errors(t, "label = 3", {})
}

@(test)
test_draw_every_and_on_blocks_are_checked :: proc(t: ^testing.T) {
	expect_errors(t, "draw [ background 0\n  circle at mouse radius 20 ]", {})
	expect_errors(t, "draw 3 [ ]", {.Wrong_Kind_Here})
	expect_errors(t, "w = window size 400 300\ndraw w [ ]\non w receive m [ x = m ]\nx = 1", {})
	expect_errors(t, "on key 5 [ ]", {.Wrong_Kind_Here})
	expect_errors(t, "on mouse down [ circle at mouse radius 5 ]", {})
	expect_errors(t, "x = 3\non x receive m [ ]", {.Wrong_Kind_Here})
}

@(test)
test_with_checks_its_style_words :: proc(t: ^testing.T) {
	expect_errors(t, "with fill cyan thickness 2 [ circle at 1 2 radius 3 ]", {})
	expect_errors(t, "with fill \"a\" [ ]", {.Wrong_Argument_Kind})
	expect_errors(t, "glow = { fill: cyan }\nwith glow [ ]", {})
}

// ---- calls ----

@(test)
test_a_verb_group_picks_its_shape_by_count_then_kinds :: proc(t: ^testing.T) {
	expect_errors(t, "circle at 1 2 radius 3\ncircle at mouse radius 5\nx = mix 1 2 0.5\nc = mix red blue 0.5", {})
	expect_types(t, "x = mix 1 2 0.5\nc = mix red blue 0.5", "x: a number\nc: a color")
}

@(test)
test_the_wrong_number_of_arguments_names_what_the_verb_takes :: proc(t: ^testing.T) {
	got := check_text("dist 1")
	d := got.checked.diagnostics[0]
	testing.expect_value(t, d.id, Message_Id.Wrong_Argument_Count)
	testing.expect_value(t, d.args[1], "4 values (x1, y1, x2 and y2) or 2 values (a and b)")
	testing.expect_value(t, d.args[2], "1 value")
	testing.expect_value(t, d.args[3], "") // a number is not the vector the nearest shape starts with
	expect_errors(t, "background", {.Wrong_Argument_Count})
	expect_errors(t, "x = random", {.Missing_Required_Word, .Missing_Required_Word})
}

@(test)
test_the_wrong_kind_of_argument_names_the_parameter :: proc(t: ^testing.T) {
	got := check_text("rgb 100 \"two\" 50")
	d := got.checked.diagnostics[0]
	testing.expect_value(t, d.id, Message_Id.Wrong_Argument_Kind)
	testing.expect_value(t, d.args[1], "a number for `green`")
	testing.expect_value(t, d.args[2], "text")
	testing.expect_value(t, d.args[3], "rgb 100 0 50")
	// A grey number, a gradient list and a color all fit a color parameter.
	expect_errors(t, "fill 128\nfill [ red teal ]\nfill red\nbackground (gradient [ red teal ])", {})
	expect_errors(t, "fill \"red\"", {.Wrong_Argument_Kind})
}

@(test)
test_a_call_that_gives_nothing_cannot_be_a_value :: proc(t: ^testing.T) {
	expect_errors(t, "x = clear", {.Value_Of_Nothing})
	expect_errors(t, "x = circle at 1 2 radius 3", {.Value_Of_Nothing})
	expect_errors(t, "circle at (clear) 2 radius 3", {.Value_Of_Nothing})
}

@(test)
test_connecting_words_are_checked_for_kind_repeats_and_required_ones :: proc(t: ^testing.T) {
	expect_errors(t, "window size 800 600 at 100 100", {})
	expect_errors(t, "window size 800 600 at \"a\" 100", {.Wrong_Argument_Kind})
	expect_errors(t, "circle at 1 2 radius 3 fill red fill blue", {.Word_Twice})
	expect_errors(t, "x = random from 1", {.Missing_Required_Word})
	expect_errors(t, "x = random from 1 to 3", {})
	expect_errors(t, "circle at 1 2 radius 3 as center fill red", {})
	expect_errors(t, "fill [ red teal ] angle 90 as radial", {})
}

@(test)
test_words_where_a_call_takes_a_word_are_not_names :: proc(t: ^testing.T) {
	expect_errors(t, "caps round\njoins bevel", {})
	expect_errors(t, "x = noise 1 2 as simplex", {})
}

@(test)
test_a_picked_item_has_the_type_of_the_list :: proc(t: ^testing.T) {
	expect_types(t, "colours = [ red teal ]\nc = pick colours", "colours: a list of colors\nc: a color")
}

@(test)
test_a_window_is_a_value :: proc(t: ^testing.T) {
	expect_types(t, "w = window size 800 600", "w: a window")
}

@(test)
test_a_verb_taught_with_learn_is_not_checked_yet_but_its_calls_are_counted :: proc(t: ^testing.T) {
	expect_errors(t, "learn star size [ circle at 1 2 radius size ]\nstar 100", {})
	expect_errors(t, "learn star size [ ]\nstar 100 200", {.Unexpected_Token})
	got := check_text("learn star size [ ]\nstar")
	testing.expect_value(t, got.checked.diagnostics[0].id, Message_Id.Wrong_Argument_Count)
	// what is missing has no known kind, so there is no example that would be real code
	testing.expect_value(t, got.checked.diagnostics[0].args[3], "")
}

// ---- parse errors do not cascade ----

@(test)
test_a_sketch_with_parse_errors_is_still_checked_without_extra_noise :: proc(t: ^testing.T) {
	expect_errors(t, "circel 1 2 3\ncircle at 4 5 radius 6", {.Unknown_Word})
	expect_errors(t, "x = \ny = x", {.Nothing_After_Equals, .Unknown_Name})
}

// ---- the IR ----

@(test)
test_blocks_list_what_they_capture :: proc(t: ^testing.T) {
	got := check_text("a = 1\nb = 2\nrepeat 3 [ a = a + 1\n  for i from 1 to 2 [ b = b + i ] ]")
	repeat := got.checked.program.stmts[2].kind.(IR_Repeat)
	names := make([dynamic]string, context.temp_allocator)
	for s in repeat.body.captures {
		append(&names, s.name)
	}
	testing.expect_value(t, strings.join(names[:], ",", context.temp_allocator), "a,b")
	inner := repeat.body.stmts[1].kind.(IR_For)
	inner_names := make([dynamic]string, context.temp_allocator)
	for s in inner.body.captures {
		append(&inner_names, s.name)
	}
	// The loop's own variable is inside the block, so it is not captured.
	testing.expect_value(t, strings.join(inner_names[:], ",", context.temp_allocator), "b")
}

@(test)
test_calls_carry_the_shape_that_was_chosen :: proc(t: ^testing.T) {
	got := check_text("circle at mouse radius 5")
	call := got.checked.program.stmts[0].kind.(IR_Expr_Stmt).expr.kind.(IR_Call)
	testing.expect_value(t, call.shape, 1)
	testing.expect_value(t, call.verb.name, "circle")
	testing.expect_value(t, len(call.args), 2)
}

@(test)
test_checking_the_same_sketch_twice_gives_the_same_answer :: proc(t: ^testing.T) {
	text := "x = 10\ndraw [ circle at x x radius 5 ]\nfor i from 1 to 3 [ x = x + i ]\n"
	a, b := check_text(text), check_text(text)
	testing.expect_value(t, describe_names(a.checked, context.temp_allocator), describe_names(b.checked, context.temp_allocator))
	testing.expect_value(t, len(a.checked.diagnostics), len(b.checked.diagnostics))
	testing.expect_value(t, fmt.tprintf("%d", len(a.checked.program.stmts)), fmt.tprintf("%d", len(b.checked.program.stmts)))
}

@(test)
test_diagnostics_come_in_reading_order :: proc(t: ^testing.T) {
	got := check_text("x = yy\nz = 1 +\ny = \"a\" - 1")
	last := -1
	for d in got.checked.diagnostics {
		testing.expect(t, d.span.start >= last, "diagnostics must be in reading order")
		last = d.span.start
	}
}

// ---- records and lists (step 3b) ----

@(test)
test_a_record_literal_makes_a_shape_and_its_fields_have_types :: proc(t: ^testing.T) {
	expect_types(t, "ball = { pos: { 1, 2 }, size: 5, name: \"b\" }\nx = ball.pos\ny = ball.size\nz = ball.name", `
ball: a record with pos, size and name
x: a vector of 2 numbers
y: a number
z: text
`)
}

@(test)
test_a_field_assigned_anywhere_joins_the_shape_even_above :: proc(t: ^testing.T) {
	// The read is above the assignment; the field still exists (two passes).
	expect_errors(t, "ball = { x: 1 }\nc = ball.colour\nball.colour = red", {})
	expect_types(t, "ball = { x: 1 }\nball.colour = red\nc = ball.colour", "ball: a record with x and colour\nc: a color")
}

@(test)
test_a_field_nothing_ever_gives_is_an_error_with_a_suggestion :: proc(t: ^testing.T) {
	got := check_text("ball = { vel: 1 }\nx = ball.vell")
	d := got.checked.diagnostics[0]
	testing.expect_value(t, d.id, Message_Id.Unknown_Field)
	testing.expect_value(t, d.args[3], "x = ball.vel")
	expect_errors(t, "ball = { vel: 1 }\nball.vel = \"a\"", {.Wrong_Kind_Here})
}

@(test)
test_nested_fields_are_followed :: proc(t: ^testing.T) {
	expect_types(t, "b = { pos: { 1, 2 } }\nb.pos.x = 5\nq = b.pos.y", "b: a record with pos\nq: a number")
	expect_errors(t, "b = { pos: { 1, 2 } }\nb.pos.z = 5", {.Bad_Field})
	expect_errors(t, "b = { pos: { 1, 2 } }\nb.nope.x = 5", {.Unknown_Field})
	expect_errors(t, "nothing.x = 5", {.Unknown_Name})
}

@(test)
test_records_made_in_different_places_meet_in_one_list_with_all_the_fields :: proc(t: ^testing.T) {
	expect_types(t, "ps = []\nadd { a: 1 } to ps\nadd { b: 2 } to ps", "ps: a list of records with a and b")
	expect_errors(t, "ps = []\nadd { a: 1 } to ps\nadd { a: \"x\" } to ps", {.Kind_Conflict})
}

@(test)
test_a_list_that_starts_empty_learns_its_items_from_add :: proc(t: ^testing.T) {
	expect_types(t, "xs = []\nadd 1 to xs\nadd 2 to xs", "xs: a list of numbers")
	expect_errors(t, "xs = []\nadd 1 to xs\nadd \"a\" to xs", {.Wrong_Item_Kind})
	expect_errors(t, "xs = [ 1 2 ]\nremove \"a\" from xs", {.Wrong_Item_Kind})
	expect_errors(t, "add 1 to 5", {.Wrong_Argument_Kind})
}

@(test)
test_count_item_pick_and_copy_have_the_right_types :: proc(t: ^testing.T) {
	expect_types(t, "xs = [ 1 2 3 ]\nn = count xs\nfirst = item 1 of xs\nc = copy xs\nr = pick xs", `
xs: a list of numbers
n: a number
first: a number
c: a list of numbers
r: a number
`)
}

@(test)
test_list_verbs_check_their_block_with_it_and_result :: proc(t: ^testing.T) {
	expect_types(t, `
ps = [ { 1, 2 } { 3, 4 } ]
a = keep ps [ it.x > 1 ]
b = collect ps [ it.y * 2 ]
s = combine b from 0 [ result + it ]
f = find ps [ it.x is 3 ]
o = sort ps by [ it.y ]
`, `
ps: a list of vectors of 2 numbers
a: a list of vectors of 2 numbers
b: a list of numbers
s: a number
f: a vector of 2 numbers
o: a list of vectors of 2 numbers
`)
	expect_errors(t, "ps = [ 1 2 ]\nx = keep ps [ it ]", {.Block_Gives_Wrong_Kind})
	expect_errors(t, "ps = [ 1 2 ]\nx = skip ps [ it + 1 ]", {.Block_Gives_Wrong_Kind})
	expect_errors(t, "ps = [ 1 2 ]\nx = find ps [ it ]", {.Block_Gives_Wrong_Kind})
	expect_errors(t, "ps = [ 1 2 ]\nx = combine ps from \"a\" [ result + it ]", {})
	expect_errors(t, "ps = [ 1 2 ]\nx = combine ps from 0 [ \"a\" ]", {.Block_Gives_Wrong_Kind})
	expect_errors(t, "ps = [ red teal ]\nx = sort ps by [ it ]", {.Block_Gives_Wrong_Kind})
	expect_errors(t, "x = keep 5 [ it ]", {.Wrong_Argument_Kind})
}

@(test)
test_it_and_result_exist_only_inside_the_blocks_that_give_them :: proc(t: ^testing.T) {
	expect_errors(t, "x = it", {.It_Outside_Block})
	expect_errors(t, "ps = [ 1 ]\nx = keep ps [ result > 0 ]", {.It_Outside_Block})
	expect_errors(t, "ps = [ 1 ]\nx = combine ps from 0 [ result + it ]\ny = it", {.It_Outside_Block})
	expect_errors(t, "it = 3", {.Reserved_Name})
}

@(test)
test_a_list_cannot_change_while_for_each_walks_it :: proc(t: ^testing.T) {
	expect_errors(t, "ps = [ 1 2 ]\nfor each p in ps [ add p to ps ]", {.Changed_While_Walking})
	expect_errors(t, "ps = [ 1 2 ]\nfor each p in ps [ remove p from ps ]", {.Changed_While_Walking})
	expect_errors(t, "ps = [ 1 2 ]\nfor each p in ps [ ps = [] ]", {.Changed_While_Walking})
	// Another list, or a copy, is fine; so is changing it after the loop.
	expect_errors(t, "ps = [ 1 2 ]\nqs = []\nfor each p in ps [ add p to qs ]\nadd 3 to ps", {})
	expect_errors(t, "ps = [ 1 2 ]\nfor each p in copy ps [ add p to ps ]", {})
}

@(test)
test_the_loop_variable_of_for_each_is_a_record_with_the_fields_of_the_list :: proc(t: ^testing.T) {
	expect_errors(t, "ps = [ { x: 1 } ]\nfor each p in ps [ p.x = p.x + 1 ]", {})
	expect_errors(t, "ps = [ { x: 1 } ]\nfor each p in ps [ q = p.nope ]", {.Unknown_Field})
}

// ---- taught verbs (step 3b-2) ----

@(private = "file")
instances_of :: proc(got: Checked_Text, name: string) -> int {
	n := 0
	for inst in got.checked.program.instances {
		if inst.name == name && !inst.unused {
			n += 1
		}
	}
	return n
}

@(test)
test_a_taught_verb_takes_its_parameter_types_from_the_call :: proc(t: ^testing.T) {
	expect_types(t, "learn double n [ give n * 2 ]\na = double 21\nv = double { 1, 2 }", "a: a number\nv: a vector of 2 numbers")
	expect_errors(t, "learn show n [ circle at 1 2 radius n ]\nshow 5", {})
	expect_errors(t, "learn show n [ circle at 1 2 radius n ]\nshow \"a\"", {.Wrong_Argument_Kind})
}

@(test)
test_a_verb_is_checked_once_for_each_distinct_tuple_of_argument_types :: proc(t: ^testing.T) {
	got := check_text("learn double n [ give n * 2 ]\na = double 1\nb = double 2\nc = double { 1, 2 }")
	testing.expect_value(t, instances_of(got, "double"), 2)
	testing.expect_value(t, len(got.checked.diagnostics), 0)
}

@(test)
test_a_verb_used_with_two_record_shapes_gets_two_versions :: proc(t: ^testing.T) {
	got := check_text("learn step p [ p.pos = p.pos + p.vel ]\na = { pos: { 1, 2 }, vel: { 3, 4 }, name: \"a\" }\nb = { pos: { 1, 2 }, vel: { 3, 4 } }\nstep a\nstep b")
	testing.expect_value(t, instances_of(got, "step"), 2)
	testing.expect_value(t, len(got.checked.diagnostics), 0)
	// A record that lacks what the verb uses is the verb's mistake, reported where it is.
	expect_errors(t, "learn step p [ p.pos = p.pos + p.vel ]\nc = { pos: { 1, 2 } }\nstep c", {.Unknown_Field})
}

@(test)
test_a_verb_nobody_calls_is_still_checked :: proc(t: ^testing.T) {
	expect_errors(t, "learn lonely a [ x = nothing_here + 1 ]", {.Unknown_Name})
	expect_errors(t, "learn lonely a [ circle at 1 2 radius a ]", {})
	got := check_text("learn lonely a [ circle at 1 2 radius a ]")
	testing.expect_value(t, len(got.checked.program.instances), 1)
	testing.expect(t, got.checked.program.instances[0].unused)
}

@(test)
test_recursion_ends_and_settles_the_result_from_the_gives :: proc(t: ^testing.T) {
	expect_types(t, "learn fact n [\n  if n < 2 [ give 1 ]\n  give n * fact (n - 1)\n]\nx = fact 5", "x: a number")
	got := check_text("learn tree n [ if n > 0 [ circle at 1 2 radius n\n  tree (n - 1) ] ]\ntree 5")
	testing.expect_value(t, len(got.checked.diagnostics), 0)
	testing.expect_value(t, instances_of(got, "tree"), 1)
}

@(test)
test_names_made_inside_a_verb_are_local_and_top_level_names_are_changed :: proc(t: ^testing.T) {
	expect_types(t, "total = 0\nlearn add_up n [ total = total + n\n  scratch = n * 2 ]\nadd_up 5", "total: a number")
	// `scratch` does not exist outside the verb.
	expect_errors(t, "learn add_up n [ scratch = n * 2 ]\nadd_up 5\nx = scratch", {.Unknown_Name})
	expect_errors(t, "learn f n [ y = x ]\nf 1", {.Unknown_Name})
}

@(test)
test_a_verb_reads_top_level_names_given_further_down :: proc(t: ^testing.T) {
	expect_errors(t, "learn f n [ circle at n n radius size ]\nf 1\nsize = 5", {})
}

@(test)
test_defaults_with_words_are_typed_and_the_call_may_change_them :: proc(t: ^testing.T) {
	expect_errors(t, "learn star size with points 5 spin 0 [ repeat points [ circle at 1 2 radius size ]\n  turn spin ]\nstar 100\nstar 50 points 7 spin 15\nstar 1 spin 2", {})
	expect_errors(t, "learn star size with points 5 [ repeat points [ ] ]\nstar 100 points \"a\"", {.Wrong_Argument_Kind})
}

@(test)
test_a_verb_that_gives_has_to_give_on_every_path :: proc(t: ^testing.T) {
	expect_errors(t, "learn f n [ if n < 0 [ give 1 ] ]\nx = f 1", {.Give_Missing_On_Path})
	expect_errors(t, "learn f n [ if n < 0 [ stop ]\n  give n ]\nx = f 1", {.Give_Missing_On_Path})
	expect_errors(t, "learn f n [ if n < 0 [ give 1 ] else [ give 2 ] ]\nx = f 1", {})
	expect_errors(t, "learn f n [ if n < 0 [ give 1 ]\n  give 2 ]\nx = f 1", {})
	expect_errors(t, "learn f n [ repeat 3 [ give 1 ] ]\nx = f 1", {.Give_Missing_On_Path})
	expect_errors(t, "learn f n [ if n < 0 [ if n < 5 [ give 1 ] else [ give 2 ] ] else [ give 3 ] ]\nx = f 1", {})
}

@(test)
test_every_give_of_a_verb_gives_the_same_kind_of_value :: proc(t: ^testing.T) {
	expect_errors(t, "learn f n [ if n < 0 [ give 1 ] else [ give \"a\" ] ]\nx = f 1", {.Give_Kinds_Differ})
	expect_errors(t, "learn f n [ if n < 0 [ give { 1, 2 } ] else [ give { 3, 4, 5 } ] ]\nx = f 1", {.Give_Kinds_Differ})
	expect_errors(t, "learn f a b [ give { min: a, max: b } ]\nr = f 1 2\nlow = r.min", {})
}

@(test)
test_a_verb_with_and_without_give_is_used_the_right_way :: proc(t: ^testing.T) {
	expect_errors(t, "learn star size [ circle at 1 2 radius size ]\nx = star 3", {.Value_Of_Nothing})
	expect_errors(t, "learn double n [ give n * 2 ]\ndouble 3", {.Result_Dropped})
	got := check_text("learn double n [ give n * 2 ]\ndouble 3")
	testing.expect(t, !has_errors(got.checked.diagnostics))
	expect_errors(t, "learn star size [ circle at 1 2 radius size ]\nstar 3", {})
}

@(test)
test_a_constant_cannot_be_given_to_a_verb_that_changes_it :: proc(t: ^testing.T) {
	expect_errors(t, "learn recolor p [ p.red = 255 ]\nPALETTE = { red: 0 }\nrecolor PALETTE", {.Constant_Changed_By_Verb})
	expect_errors(t, "learn recolor p [ p.red = 255 ]\npalette = { red: 0 }\nrecolor palette", {})
	expect_errors(t, "learn fill_up xs [ add 1 to xs ]\nNUMBERS = [ 1 ]\nfill_up NUMBERS", {.Constant_Changed_By_Verb})
	// A constant given to a verb that only reads it is fine, and so is a copy.
	expect_errors(t, "learn show p [ circle at p.x p.x radius 5 ]\nP = { x: 1 }\nshow P", {})
	expect_errors(t, "learn recolor p [ p.red = 255 ]\nPALETTE = { red: 0 }\nrecolor (copy PALETTE)", {})
	// The change is passed along: a parameter handed on to a verb that changes it.
	expect_errors(t, "learn inner p [ p.red = 1 ]\nlearn outer q [ inner q ]\nPALETTE = { red: 0 }\nouter PALETTE", {.Constant_Changed_By_Verb})
}

@(test)
test_a_call_with_the_wrong_number_of_values_names_the_parameters :: proc(t: ^testing.T) {
	got := check_text("learn move_by dx dy [ move dx dy ]\nmove_by 5")
	d := got.checked.diagnostics[0]
	testing.expect_value(t, d.id, Message_Id.Wrong_Argument_Count)
	testing.expect_value(t, d.args[3], "")
}

@(test)
test_the_ir_of_a_call_points_at_its_version_and_the_body_has_its_gives :: proc(t: ^testing.T) {
	got := check_text("learn double n [ give n * 2 ]\nx = double 4")
	assign := got.checked.program.stmts[1].kind.(IR_Assign)
	call := assign.value.kind.(IR_Call)
	if testing.expect(t, call.instance != nil) {
		testing.expect_value(t, call.instance.name, "double")
		testing.expect(t, call.instance.gives)
		testing.expect_value(t, len(call.instance.params), 1)
		_, is_give := call.instance.body.stmts[0].kind.(IR_Give)
		testing.expect(t, is_give)
	}
}

@(test)
test_a_verb_taught_in_another_file_is_counted_but_not_checked :: proc(t: ^testing.T) {
	src := make_source("sketch.roci", "flock 1 2", 0, context.temp_allocator)
	extra := []Taught_Verb{{name = "flock", params = {"a", "b"}}}
	got := check(src, test_verbs(), extra, context.temp_allocator)
	testing.expect_value(t, len(got.diagnostics), 0)
	src2 := make_source("sketch.roci", "flock 1", 0, context.temp_allocator)
	got2 := check(src2, test_verbs(), extra, context.temp_allocator)
	testing.expect_value(t, got2.diagnostics[0].id, Message_Id.Wrong_Argument_Count)
}

// ---- messages between windows (step 3c) ----

@(test)
test_a_handler_gets_the_type_of_what_is_sent_to_its_window :: proc(t: ^testing.T) {
	expect_types(t, "w = window size 400 300\nsend w 5\non w receive m [ total = m + 1 ]\ntotal = 0", "w: a window\ntotal: a number")
	// The handler is above its sender: the first pass still finds the type.
	expect_types(t, "w = window size 400 300\non w receive m [ total = m + 1 ]\ntotal = 0\nsend w 5", "w: a window\ntotal: a number")
	expect_errors(t, "w = window size 400 300\nsend w \"calm\"\non w receive m [ total = m + 1 ]\ntotal = 0", {.Kind_Conflict})
}

@(test)
test_a_record_that_is_sent_reaches_the_handler_with_its_shape :: proc(t: ^testing.T) {
	expect_errors(t, "w = window size 400 300\nsend w { wind: 0.7 }\non w receive m [ speed = m.wind ]\nspeed = 0", {})
	expect_errors(t, "w = window size 400 300\nsend w { wind: 0.7 }\non w receive m [ speed = m.gust ]\nspeed = 0", {.Unknown_Field})
}

@(test)
test_different_kinds_sent_to_one_window_make_a_mixed_message :: proc(t: ^testing.T) {
	expect_errors(t, "w = window size 400 300\nsend w 1\nsend w \"calm\"\non w receive m [ x = m ]\nx = 0", {})
	expect_errors(t, "w = window size 400 300\nsend w [ \"palette\" 2 ]\non w receive m [ x = item 1 of m ]\nx = 0", {})
}

@(test)
test_two_windows_have_their_own_message_types :: proc(t: ^testing.T) {
	expect_errors(t, "a = window size 100 100\nb = window size 100 100\nsend a 1\nsend b \"x\"\non a receive m [ n = m + 1 ]\non b receive m [ s = m + \"!\" ]\nn = 0\ns = \"\"", {})
	expect_errors(t, "a = window size 100 100\nb = window size 100 100\nsend a 1\nsend b \"x\"\non b receive m [ n = m + 1 ]\nn = 0", {.Kind_Conflict})
}

@(test)
test_a_send_to_something_that_is_not_a_window_is_an_error :: proc(t: ^testing.T) {
	expect_errors(t, "send nowhere 5", {.Unknown_Name})
	expect_errors(t, "x = 3\nsend x 5", {.Wrong_Argument_Kind})
	expect_errors(t, "w = window size 100 100\nsend w", {.Wrong_Argument_Count})
}

@(test)
test_a_send_to_a_window_in_a_list_reaches_every_handler :: proc(t: ^testing.T) {
	expect_errors(t, "w = window size 100 100\nv = window size 100 100\nsend (pick [ v w ]) 5\non w receive m [ n = m + 1 ]\nn = 0", {})
}

// ---- hints (step 3c) ----

@(test)
test_changing_a_shared_list_or_record_gets_a_hint :: proc(t: ^testing.T) {
	got := check_text("ball = { x: 1 }\nother = ball\nother.x = 5")
	if testing.expect_value(t, len(got.checked.diagnostics), 1) {
		d := got.checked.diagnostics[0]
		testing.expect_value(t, d.id, Message_Id.Shared_Change)
		testing.expect_value(t, d.args[0], "other")
		testing.expect_value(t, d.args[1], "ball")
		testing.expect_value(t, d.args[3], "other = copy ball")
		testing.expect(t, !has_errors(got.checked.diagnostics), "a hint does not stop a sketch")
	}
	// Through the other name too, and for a list changed with `add`.
	expect_errors(t, "ball = { x: 1 }\nother = ball\nball.x = 5", {.Shared_Change})
	expect_errors(t, "xs = [ 1 ]\nys = xs\nadd 2 to ys", {.Shared_Change})
}

@(test)
test_a_plain_assignment_that_is_never_changed_or_is_copied_stays_quiet :: proc(t: ^testing.T) {
	expect_errors(t, "ball = { x: 1 }\nother = ball\ny = other.x", {})
	expect_errors(t, "ball = { x: 1 }\nother = copy ball\nother.x = 5", {})
	expect_errors(t, "a = 1\nb = a\nb = 5", {})
	// Numbers are copied, so changing one does not change the other.
	expect_errors(t, "v = { 1, 2 }\nw = v\nw.x = 5", {})
}

@(test)
test_a_name_that_hides_a_top_level_name_gets_a_warning :: proc(t: ^testing.T) {
	got := check_text("size = 10\nlearn star size [ circle at 1 2 radius size ]\nstar 5")
	if testing.expect_value(t, len(got.checked.diagnostics), 1) {
		d := got.checked.diagnostics[0]
		testing.expect_value(t, d.id, Message_Id.Name_Hides)
		testing.expect_value(t, d.args[3], "learn star size2 [ circle at 1 2 radius size ]")
		testing.expect(t, !has_errors(got.checked.diagnostics))
	}
	expect_errors(t, "i = 3\nfor i from 1 to 3 [ ]", {.Name_Hides})
	expect_errors(t, "p = 1\nfor each p in [ 1 2 ] [ ]", {.Name_Hides})
	expect_errors(t, "points = 3\nlearn star size with points 5 [ circle at 1 2 radius size ]\nstar 1", {.Name_Hides})
	expect_errors(t, "learn star n [ circle at 1 2 radius n ]\nstar 1", {})
	expect_errors(t, "for i from 1 to 3 [ ]\nfor i from 1 to 3 [ ]", {})
}

// ---- geometry written with labels ----

@(test)
test_a_labelled_call_builds_the_arguments_in_input_order :: proc(t: ^testing.T) {
	got := check_text("circle radius 5 at 1 2")
	call := got.checked.program.stmts[0].kind.(IR_Expr_Stmt).expr.kind.(IR_Call)
	testing.expect_value(t, len(got.checked.diagnostics), 0)
	testing.expect_value(t, call.shape, 0)
	if testing.expect_value(t, len(call.args), 3) {
		testing.expect_value(t, call.args[0].kind.(IR_Number).value, 1)
		testing.expect_value(t, call.args[1].kind.(IR_Number).value, 2)
		testing.expect_value(t, call.args[2].kind.(IR_Number).value, 5)
	}
	vector := check_text("circle at mouse radius 5")
	testing.expect_value(t, vector.checked.program.stmts[0].kind.(IR_Expr_Stmt).expr.kind.(IR_Call).shape, 1)
}

@(test)
test_a_vector_and_two_numbers_mix_in_one_call :: proc(t: ^testing.T) {
	// The two numbers become the vector the shape takes, so the call has the vector form.
	cases := []string{"rect at mouse size 80 40", "rect at 10 20 size { 80, 40 }", "ellipse at mouse size 80 40", "line from mouse to 10 20", "line from 10 20 to mouse"}
	for text in cases {
		got := check_text(text)
		if !testing.expectf(t, len(got.checked.diagnostics) == 0, "`%s` gave a message", text) {
			continue
		}
		call := got.checked.program.stmts[0].kind.(IR_Expr_Stmt).expr.kind.(IR_Call)
		testing.expectf(t, call.shape == 1 && len(call.args) == 2, "`%s` has the vector form", text)
	}
	packed := check_text("rect at mouse size 80 40")
	size := packed.checked.program.stmts[0].kind.(IR_Expr_Stmt).expr.kind.(IR_Call).args[1]
	testing.expect_value(t, len(size.kind.(IR_Vector).items), 2)
	testing.expect_value(t, span_text(packed.src, size.span), "80 40")
	// Only two numbers make a vector, and only where the form takes one.
	expect_errors(t, "rect at mouse size 80", {.Wrong_Argument_Kind})
	expect_errors(t, "rect at mouse size 80 40 10", {.Unexpected_Token})
	expect_errors(t, "rect at mouse size \"a\" 40", {.Wrong_Argument_Kind})
	expect_errors(t, "circle at mouse radius 1 2", {.Unexpected_Token})
}

@(test)
test_every_geometry_verb_has_a_labelled_form_that_checks :: proc(t: ^testing.T) {
	expect_errors(t, `
circle at 1 2 radius 3
circle at mouse radius 3
ellipse at 1 2 size 3 4
ellipse at mouse size { 3, 4 }
rect at 1 2 size 3 4
rect at mouse size { 3, 4 } fill red
square at 1 2 size 3
square at mouse size 3
line from 1 2 to 3 4
line from mouse to pmouse
point at 1 2
point at mouse
arc at 1 2 size 3 4 from 5 to 6
triangle { 0, 0 } { 5, 0 } { 2, 4 }
quad { 0, 0 } { 5, 0 } { 5, 5 } { 0, 5 }
w = window size 800 600 at 10 10 title "x"
`, {})
}

@(test)
test_a_positional_geometry_call_says_how_to_write_it_with_labels :: proc(t: ^testing.T) {
	cases := [][2]string{
		{"circle 100 100 50 fill red", "circle at 100 100 radius 50 fill red"},
		{"circle mouse 5", "circle at mouse radius 5"},
		{"rect 1 2 3 4", "rect at 1 2 size 3 4"},
		{"line 0 0 10 10", "line from 0 0 to 10 10"},
		{"point 3 4", "point at 3 4"},
		{"square 1 2 3", "square at 1 2 size 3"},
		{"arc 1 2 3 4 5 6", "arc at 1 2 size 3 4 from 5 to 6"},
		{"w = window 800 600", "w = window size 800 600"},
		{"clip 1 2 3 4", "clip at 1 2 size 3 4"},
	}
	for c in cases {
		got := check_text(c[0])
		if testing.expectf(t, len(got.checked.diagnostics) >= 1, "`%s` gave no message", c[0]) {
			d := got.checked.diagnostics[0]
			testing.expectf(t, d.id == .Labels_Needed, "`%s`: %v", c[0], d.id)
			testing.expect_value(t, d.args[3], c[1])
		}
	}
}

@(test)
test_a_missing_or_wrong_label_names_what_is_needed :: proc(t: ^testing.T) {
	expect_errors(t, "circle at 1 2", {.Missing_Required_Word})
	expect_errors(t, "circle radius 3", {.Missing_Required_Word})
	expect_errors(t, "circle", {.Missing_Required_Word})
	expect_errors(t, "rect at 1 2", {.Missing_Required_Word})
	expect_errors(t, "circle at 1 2 radius \"a\"", {.Wrong_Argument_Kind})
	expect_errors(t, "circle at 1 radius 5", {.Wrong_Argument_Kind})
	expect_errors(t, "rect at 1 2 size 3", {.Wrong_Argument_Kind})
	expect_errors(t, "circle at 1 2 radius 3 at 4 5", {.Word_Twice})
	expect_errors(t, "x = circle at 1 2 radius 3", {.Value_Of_Nothing})
	// What else the call says is still read.
	expect_errors(t, "circle at yy 1 radius 2 fill zz", {.Unknown_Name, .Unknown_Name})
	got := check_text("circle at 1 2")
	testing.expect_value(t, got.checked.diagnostics[0].args[3], "circle at 1 2 radius 0")
	bare := check_text("circle")
	testing.expect_value(t, bare.checked.diagnostics[0].args[3], "circle at 0 0 radius 0")
}

@(test)
test_a_triangle_or_quad_is_written_with_vectors_only :: proc(t: ^testing.T) {
	got := check_text("quad 0 0 5 0 5 5 0 5")
	if testing.expect(t, len(got.checked.diagnostics) > 0) {
		d := got.checked.diagnostics[0]
		testing.expect_value(t, d.id, Message_Id.Wrong_Argument_Kind)
		testing.expect_value(t, d.args[3], "quad { 0, 0 } { 5, 0 } { 5, 5 } { 0, 5 }")
	}
	expect_errors(t, "triangle 0 0 5 0 2 4", {.Wrong_Argument_Kind})
}

@(test)
test_a_window_takes_its_title_in_the_call_and_set_changes_it_later :: proc(t: ^testing.T) {
	expect_types(t, "w = window size 800 600 title \"garden\"\nset w title \"new\"\ntitle \"current\"", "w: a window")
	expect_errors(t, "title 5", {.Wrong_Argument_Kind})
	expect_errors(t, "window size 800 600 title 5", {.Wrong_Argument_Kind})
}

@(test)
test_commas_between_the_values_of_a_label_are_one_error_with_the_fix :: proc(t: ^testing.T) {
	got := check_text("circle at 100, 100 radius 50")
	d := got.checked.diagnostics[0]
	testing.expect_value(t, d.id, Message_Id.Comma_In_Call)
	testing.expect_value(t, d.args[1], "circle at 100 100 radius 50")
}

@(test)
test_the_call_parentheses_example_uses_labels_for_geometry :: proc(t: ^testing.T) {
	got := check_text("circle(100, 100, 50)")
	testing.expect_value(t, got.checked.diagnostics[0].id, Message_Id.Call_Parentheses)
	testing.expect_value(t, got.checked.diagnostics[0].args[0], "circle at 100 100 radius 50")
}

@(test)
test_an_event_can_name_its_window_first :: proc(t: ^testing.T) {
	expect_errors(t, "w = window size 400 300\non w key \"a\" [ circle at mouse radius 5 ]\non w mouse down [ ]", {})
	expect_errors(t, "x = 3\non x mouse down [ ]", {.Wrong_Kind_Here})
	expect_errors(t, "w = window size 400 300\non w key 5 [ ]", {.Wrong_Kind_Here})
	expect_errors(t, "w = window size 400 300\non w nothing [ ]", {.Unknown_Event})
}

@(test)
test_a_field_that_starts_from_its_own_zero_has_a_kind :: proc(t: ^testing.T) {
	expect_types(t, "ball = { a: 7 }\ndraw [\n  ball.b = ball.b + 2\n  print ball.b\n]", "ball: a record with a and b")
}

@(test)
test_random_given_a_list_suggests_pick_built_from_the_line :: proc(t: ^testing.T) {
	parsed := check_text("colors = [ red teal ]\nbackground (random colors)\n")
	found := false
	for d in parsed.checked.diagnostics {
		if d.id == .Wrong_Argument_Kind {
			found = true
			testing.expect_value(t, d.args[3], "background (pick colors)")
		}
	}
	testing.expect(t, found)
}

@(test)
test_a_window_has_properties_that_can_be_read :: proc(t: ^testing.T) {
	expect_types(t, "w = window size 800 600\nsize_now = w.width + w.height\nname = w.title\nplace = w.at\nm = w.mouse\nfull = w.fullscreen", "w: a window\nsize_now: a number\nname: text\nplace: a vector of 2 numbers\nm: a vector of 2 numbers\nfull: true or false")
	expect_errors(t, "w = window size 800 600\ncircle at w.mouse radius w.width", {})
}

@(test)
test_a_property_a_window_does_not_have_names_the_ones_it_has :: proc(t: ^testing.T) {
	expect_errors(t, "w = window size 800 600\nx = w.widht", {.Bad_Field})
	parsed := check_text("w = window size 800 600\nx = w.widht\n")
	for d in parsed.checked.diagnostics {
		if d.id == .Bad_Field {
			testing.expect(t, strings.contains(d.args[2], "width, height, title, at, mouse, fullscreen, resizable"))
			testing.expect_value(t, d.args[3], "x = w.width")
		}
	}
}

@(test)
test_a_windows_properties_are_changed_with_set_and_assigning_them_teaches_it :: proc(t: ^testing.T) {
	expect_errors(t, "w = window size 800 600\nset w width 100 title \"new\" at { 10, 20 } resizable false size 400 300", {})
	expect_errors(t, "w = window size 800 600\nset w alpha 50 smallest 100 100 maximized true", {})
	expect_errors(t, "w = window size 800 600\nw.width = 100", {.Set_Window})
	expect_errors(t, "w = window size 800 600\nw.mouse = { 1, 2 }", {.Bad_Field})
	expect_errors(t, "w = window size 800 600\nset w width \"wide\"", {.Wrong_Argument_Kind})
	expect_errors(t, "w = window size 800 600\nw.widht = 1", {.Bad_Field})
	expect_errors(t, "set 5 width 100", {.Wrong_Argument_Kind})
	expect_errors(t, "w = window size 800 600\nset w mouse 1", {.Unexpected_Token})
}

@(test)
test_shuffle_gives_a_list_of_the_same_kind_and_needs_a_list :: proc(t: ^testing.T) {
	expect_types(t, "xs = [ red teal ]\nys = shuffle xs", "xs: a list of colors\nys: a list of colors")
	expect_errors(t, "x = shuffle 3", {.Wrong_Argument_Kind})
}

@(test)
test_a_window_can_be_made_fixed_and_asked_whether_it_is :: proc(t: ^testing.T) {
	expect_errors(t, "w = window size 300 200 resizable false\nr = w.resizable\nset w resizable true\nif r [ quit ]", {})
	expect_errors(t, "w = window size 300 200 resizable 3", {.Wrong_Argument_Kind})
	expect_types(t, "w = window size 300 200 resizable false\nr = w.resizable", "w: a window\nr: true or false")
}

@(test)
test_the_other_window_words_check_and_a_name_like_them_is_still_a_name :: proc(t: ^testing.T) {
	expect_errors(t, "w = window size 300 200 bordered false topmost true smallest 100 100 largest 800 600 ratio 1.5 alpha 80 focusable false visible true fullscreen false grab false modal false", {})
	expect_errors(t, "main = window size 800 600\nd = window size 100 100 parent main modal true", {})
	expect_errors(t, "ratio = 0.5\nvisible = true\nparent = 3\ncircle at 1 1 radius ratio", {})
}

// `fps` is the measured rate as a value, a word of `window` and `set` that limits it, and a property of a window.
@(test)
test_fps_limits_a_window_and_is_still_the_rate_where_a_value_is_due :: proc(t: ^testing.T) {
	expect_errors(t, "w = window size 720 1280 fps 60", {})
	expect_errors(t, "w = window size 300 200 title \"slow\" fps 30 resizable false", {})
	expect_errors(t, "w = window size 300 200\nset w fps 30\nset w fps 0 title \"free\"", {})
	expect_types(t, "w = window size 300 200 fps 30\nlimit = w.fps\nnow = fps", "w: a window\nlimit: a number\nnow: a number")
	expect_errors(t, "circle at 1 1 radius fps", {})
	expect_errors(t, "text \"{round fps} a second\" at 10 10", {})
	expect_errors(t, "print fps", {})
	expect_errors(t, "learn show fps [ print fps ]\nshow 3", {})
}

@(test)
test_a_gradient_list_holds_colours_and_a_list_of_a_list_is_taught :: proc(t: ^testing.T) {
	for ok in ([]string{
		"colours = [ red teal ]\nbackground colours as conic angle 45",
		"background [ red teal ]",
		"fill [ 0 255 ]",
		"stroke [ #ff0000 (rgb 1 2 3) blue ]",
		"c = [ red teal ]\ng = gradient c angle 90\nfill g",
		"x = 1\ncircle at 1 1 radius 5 fill [ red (rgb x 2 3) ]",
	}) {
		expect_errors(t, ok, {})
	}
	for bad in ([]string{
		"colours = [ red teal ]\nbackground [colours] as conic angle 45",
		"colours = [ red teal ]\nfill [colours]",
		"colours = [ red teal ]\nstroke [colours]",
		"colours = [ red teal ]\ng = gradient [colours]",
		"fill [ \"red\" \"teal\" ]",
		"fill [ true false ]",
		"circle at 1 1 radius 5 fill [ { 1, 2 } { 3, 4 } ]",
	}) {
		got := check_text(bad)
		found := false
		for d in got.checked.diagnostics {
			found ||= d.id == .Colours_Expected
		}
		testing.expectf(t, found, "`%s` should say a gradient is a list of colors", bad)
	}
}

@(test)
test_pressed_and_held_are_true_or_false_and_the_rounding_verbs_take_a_number :: proc(t: ^testing.T) {
	expect_errors(t, "if pressed [ circle at mouse radius 5 ]", {})
	expect_types(t, "a = pressed\nb = held \"space\"\nc = round 2.5\nd = floor mouse.x\ne = ceil 1", "a: true or false\nb: true or false\nc: a number\nd: a number\ne: a number")
	expect_errors(t, "x = held 5", {.Wrong_Argument_Kind})
	expect_errors(t, "x = floor \"a\"", {.Wrong_Argument_Kind})
	expect_errors(t, "pressed = 3", {})
	expect_errors(t, "round = 3", {})
	// `round` is a verb, and still the word of caps and joins.
	expect_errors(t, "caps round\njoins round\nx = round 1.5", {})
}

// ---- collision shapes ----

@(test)
test_a_record_is_the_shape_its_fields_are_written_with :: proc(t: ^testing.T) {
	Case :: struct {
		names: []string,
		class: Shape_Class,
	}
	cases := []Case{
		{{"pos", "radius"}, .Circle},
		{{"pos", "radius", "size"}, .Circle}, // a radius makes it round
		{{"pos", "size"}, .Box},
		{{"pos", "size", "angle", "vel"}, .Box},
		{{"from", "to"}, .Segment},
		{{"points"}, .Polygon},
		{{"pos"}, .None},
		{{"vel"}, .None},
		{nil, .None},
		{{"from"}, .None},
		{{"to"}, .None},
		{{"from", "to", "pos"}, .None},
		{{"points", "from"}, .None},
		{{"points", "pos"}, .None},
	}
	for c in cases {
		class, problem := shape_class(c.names)
		testing.expectf(t, class == c.class, "%v gave %v", c.names, class)
		testing.expectf(t, (class == .None) == (problem != ""), "%v: %q", c.names, problem)
	}
}

@(test)
test_collision_verbs_check_their_shapes :: proc(t: ^testing.T) {
	BALL :: "ball = { pos: { 1, 2 }, radius: 3 }\n"
	expect_errors(t, BALL + "print (touching ball ball)", {})
	expect_errors(t, BALL + "print (touching ball { 5, 5 })", {})
	expect_errors(t, BALL + "print (inside mouse ball)", {})
	expect_errors(t, BALL + "c = contact ball ball\nprint c.depth\nprint c.normal.x", {})
	expect_errors(t, BALL + "walls = [ { from: { 0, 0 }, to: { 9, 0 } } ]\nh = cast { from: { 0, 0 }, to: { 0, 9 } } walls\nprint h.item.from", {})
	expect_errors(t, "b = { pos: { 1, 2 } }\nprint (touching b b)", {.Not_A_Shape, .Not_A_Shape})
	expect_errors(t, "print (touching 1 { 1, 1 })", {.Not_A_Shape})
	expect_errors(t, BALL + "print (count (hits ball [ 1 2 ]))", {.Not_A_Shape})
	expect_errors(t, BALL + "h = cast ball [ ball ]", {.Not_A_Shape})
	// A value whose kind is only known while the sketch runs is taken on trust.
	expect_errors(t, "learn test a b [ give touching a b ]", {})
}

@(test)
test_outline_gives_the_corners_of_a_picture_as_a_shape_of_points :: proc(t: ^testing.T) {
	PHOTO :: "photo = load \"ship.png\"\n"
	expect_errors(t, PHOTO + "corners = outline photo\nfirst = item 1 of corners\nprint first.x", {})
	expect_errors(t, PHOTO + "hull = { points: outline photo at { 10, 20 } size 40 30 alpha 20 }\nprint (touching { 5, 5 } hull)", {})
	expect_errors(t, PHOTO + "hull = { points: outline photo at 10 20 }\nprint (touching { 5, 5 } hull)", {})
	// Not a picture, an unknown word, and a list of numbers where corners are wanted.
	expect_errors(t, "print (count (outline 5))", {.Wrong_Argument_Kind})
	expect_errors(t, PHOTO + "x = outline photo wide 3", {.Unknown_Option})
}

@(test)
test_blend_and_clip_are_checked_like_the_other_style_words :: proc(t: ^testing.T) {
	expect_errors(t, "blend add\nblend multiply\nblend normal", {})
	expect_errors(t, "circle at 1 1 radius 1 blend add\nrect at 1 1 size 2 2 blend screen\ntext \"a\" at 0 0 blend subtract", {})
	expect_errors(t, "photo = load \"a.png\"\nimage photo at 0 0 blend lighten", {})
	expect_errors(t, "with blend add [ circle at 1 1 radius 1 ]\nwith fill red blend subtract [ circle at 1 1 radius 1 ]", {})
	expect_errors(t, "clip at 1 2 size 3 4\nclip at { 1, 2 } size { 3, 4 }\nclip at { 1, 2 } size 3 4\nno clip", {})
	// A word that is no blend: said with the words there are, in each of the places.
	expect_errors(t, "blend glow", {.Unknown_Choice})
	expect_errors(t, "circle at 1 1 radius 1 blend sub", {.Unknown_Choice})
	expect_errors(t, "with blend glow [ circle at 1 1 radius 1 ]", {.Unknown_Choice})
	// A number where the word goes, and a clip that is missing its size.
	expect_errors(t, "blend 5", {.Wrong_Argument_Kind})
	expect_errors(t, "clip at 1 2", {.Missing_Required_Word})
}

@(test)
test_the_pixel_verbs_are_checked_for_their_words_and_what_they_give :: proc(t: ^testing.T) {
	PHOTO :: "photo = load \"a.png\"\n"
	expect_errors(t, PHOTO + "c = pixel photo at 3 4\nprint c.r\nd = pixel photo at { 3, 4 }\nfill c", {})
	expect_errors(t, PHOTO + "colors = pixels photo\nfirst = item 1 of colors\nfill first\nprint (count colors)", {})
	expect_errors(t, "p = picture from [ red green ] size 2 1\nimage p at 0 0", {})
	expect_errors(t, "colors = [ red blue ]\np = picture from colors size 2 1\nq = picture from [ 10 200 ] size { 2, 1 }", {})
	expect_errors(t, PHOTO + "a = crop photo at 1 2 size 3 4\nb = resize photo size 10 0\nc = resize photo size 10 10 as nearest\nd = filter photo as blur by 3\ne = mask photo by a\nimage a at 0 0", {})
	expect_errors(t, PHOTO + "image (filter photo as gray) at 0 0", {})
	for word in ([?]string{"gray", "invert", "threshold", "posterize", "blur", "edges", "pixelate"}) {
		expect_errors(t, strings.concatenate({PHOTO, "x = filter photo as ", word}, context.temp_allocator), {})
	}
	// The words that are not there, and the ones that have to be.
	expect_errors(t, PHOTO + "x = filter photo as sepia", {.Unknown_Choice})
	expect_errors(t, PHOTO + "x = resize photo size 5 5 as soft", {.Unknown_Choice})
	expect_errors(t, PHOTO + "x = filter photo", {.Missing_Required_Word})
	expect_errors(t, PHOTO + "x = pixel photo", {.Missing_Required_Word})
	expect_errors(t, PHOTO + "x = crop photo at 1 2", {.Missing_Required_Word})
	expect_errors(t, PHOTO + "x = resize photo", {.Missing_Required_Word})
	expect_errors(t, PHOTO + "x = mask photo", {.Missing_Required_Word})
	expect_errors(t, "x = picture size 2 2", {.Missing_Required_Word})
	// What they take is a picture, and a list of colors is only colors.
	expect_errors(t, "x = pixel 5 at 1 1", {.Wrong_Argument_Kind})
	expect_errors(t, PHOTO + "x = picture from [ \"a\" \"b\" ] size 2 1", {.Colours_Expected})
	expect_errors(t, PHOTO + "x = mask photo by 5", {.Wrong_Argument_Kind})
	// A color from `pixel` is a color, so it cannot be used as a number.
	expect_errors(t, PHOTO + "c = pixel photo at 1 1\nprint (c + 1)", {.Operator_Types})
}

@(test)
test_a_list_may_hold_shapes_of_different_kinds :: proc(t: ^testing.T) {
	// The records merge into one shape with every field, and each stays the shape
	// its own braces make it.
	text := "walls = [ { from: { 0, 0 }, to: { 9, 0 } } { pos: { 5, 5 }, radius: 2 } { pos: { 1, 1 }, size: { 2, 2 } } { points: [ { 0, 0 } { 1, 0 } { 0, 1 } ] } ]\nprint (count (hits { 1, 1 } walls))"
	expect_errors(t, text, {})
	// One that is no shape among them is still found.
	expect_errors(t, "walls = [ { from: { 0, 0 }, to: { 9, 0 } } { pos: { 5, 5 } } ]\nprint (count (hits { 1, 1 } walls))", {.Not_A_Shape})
}

@(test)
test_a_field_given_later_does_not_change_what_shape_a_record_is :: proc(t: ^testing.T) {
	// The braces decide: written with `pos` alone, it is no shape, even with a radius later.
	expect_errors(t, "b = { pos: { 1, 2 } }\nb.radius = 3\nprint (touching b b)", {.Not_A_Shape, .Not_A_Shape})
}

// ---- tween ----

@(test)
test_a_tween_needs_a_place_that_lasts_and_a_value_of_its_kind :: proc(t: ^testing.T) {
	expect_errors(t, "x = 0\ntween x to 5 over 1", {})
	expect_errors(t, "b = { pos: { 1, 2 } }\ntween b.pos to { 3, 4 } over 1 as out", {})
	expect_errors(t, "p = { 1, 2 }\ntween p.x to 3 over 1", {})
	expect_errors(t, "c = red\ntween c to blue over 1", {})
	expect_errors(t, "balls = [ { pos: { 1, 2 } } ]\nfor each b in balls [ tween b.pos to { 0, 0 } over 1 ]", {})
	expect_errors(t, "learn stroll [\n  n = 5\n  tween n to 1 over 1\n]", {.Tween_Place})
	expect_errors(t, "learn stroll v [\n  tween v.x to 1 over 1\n]\nstroll { 1, 2 }", {.Tween_Place})
	expect_errors(t, "SPEED = 1\ntween SPEED to 2 over 1", {.Constant_Changed})
	expect_errors(t, "name = \"a\"\ntween name to \"b\" over 1", {.Tween_Place})
	expect_errors(t, "tween (1 + 2) to 3 over 1", {.Tween_Place})
	expect_errors(t, "v = { 1, 2 }\ntween v to 5 over 1", {.Wrong_Argument_Kind})
	expect_errors(t, "x = 0\ntween x to 5 over 1 as bounc", {.Unknown_Choice})
}

// ---- tables ----

@(test)
test_a_table_holds_one_kind_of_value_under_text_names :: proc(t: ^testing.T) {
	expect_types(t, "counts = table\nput counts \"cat\" 3\nn = get counts \"cat\"\nk = keys counts\nc = count counts", "counts: a table of numbers\nn: a number\nk: a list of text\nc: a number")
	expect_errors(t, "counts = table\nput counts \"cat\" 3\nput counts \"dog\" \"many\"", {.Wrong_Argument_Kind})
	expect_errors(t, "counts = table\nput counts 5 3", {.Wrong_Argument_Kind})
	expect_errors(t, "counts = table\nremove 5 from counts", {.Wrong_Argument_Kind})
	expect_errors(t, "counts = table\nfor each n in counts [ print n ]", {.Wrong_Kind_Here})
	expect_errors(t, "x = get [ 1 2 ] \"a\"", {.Wrong_Argument_Kind})
	expect_errors(t, "add 3 to 7", {.Wrong_Argument_Kind})
	// A table read before anything is put in it still gets a type from its use.
	expect_errors(t, "learn total t [ give (get t \"a\") + 1 ]\ncounts = table\nput counts \"a\" 2\nprint (total counts)", {})
}

@(test)
test_a_constant_list_or_table_never_changes :: proc(t: ^testing.T) {
	expect_errors(t, "COLOURS = [ red teal ]\nadd green to COLOURS", {.Constant_Changed})
	expect_errors(t, "COLOURS = [ red teal ]\nremove red from COLOURS", {.Constant_Changed})
	expect_errors(t, "NAMES = table\nput NAMES \"a\" 1", {.Constant_Changed})
	expect_errors(t, "COLOURS = [ red teal ]\nmine = copy COLOURS\nadd green to mine", {})
}

// ---- fingers ----

@(test)
test_a_finger_is_a_record_and_touches_a_list_of_them :: proc(t: ^testing.T) {
	expect_types(t, "marks = []\non touch down [ add finger to marks ]\ndraw [ n = count touches ]", "marks: a list of records with id, pos, start and pressure\nn: a number")
	expect_types(t, "on touch up [ moved = finger.pos - finger.start ]\ndraw [ for each f in touches [ p = f.pressure ] ]", "moved: a vector of 2 numbers\np: a number")
	// A finger met in a list with a record of its own fields is one shape.
	expect_types(t, "marks = [ { id: 0, pos: { 1, 2 }, start: { 1, 2 }, pressure: 1 } ]\non touch down [ add finger to marks ]", "marks: a list of records with id, pos, start and pressure")
	expect_errors(t, "on touch down [ x = finger.place ]", {.Unknown_Field})
}

@(test)
test_finger_means_something_only_in_a_touch_block :: proc(t: ^testing.T) {
	expect_errors(t, "x = finger.pos", {.Finger_Outside_Touch})
	expect_errors(t, "draw [ circle at finger.pos radius 5 ]", {.Finger_Outside_Touch})
	expect_errors(t, "on mouse down [ x = finger.id ]", {.Finger_Outside_Touch})
	expect_errors(t, "learn mark [ x = finger.id ]\non touch down [ mark ]", {.Finger_Outside_Touch})
	expect_types(t, "learn mark f [ give f.id ]\non touch down [ x = mark finger ]", "x: a number")
	got := check_text("draw [\n  circle at finger.pos radius 5\n]")
	testing.expect_value(t, got.checked.diagnostics[0].args[3], "on touch down [ circle at finger.pos radius 5 ]")
	// `finger` and `touches` are built-in names, and the old `on touch` is no event.
	expect_errors(t, "finger = 1", {})
	expect_errors(t, "on touch [ ]", {.Unknown_Event})
}

// ---- optimisation passes ----

@(test)
test_the_typed_pass_marks_numbers_sure_numbers_and_booleans :: proc(t: ^testing.T) {
	got := check_text("x = 1 + 2\ny = x\nfound = find [ 1 2 ] [ it > 5 ]\nok = x < 3\nz = sin x")
	program := got.checked.program
	value :: proc(s: ^IR_Stmt) -> ^IR {return s.kind.(IR_Assign).value}
	for s in program.stmts {
		testing.expect_value(t, value(s).fast, Fast.None) // nothing is marked before the passes run
	}
	optimise(&program, ALL_PASSES)
	testing.expect_value(t, value(program.stmts[0]).fast, Fast.Sure_Number)
	testing.expect_value(t, value(program.stmts[1]).fast, Fast.Number) // a name may hold the empty value
	testing.expect_value(t, value(program.stmts[2]).fast, Fast.Number)
	testing.expect_value(t, value(program.stmts[3]).fast, Fast.Boolean)
	testing.expect_value(t, value(program.stmts[4]).fast, Fast.Sure_Number)
	other := check_text("x = 1 + 2")
	optimise(&other.checked.program, {})
	testing.expect_value(t, value(other.checked.program.stmts[0]).fast, Fast.None)
}

@(test)
test_a_connecting_word_read_as_a_value_is_one_message :: proc(t: ^testing.T) {
	// The call does not take the word and still needs a value: one message, not a cascade.
	expect_errors(t, "v = (cos angle) * 2", {.Reserved_Name})
	expect_errors(t, "print angle", {.Reserved_Name})
	expect_errors(t, "x = stops + 1", {.Reserved_Name})
	got := check_text("v = (cos angle) * 2")
	testing.expect_value(t, got.checked.diagnostics[0].args[3], "v = (cos myangle) * 2")
	// Where the call takes the word, it is still the word (`gradient [ red teal ] angle 90`).
	expect_errors(t, "g = gradient [ red teal ] angle 90", {})
	expect_errors(t, "xs = []\nadd 1 to xs", {})
}

@(test)
test_the_turtle_is_a_record_of_pos_angle_and_down :: proc(t: ^testing.T) {
	expect_types(t, "p = turtle.pos\na = turtle.angle\nd = turtle.down", "p: a vector of 2 numbers\na: a number\nd: true or false")
	expect_types(t, "marks = []\ndraw [ add turtle to marks ]", "marks: a list of records with pos, angle and down")
	// The turtle's word is the language's, so it can never be a name of the writer's.
	expect_errors(t, "turtle = 3", {})
}

// ---- check and expect ----

@(test)
test_a_check_sees_the_verbs_and_names_of_the_sketch :: proc(t: ^testing.T) {
	expect_errors(t, "learn double n [ give n * 2 ]\ncheck \"double\" [\n  expect double 21 is 42\n]\n", {})
	expect_errors(t, "bound = 10\ncheck \"bound\" [\n  expect bound > 5\n]\n", {})
}

@(test)
test_the_names_a_check_makes_are_its_own :: proc(t: ^testing.T) {
	// `x` is a number in the sketch and text in the check: no conflict, because the check's is its own.
	expect_types(t, "x = 1\ncheck \"own\" [\n  y = \"a\"\n  expect y is \"a\"\n]\n", "x: a number")
	expect_errors(t, "check \"a\" [\n  y = 1\n]\ncheck \"b\" [\n  y = \"text\"\n]\n", {})
	expect_errors(t, "check \"x\" [\n  expect 1 is 1\n]\nprint y\n", {.Unknown_Name})
}

@(test)
test_expect_needs_something_true_or_false :: proc(t: ^testing.T) {
	expect_errors(t, "check \"x\" [\n  expect \"text\"\n]\n", {.Condition_Not_Boolean})
	expect_errors(t, "check \"x\" [\n  expect 3 > 2 and 1 is 1\n]\n", {})
}

@(test)
test_a_check_may_sit_in_a_file_next_to_the_sketch :: proc(t: ^testing.T) {
	files := []File_Text{
		{name = "extra.roci", text = "learn double n [ give n * 2 ]\ncheck \"double\" [\n  expect double 2 is 4\n]\n"},
		{name = "sketch.roci", text = "y = double 2\n"},
	}
	got := check_files(files)
	testing.expect_value(t, len(got.checked.diagnostics), 0)
}

// ---- text ----

@(test)
test_text_is_written_with_its_words_first_and_the_point_after_at :: proc(t: ^testing.T) {
	expect_errors(t, "text \"hello\" at 20 30", {})
	expect_errors(t, "text \"hello\" at { 20, 30 }", {})
	expect_errors(t, "text \"hello\" at 20 30 size 24 font \"Inter\" align center width 200 fill red", {})
	expect_errors(t, "p = { 1, 2 }\ntext \"x\" at p", {})
	expect_errors(t, "text (\"a\" + \"b\") at 1 2", {})
}

@(test)
test_text_names_what_is_missing_or_wrong :: proc(t: ^testing.T) {
	expect_errors(t, "text \"hello\"", {.Missing_Required_Word})
	expect_errors(t, "text at 1 2", {.Wrong_Argument_Kind})
	expect_errors(t, "text 5 at 1 2", {.Wrong_Argument_Kind})
	expect_errors(t, "text \"a\" at 1 2 at 3 4", {.Word_Twice})
	expect_errors(t, "text \"a\" at \"b\" 2", {.Wrong_Argument_Kind})
	expect_errors(t, "text \"a\" at 1 2 align middle", {.Unknown_Choice})
	expect_errors(t, "x = text \"a\" at 1 2", {.Value_Of_Nothing})
}

@(test)
test_text_with_bare_numbers_gets_the_labelled_line :: proc(t: ^testing.T) {
	got := check_text("text \"hello\" 20 30")
	if testing.expect(t, len(got.checked.diagnostics) >= 1) {
		d := got.checked.diagnostics[0]
		testing.expect_value(t, d.id, Message_Id.Labels_Needed)
		testing.expect_value(t, d.args[3], "text \"hello\" at 20 30")
	}
	missing := check_text("text \"hello\"")
	testing.expect_value(t, missing.checked.diagnostics[0].args[3], "text \"hello\" at 0 0")
}

@(test)
test_the_text_verbs_around_text_check :: proc(t: ^testing.T) {
	expect_errors(t, "font \"Inter\"", {})
	expect_errors(t, "font \"Inter\" size 30", {})
	expect_errors(t, "align right", {})
	expect_errors(t, "align up", {.Unknown_Choice})
	expect_errors(t, "size = measure \"hello\"\ncircle at size radius 5", {})
	expect_errors(t, "area = measure \"hello\"\nprint area.x", {})
	expect_errors(t, "font 5", {.Wrong_Argument_Kind})
	expect_errors(t, "x = font \"Inter\"", {.Value_Of_Nothing})
}

@(test)
test_a_name_made_inside_the_block_of_a_verb_is_a_name_of_the_sketch :: proc(t: ^testing.T) {
	expect_errors(t, "draw [\n  push [\n    n = 3\n    circle at n 5 radius 2\n  ]\n]", {})
	expect_errors(t, "c = canvas 50 50\ndraw [ draw into c [ n = 3\n circle at n 5 radius 2 ] ]", {})
	// a name used before any write is still not a name
	expect_errors(t, "push [ circle at m 5 radius 2 ]", {.Unknown_Name})
}

@(test)
test_canvases_are_pictures_that_are_drawn_into_with_a_block :: proc(t: ^testing.T) {
	expect_errors(t, "c = canvas 100 80\ndraw into c [ circle at 5 5 radius 2 ]\nimage c at 0 0\nprint c.width", {})
	expect_errors(t, "c = canvas 100 80\ndraw into 5 [ circle at 5 5 radius 2 ]", {.Wrong_Argument_Kind})
	expect_errors(t, "c = canvas 100\n", {.Wrong_Argument_Count})
	expect_errors(t, "c = canvas 100 80\nc.width = 5", {.Bad_Field})
}

@(test)
test_a_picture_fills_and_its_words_are_checked :: proc(t: ^testing.T) {
	expect_errors(t, "photo = load \"a.png\"\nfill photo\nfill photo as tile size 40 at 1 2\nfill photo as cover\ncircle at 1 2 radius 3 fill photo", {})
	// a word of a gradient is not a word of a picture, and the other way round
	expect_errors(t, "photo = load \"a.png\"\nfill photo as radial", {.Unknown_Choice})
	expect_errors(t, "fill red as cover", {.Unknown_Choice})
	expect_errors(t, "photo = load \"a.png\"\nfill photo as covr", {.Unknown_Choice})
	// an outline, a background and a text take a picture too, with the same words
	expect_errors(t, "photo = load \"a.png\"\nstroke photo\nstroke photo as tile size 20 at 1 2\nbackground photo\nbackground photo as stretch", {})
	expect_errors(t, "photo = load \"a.png\"\ncircle at 1 2 radius 3 stroke photo\ncircle at 1 2 radius 3 stroke photo as fit", {})
	expect_errors(t, "photo = load \"a.png\"\ntext \"hi\" at 1 2 size 40 fill photo as cover", {})
	expect_errors(t, "photo = load \"a.png\"\nwith stroke photo as tile [ circle at 1 2 radius 3 ]", {})
	expect_errors(t, "photo = load \"a.png\"\nstroke photo as radial", {.Unknown_Choice})
	expect_errors(t, "photo = load \"a.png\"\nbackground photo as covr", {.Unknown_Choice})
	// a tint and a mix still do not
	expect_errors(t, "photo = load \"a.png\"\ntint photo", {.Wrong_Argument_Kind})
	expect_errors(t, "photo = load \"a.png\"\nwith fill photo [ circle at 1 2 radius 3 ]", {})
	expect_errors(t, "photo = load \"a.png\"\nfill photo size \"x\"", {.Wrong_Argument_Kind})
}

@(test)
test_the_words_after_a_paint_are_checked_for_what_the_paint_is :: proc(t: ^testing.T) {
	photo := "photo = load \"a.png\"\n"
	expect_errors(t, strings.concatenate({photo, "circle at 1 2 radius 3 fill photo as tile size 40 at 1 2 alpha 50"}, context.temp_allocator), {})
	expect_errors(t, strings.concatenate({photo, "circle at 1 2 radius 3 fill photo as covr"}, context.temp_allocator), {.Unknown_Choice})
	expect_errors(t, strings.concatenate({photo, "circle at 1 2 radius 3 fill photo as radial"}, context.temp_allocator), {.Unknown_Choice})
	expect_errors(t, strings.concatenate({photo, "circle at 1 2 radius 3 fill photo as tile angle 90"}, context.temp_allocator), {.Wrong_Argument_Kind})
	expect_errors(t, strings.concatenate({photo, "circle at 1 2 radius 3 fill photo as tile size \"x\""}, context.temp_allocator), {.Wrong_Argument_Kind})
	// a gradient list takes its own words, now also on one element
	expect_errors(t, "circle at 1 2 radius 3 fill [ red teal ] as radial at 30 30 in rgb", {})
	expect_errors(t, "circle at 1 2 radius 3 stroke [ red teal ] as conic angle 45 stops [ 0 100 ]", {})
	expect_errors(t, "circle at 1 2 radius 3 fill [ red teal ] as tile", {.Unknown_Choice})
	// a plain color: `as center` is the shape's origin, anything else is no word of a color
	expect_errors(t, "circle at 1 2 radius 3 fill red as center", {})
	expect_errors(t, "circle at 1 2 radius 3 as center fill red as center", {.Word_Twice})
	expect_errors(t, "circle at 1 2 radius 3 fill red as tile", {.Wrong_Argument_Kind})
	expect_errors(t, "with fill red as center [ circle at 1 2 radius 3 ]", {.Wrong_Argument_Kind})
	expect_errors(t, strings.concatenate({photo, "with fill photo as tile size 30 [ circle at 1 2 radius 3 ]"}, context.temp_allocator), {})
	expect_errors(t, strings.concatenate({photo, "with fill photo as radial [ circle at 1 2 radius 3 ]"}, context.temp_allocator), {.Unknown_Choice})
}

@(test)
test_effect_takes_a_shader_name_and_a_record_of_values :: proc(t: ^testing.T) {
	expect_errors(t, "effect \"wave.hlsl\"", {})
	expect_errors(t, "effect \"wave.hlsl\" by { amount: 0.5, tint: red, spot: { 1, 2 } }", {})
	expect_errors(t, "values = { amount: 1 }\neffect \"wave.hlsl\" by values", {})
	expect_errors(t, "draw [ effect \"wave.hlsl\" by { phase: time } ]", {})
	// the name is text, the values a record
	expect_errors(t, "effect 5", {.Wrong_Argument_Kind})
	expect_errors(t, "effect", {.Wrong_Argument_Count})
	expect_errors(t, "effect \"wave.hlsl\" by 5", {.Wrong_Argument_Kind})
	// with a sound first, `effect` takes a second value, so `at` is read where one is still due
	expect_errors(t, "effect \"wave.hlsl\" at 1 2", {.Reserved_Name, .Unexpected_Token})
	// and a sound effect: a sound, a name and a record
	expect_errors(t, "tone = synth saw\neffect tone \"delay\" by { time: 0.3 }\nno effect tone \"delay\"\neffect speakers \"reverb\"", {})
	expect_errors(t, "tone = synth saw\neffect tone 5", {.Wrong_Argument_Kind})
	expect_errors(t, "no effect \"delay\"", {.Wrong_Argument_Count})
}

@(test)
test_shade_takes_a_shader_name_and_a_record_of_values :: proc(t: ^testing.T) {
	expect_errors(t, "shade \"spiral.hlsl\"", {})
	expect_errors(t, "shade \"spiral.hlsl\" by { arms: 3, accent: red }\nrect at 0 0 size 10 10", {})
	expect_errors(t, "shade 5", {.Wrong_Argument_Kind})
	expect_errors(t, "shade", {.Wrong_Argument_Count})
	expect_errors(t, "shade \"a.hlsl\" by 5", {.Wrong_Argument_Kind})
}

// Assigning the name of a `for each` changes the item the loop is on, and so the list: the
// name is the loop's own, not a name of the sketch that the loop hides.
@(test)
test_assigning_a_loop_name_is_a_write_back_and_makes_no_name_of_the_sketch :: proc(t: ^testing.T) {
	expect_errors(t, "words = [ \"a\" \"b\" ]\nfor each w in words [ w = w + \"!\" ]", {})
	expect_errors(t, "nums = [ 1 2 3 ]\nfor each n in nums [ n = n * 10 ]", {})
	expect_errors(t, "draw [\n  words = [ \"a\" ]\n  for each w in words [ w = w + \"!\" ]\n]", {})
	expect_errors(t, "words = [ \"a\" ]\nif true [ for each w in words [ w = w + \"!\" ] ] else [ for each w in words [ w = w + \"?\" ] ]", {})
	expect_errors(t, "for i from 1 to 3 [ i = i + 1 ]", {})
	// the name is the loop's: after the loop it is not a name of the sketch
	expect_errors(t, "nums = [ 1 2 ]\nfor each x in nums [ x = x * 2 ]\nprint x", {.Unknown_Name})
	// but a name of the sketch the loop really hides is still said
	expect_errors(t, "w = 5\nwords = [ \"a\" ]\nfor each w in words [ w = w + \"!\" ]", {.Name_Hides})
	expect_errors(t, "w = 5\nfor each w in [ 1 2 ] [ print w ]", {.Name_Hides})
}

// The items of a constant list are shared, so changing one would change the constant.
@(test)
test_changing_the_item_of_a_constant_list_is_the_constant_being_changed :: proc(t: ^testing.T) {
	expect_errors(t, "COLOURS = [ 1 2 3 ]\nfor each c in COLOURS [ c = c + 1 ]", {.Constant_Changed_By_Verb})
	expect_errors(t, "DOTS = [ { x: 1 } { x: 2 } ]\nfor each d in DOTS [ d.x = d.x + 1 ]", {.Constant_Changed_By_Verb})
	// reading one is fine, and so is changing a copy, and a list of the sketch's own
	expect_errors(t, "COLOURS = [ 1 2 3 ]\nfor each c in COLOURS [ print c ]", {})
	expect_errors(t, "DOTS = [ { x: 1 } { x: 2 } ]\nfor each d in DOTS [ print d.x ]", {})
	expect_errors(t, "COLOURS = [ 1 2 3 ]\nfor each c in (copy COLOURS) [ c = c + 1 ]", {})
	expect_errors(t, "dots = [ { x: 1 } { x: 2 } ]\nfor each d in dots [ d.x = d.x + 1 ]", {})
}

@(test)
test_the_field_pass_finds_where_each_field_is_in_a_record_of_a_known_shape :: proc(t: ^testing.T) {
	got := check_text("p = { x: 1, y: 2 }\nq = p.y\np.x = 5\nlearn double r [ give r.y * 2 ]\nz = double p")
	program := got.checked.program
	for s in program.stmts {
		if assign, is_assign := s.kind.(IR_Assign); is_assign {
			testing.expect_value(t, assign.first.slot, 0) // nothing is found before the passes run
		}
	}
	optimise(&program, ALL_PASSES, context.temp_allocator)
	made := program.stmts[0].kind.(IR_Assign).value.kind.(IR_Record)
	if testing.expect_value(t, len(made.slots), 2) {
		testing.expect_value(t, made.slots[0], 1) // x
		testing.expect_value(t, made.slots[1], 2) // y
	}
	read := program.stmts[1].kind.(IR_Assign).value.kind.(IR_Field)
	testing.expect_value(t, read.at.slot, 2)
	testing.expect_value(t, read.at.shape, shape_root(program.types, made.shape))
	set := program.stmts[2].kind.(IR_Assign)
	testing.expect_value(t, set.first.slot, 1)
	testing.expect_value(t, set.first.shape, read.at.shape)
	// a taught verb is optimised too: its parameter is a record of the shape it was used with
	found := false
	for inst in program.instances {
		for s in inst.body.stmts {
			if give, is_give := s.kind.(IR_Give); is_give {
				if field, is_field := give.value.kind.(IR_Binary); is_field {
					inner := field.lhs.kind.(IR_Field)
					testing.expect_value(t, inner.at.slot, 2)
					found = true
				}
			}
		}
	}
	testing.expect(t, found, "the verb's field was found too")
}

@(test)
test_the_field_pass_leaves_what_is_not_a_record_of_a_known_shape_alone :: proc(t: ^testing.T) {
	got := check_text("w = window size 100 100\nn = w.width\nv = { 1, 2 }\nm = v.x\nc = red\nr = c.r")
	program := got.checked.program
	optimise(&program, {.Field_Slots}, context.temp_allocator)
	for s in program.stmts {
		if assign, is_assign := s.kind.(IR_Assign); is_assign {
			if field, is_field := assign.value.kind.(IR_Field); is_field {
				testing.expectf(t, field.at.slot == 0, "`%s` is not a field of a record", field.name)
			}
		}
	}
	other := check_text("p = { x: 1 }\nq = p.x")
	optimise(&other.checked.program, ALL_PASSES - {.Field_Slots}, context.temp_allocator)
	testing.expect_value(t, other.checked.program.stmts[1].kind.(IR_Assign).value.kind.(IR_Field).at.slot, 0)
}

// Two verbs of one name, one of them written wrong so that it takes other values than the call
// gives, were found by changing the examples at random: the checker said something, and went on.
@(test)
test_two_verbs_of_one_name_that_take_different_values_are_an_error_and_not_a_crash :: proc(t: ^testing.T) {
	for text in ([]string{
		"learn wall 00 radius 30\n]\nlearn wall bright [ circle at 1 2 radius bright ]\nwall 110",
		"learn wall a b [ circle at a b radius 3 ]\nlearn wall bright [ circle at 1 2 radius bright ]\nwall 110",
		"learn wall bright [ circle at 1 2 radius bright ]\nlearn wall a b [ circle at a b radius 3 ]\nwall 110\nwall 1 2",
		"learn wall a [ circle at a a radius 3 ]\nlearn wall [ circle at 1 2 radius 3 ]\nwall\nwall 4",
	}) {
		got := check_text(text)
		testing.expectf(t, has_errors(got.checked.diagnostics), "`%s` should say what is wrong", text)
	}
}

// A verb that calls itself with a bigger value each time has no end of versions to make: past
// a depth its arguments are taken as mixed, and checking ends (it used to run out of stack).
@(test)
test_a_verb_that_calls_itself_with_a_bigger_value_each_time_is_still_checked :: proc(t: ^testing.T) {
	for text in ([]string{
		"learn f x [ f [ x ] ]\nf 1",
		"learn a x [ b [ x ] ]\nlearn b x [ a x ]\na 1",
		"learn spread n [ circle at 1 2 radius 3\n  spread [ n ] ]\nspread 1",
	}) {
		got := check_text(text)
		testing.expectf(t, !has_errors(got.checked.diagnostics), "`%s` is fine to check", text)
		testing.expectf(t, len(got.checked.program.instances) <= 2 * MAX_OPEN_INSTANCES + 4, "`%s` made %d versions", text, len(got.checked.program.instances))
	}
}

@(test)
test_a_vector_a_verb_gives_is_as_long_as_it_should_be :: proc(t: ^testing.T) {
	// a point of the floor has three parts, and normalize and limit keep the length of the vector they are given
	expect_errors(t, "p = world point 10 20\nprint p.z", {})
	expect_errors(t, "q = screen point 1 2 3\nprint q.y", {})
	expect_errors(t, "v = normalize { 1, 2, 3 }\nprint v.z", {})
	expect_errors(t, "v = limit { 1, 2, 3 } 2\nprint v.z", {})
	expect_errors(t, "v = normalize { 1, 2 }\nprint v.x", {})
}

@(test)
test_load_gives_a_sound_by_the_files_name :: proc(t: ^testing.T) {
	for name in ([]string{"rain.wav", "a.FLAC", "song.mp3", "b.Ogg"}) {
		got, ids := types_of(fmt.tprintf("s = load \"%s\"", name))
		testing.expectf(t, len(ids) == 0 && strings.contains(got, "s: a sound"), "%s: %s %v", name, got, ids)
	}
	for text in ([]string{"s = load \"cat.png\"", "s = load \"rain.wav.png\"", "s = load (\"rain\" + \".wav\")", "s = load \"wav\""}) {
		got, _ := types_of(text)
		testing.expectf(t, strings.contains(got, "s: a picture"), "%s: %s", text, got)
	}
	expect_errors(t, "play 3", {.Wrong_Argument_Kind})
	expect_errors(t, "photo = load \"cat.png\"\nplay photo", {}) // a picture is what a movie is, so it is a movie that does nothing
	expect_errors(t, "rain = load \"rain.wav\"\nimage rain at 0 0", {.Wrong_Argument_Kind})
	got, _ := types_of("sounds = [ (load \"a.wav\") (load \"b.mp3\") ]")
	testing.expectf(t, strings.contains(got, "a list of sounds"), "%s", got)
}

@(test)
test_a_sounds_words_fields_and_set :: proc(t: ^testing.T) {
	expect_errors(t, "rain = load \"rain.wav\"\nplay rain volume 40 pan -50 speed 1.5\nloop rain\npause rain\nrewind rain\nrewind rain by 2\nforward rain by 3\nforward 100", {})
	expect_errors(t, "rain = load \"rain.wav\"\nset rain at 30 volume 50 pan -50 speed 1.5 loop false", {})
	got, ids := types_of("rain = load \"rain.wav\"\na = rain.playing\nb = rain.at + rain.length + rain.volume + rain.pan + rain.speed\nc = rain.loop")
	testing.expectf(t, len(ids) == 0 && strings.contains(got, "a: true or false") && strings.contains(got, "b: a number") && strings.contains(got, "c: true or false"), "%s %v", got, ids)
	expect_errors(t, "rain = load \"rain.wav\"\nrain.volume = 50", {.Set_Sound})
	expect_errors(t, "rain = load \"rain.wav\"\nrain.loop = true", {.Set_Sound})
	expect_errors(t, "rain = load \"rain.wav\"\nrain.length = 3", {.Bad_Field})
	expect_errors(t, "rain = load \"rain.wav\"\nrain.lenght = 3", {.Bad_Field})
	expect_errors(t, "rain = load \"rain.wav\"\nprint rain.vollume", {.Bad_Field})
	expect_errors(t, "rain = load \"rain.wav\"\nforward rain", {.Missing_Required_Word})
	expect_errors(t, "rain = load \"rain.wav\"\nset rain volume \"loud\"", {.Wrong_Argument_Kind})
	expect_errors(t, "rain = load \"rain.wav\"\nset rain loop 1", {.Wrong_Argument_Kind})
	expect_errors(t, "w = window size 100 100\nset w volume 50", {.Word_For_Other_Kind})
	expect_errors(t, "rain = load \"rain.wav\"\nset rain title \"x\" resizable true", {.Word_For_Other_Kind, .Word_For_Other_Kind})
}

// The words only a sound's settings use stay free as names, and as a taught verb's parameters.
@(test)
test_the_words_of_a_sound_stay_free_as_names :: proc(t: ^testing.T) {
	expect_errors(t, "speed = 3\nvolume = 2\npan = speed + volume\nrain = load \"rain.wav\"\nplay rain speed speed volume volume pan pan", {})
	expect_errors(t, "learn stroll speed [ print speed ]\nstroll 2", {})
	expect_errors(t, "loop = 3", {})
}

@(test)
test_instruments_and_notes :: proc(t: ^testing.T) {
	got, ids := types_of("piano = synth triangle\nplay piano note 60 for 0.5\nloop piano pitch 220\nset piano note 62 pitch 300\npause piano note 60\npause piano\nn = piano.note + piano.pitch")
	testing.expectf(t, len(ids) == 0 && strings.contains(got, "piano: a sound") && strings.contains(got, "n: a number"), "%s %v", got, ids)
	expect_errors(t, "piano = synth whistle", {.Unknown_Choice})
	expect_errors(t, "piano = synth triangle\npiano.note = 60", {.Set_Sound})
	expect_errors(t, "piano = synth triangle\nplay piano note \"C4\"", {.Wrong_Argument_Kind})
	// `for` is a connecting word of `play` and still starts a loop on a line of its own, or after two spaces
	expect_errors(t, "piano = synth sine\nfor i from 1 to 3 [ play piano note (60 + i) for 0.25 ]", {})
	expect_errors(t, "piano = synth sine\ndraw [ play piano for 1  for i from 1 to 2 [ print i ] ]", {})
	// and `note` and `pitch` stay free as names
	expect_errors(t, "note = 60\npitch = 2\npiano = synth sine\nplay piano note note pitch pitch", {})
}

@(test)
test_midi_words :: proc(t: ^testing.T) {
	got, ids := types_of("piano = synth sine\non midi down [ play piano note midi.note volume midi.velocity  c = midi.channel ]\non midi up [ pause piano note midi.note ]\non midi control [ v = midi.value  n = midi.control ]\ndraw [ wheel_now = midi control 1 ]")
	testing.expectf(t, len(ids) == 0 && strings.contains(got, "v: a number") && strings.contains(got, "wheel_now: a number"), "%s %v", got, ids)
	expect_errors(t, "x = midi.note", {.Midi_Outside_Event})
	expect_errors(t, "learn hear [ x = midi.note ]\non midi down [ hear ]", {.Midi_Outside_Event})
	expect_errors(t, "on midi down [ x = midi.pitch ]", {.Unknown_Field})
	expect_errors(t, "on midi down 5 [ print 1 ]", {.Missing_Block})
	expect_errors(t, "x = midi control \"wheel\"", {.Wrong_Argument_Kind})
}

// A hole is the same as joining with `+`: numbers become text, and the whole is text.
@(test)
test_text_with_holes_is_text :: proc(t: ^testing.T) {
	expect_types(t, "n = 3\nmessage = \"you have {n} left\"\nstarts = \"{n} left\"\n", "n: a number\nmessage: text\nstarts: text")
	expect_errors(t, "message = \"you have {nope} left\"\n", {.Unknown_Name})
	expect_errors(t, "message = \"a {1 2}\"\n", {.Hole_Extra})
}

@(test)
test_level_and_bands_alone_warn_only_in_a_sketch_that_makes_no_sound :: proc(t: ^testing.T) {
	expect_errors(t, "x = level\nprint x", {.Level_Without_Sound})
	expect_errors(t, "b = bands\nprint b", {.Level_Without_Sound})
	// a sound anywhere in the sketch, above or below, gives them something to measure
	expect_errors(t, "x = level\nrain = load \"rain.wav\"\nplay rain", {})
	expect_errors(t, "x = level\nrain = load \"rain.wav\"", {})
	expect_errors(t, "piano = synth triangle\nx = level", {})
	expect_errors(t, "x = level mic", {})
	expect_errors(t, "b = bands speakers", {})
	expect_errors(t, "loud = level speakers\nprint loud", {})
	// a picture is not a sound
	expect_errors(t, "photo = load \"cat.png\"\nx = level", {.Level_Without_Sound})
}

@(test)
test_a_list_that_starts_empty_has_the_type_a_verb_further_down_gives_it_in_every_verb_above :: proc(t: ^testing.T) {
	// `far` reads the parts of an item before `fire` is the one that says what an item is.
	got := check_text("shots = []\nlearn far [\n  n = 0\n  for each s in shots [ n = s.pos.x ]\n  give n\n]\nx = far\nlearn fire [ add { pos: { 1, 2 } } to shots ]\nfire")
	testing.expect_value(t, len(got.checked.diagnostics), 0)
	found := false
	for inst in got.checked.program.instances {
		if inst.name != "far" {
			continue
		}
		for s in inst.body.stmts {
			if each, is_each := s.kind.(IR_For_Each); is_each {
				_, is_part := each.body.stmts[0].kind.(IR_Assign).value.kind.(IR_Swizzle)
				testing.expect(t, is_part, "`s.pos.x` is a part of a vector")
				found = true
			}
		}
	}
	testing.expect(t, found)
}

@(test)
test_a_word_a_verb_takes_stays_a_word_when_the_sketch_has_a_variable_of_that_name :: proc(t: ^testing.T) {
	// `z` is written below and above the line: it is the word after `around` either way.
	expect_errors(t, "turn 10 around z\nz = 5", {})
	expect_errors(t, "z = 5\nturn 10 around z", {})
	// a name that is not one of the words is still the variable, and still wrong there
	expect_errors(t, "w = 5\nturn 10 around w", {.Wrong_Argument_Kind})
}

@(test)
test_a_call_that_is_too_short_has_an_example_only_when_the_values_given_are_the_first_ones :: proc(t: ^testing.T) {
	// `range` is `range "text" low high`: two numbers are not its first two values, so there is no example
	got := check_text("x = range 1 4")
	testing.expect_value(t, got.checked.diagnostics[0].id, Message_Id.Wrong_Argument_Count)
	testing.expect_value(t, got.checked.diagnostics[0].args[3], "")
	// too many values have no example either
	long := check_text("x = abs 1 2")
	testing.expect_value(t, long.checked.diagnostics[0].args[3], "")
}

@(test)
test_a_name_that_is_a_word_of_the_language_is_said_once :: proc(t: ^testing.T) {
	// a keyword is said once where it is made; the name of a verb of the language is simply a name
	expect_errors(t, "at = 100000\nx = at + 1\ny = at * 2\nprint at\nz = at - 3", {.Reserved_Name})
	expect_errors(t, "limit = 100000\nx = limit + 1\ny = limit * 2\nprint limit\nz = limit - 3", {})
}

@(test)
test_a_wrong_kind_has_an_example_only_when_the_writer_wrote_a_value_out :: proc(t: ^testing.T) {
	// text where a number goes: the sample would replace their own name, so the message stands alone
	named := check_text("t = \"abc\"\nn = abs t")
	testing.expect_value(t, named.checked.diagnostics[0].id, Message_Id.Wrong_Argument_Kind)
	testing.expect_value(t, named.checked.diagnostics[0].args[3], "")
	// a value written out is replaced by another of the right kind
	written := check_text("n = abs \"abc\"")
	testing.expect_value(t, written.checked.diagnostics[0].args[3], "n = abs 0")
}

@(test)
test_count_takes_a_text_and_gives_its_characters :: proc(t: ^testing.T) {
	expect_errors(t, "t = \"abc\"\nn = count t\nwhile (count t) < 6 [ t = t + \"x\" ]", {})
	expect_errors(t, "n = count 5", {.Wrong_Argument_Kind})
}

@(test)
test_a_name_that_is_a_word_is_said_once_and_its_uses_read_as_the_name :: proc(t: ^testing.T) {
	// a parameter
	expect_errors(t, "learn plug spot open [\n  if open > 0 [ circle at spot radius open ]\n]\nplug { 10, 10 } 5", {})
	// a verb of the language used as a name for a value, then used inside another verb's arguments
	expect_errors(t, "box = 3\nrect at box 10 size 130 200", {})
	expect_errors(t, "limit = 5\nc = limit + 1", {})
	// a parameter's name is the parameter's only inside its verb
	expect_errors(t, "learn plug open [\n  give open\n]\nx = plug 1\nopen \"a.txt\"", {})
}

@(test)
test_a_call_in_a_list_without_brackets_is_one_message :: proc(t: ^testing.T) {
	expect_errors(t, "reef = [\n  resize (load \"x.png\") size 10 0 as nearest\n]", {.Call_In_List})
	expect_errors(t, "L = [ random from 1 to 5 ]", {.Call_In_List})
	expect_errors(t, "learn spot [ give { 1, 2 } ]\nL = [ spot ]", {.Verb_In_List})
	expect_errors(t, "learn spot [ give { 1, 2 } ]\nL = [ ( spot ) ]", {})
	expect_errors(t, "learn spot a [ give a ]\nL = [ spot ]", {.Unknown_Name})
	// round brackets make it one item, and plain names and values are not calls
	expect_errors(t, "L = [ (random from 1 to 5) 3 red ]", {})
	expect_errors(t, "a = 1\nL = [ a a 2 ]", {})
}

@(test)
test_a_name_given_a_new_list_no_longer_shares_the_old_one :: proc(t: ^testing.T) {
	expect_errors(t, "pieces = [ 1 ]\nwhole = pieces\npieces = []\nadd 2 to pieces", {})
	expect_errors(t, "pieces = [ 1 ]\nwhole = pieces\nwhole = [ 5 ]\nadd 2 to pieces", {})
	// until it is given a new one, they are the same
	expect_errors(t, "pieces = [ 1 ]\nwhole = pieces\nadd 2 to pieces", {.Shared_Change})
}

@(test)
test_two_kinds_given_gives_no_sample_of_a_list :: proc(t: ^testing.T) {
	got := check_text("learn f n [ if n < 0 [ give [ { 1, 2 } ] ] else [ give 3 ] ]\nx = f 1")
	found := false
	for d in got.checked.diagnostics {
		if d.id == .Give_Kinds_Differ {
			found = true
			testing.expect_value(t, d.args[3], "")
		}
	}
	testing.expect(t, found)
}

@(test)
test_numbers_is_a_list_of_numbers_that_needs_both_ends :: proc(t: ^testing.T) {
	expect_errors(t, "xs = numbers from 1 to 5\nys = collect xs [ it * 2 ]\nprint (item 1 of ys + 1)", {})
	expect_errors(t, "xs = numbers from 1", {.Missing_Required_Word})
}

@(test)
test_put_takes_a_list_and_the_number_of_an_item :: proc(t: ^testing.T) {
	expect_errors(t, "xs = [ 1 2 3 ]\nput xs 2 20", {})
	expect_errors(t, "xs = [ 1 2 3 ]\nput xs 2 \"a\"", {.Wrong_Argument_Kind})
	expect_errors(t, "XS = [ 1 2 3 ]\nput XS 2 20", {.Constant_Changed})
}

@(test)
test_a_verb_that_gives_a_sketch_name_a_value_and_reads_it_gets_a_hint :: proc(t: ^testing.T) {
	expect_errors(t, "speed = 3\nlearn swim n [\n  speed = n * 2\n  give speed + 1\n]\nprint (swim 4)", {.Verb_Sets_Sketch_Name})
	// a start from a fixed number is as much a name of the verb's own as one worked out from its parameters
	expect_errors(t, "best = 0\nlearn nearest xs [\n  best = 999\n  for each x in xs [ if x < best [ best = x ] ]\n  give best\n]\nprint (nearest [ 4 5 ])", {.Verb_Sets_Sketch_Name})
	// an emptied list, or a name read before it is set is the point of the verb
	expect_errors(t, "ships = [ 1 ]\nlearn restart [\n  ships = []\n  add 2 to ships\n]\nrestart", {})
	expect_errors(t, "speed = 3\nlearn swim n [\n  give speed + n\n  speed = n\n]\nprint (swim 4)", {})
	expect_errors(t, "score = 0\nlearn bump n [\n  score = score + n\n]\nbump 2", {})
	// a name only the verb has is its own
	expect_errors(t, "learn swim n [\n  speed = n * 2\n  give speed + 1\n]\nprint (swim 4)", {})
	// a new table is a remade container, as an emptied list is
	expect_errors(t, "cells = table\nlearn remake [\n  cells = table\n  put cells \"a\" 1\n]\nremake", {})
	// a value a verb steps as the field of a record is the way the hint points to, and says nothing
	expect_errors(t, "state = { speed: 3 }\nlearn swim n [\n  state.speed = n * 2\n  give state.speed + 1\n]\nprint (swim 4)", {})
}

@(test)
test_constants_exist_for_every_file_whatever_the_order_of_their_names :: proc(t: ^testing.T) {
	// a constant of a later file, one that uses another constant of a still later file, and the sketch itself
	files := []File_Text{
		{name = "crowd.roci", text = "KIND_FREED = [ CREAM BLUSH ]\n"},
		{name = "look.roci", text = "CREAM = LIGHT + 1\nBLUSH = 2\n"},
		{name = "tone.roci", text = "LIGHT = 10\n"},
		{name = "sketch.roci", text = "print KIND_FREED\n"},
	}
	got := check_files(files)
	testing.expect_value(t, len(got.checked.diagnostics), 0)
	// a constant that uses a name that changes waits where it is written, so a line above it still has no value to read
	waits := check_text("print LIMIT\nbase = 3\nLIMIT = base * 2")
	found := false
	for d in waits.checked.diagnostics {
		found ||= d.id == .No_Value_Yet
	}
	testing.expect(t, found, "a constant made from a variable is not moved")
	// a constant given twice and a loop of constants say what they said before, and do not hang
	expect_errors(t, "A = 1\nA = 2", {.Constant_Changed})
	loop := check_text("A = B\nB = A")
	testing.expect(t, len(loop.checked.diagnostics) > 0, "a loop of constants is still a mistake")
}

@(test)
test_a_name_used_before_a_later_file_gives_it_says_which_file_does :: proc(t: ^testing.T) {
	files := []File_Text{
		{name = "crowd.roci", text = "kind_freed = [ cream blush ]\n"},
		{name = "look.roci", text = "cream = 1\nblush = 2\n"},
		{name = "sketch.roci", text = "print kind_freed\n"},
	}
	got := check_files(files)
	found := false
	for d in got.checked.diagnostics {
		if d.id == .No_Value_Yet {
			found = true
			testing.expect(t, strings.contains(d.args[1], "`look.roci`") && strings.contains(d.args[1], "`crowd.roci`") && strings.contains(d.args[1], "order of their names"), d.args[1])
		}
	}
	testing.expect(t, found, "the name has no value yet")
	// in one file there is nothing to add
	single := check_text("a = b\nb = 1")
	for d in single.checked.diagnostics {
		testing.expect_value(t, d.args[1], "")
	}
}

@(test)
test_a_word_that_goes_with_a_verb_is_a_name_anywhere_the_verb_does_not_take_it :: proc(t: ^testing.T) {
	// the option wins where the verb takes it, the name wins where a value is due
	expect_errors(t, "radius = 20\ncircle at { 100, 100 } radius radius", {})
	expect_errors(t, "start = 3\nheight = 40\nrect at { 10, 10 } size { 20, height }\nprint (start + height)", {})
	// a verb is a name after the sketch gives a value to that name, but at the start of a line it is still the verb
	expect_errors(t, "forward = 3\nforward 10\nx = forward + 1", {})
	// a loop variable too
	expect_errors(t, "for row from 1 to 3 [ print row ]", {})
}

@(test)
test_a_name_that_hides_a_verb_where_arguments_follow_is_an_error :: proc(t: ^testing.T) {
	expect_errors(t, "count = 0\nherd = [ 1 2 3 ]\nn = count herd\nprint n", {.Name_Hides_Verb})
	// the verb is still the verb when nothing hides it
	expect_errors(t, "herd = [ 1 2 3 ]\nn = count herd\nprint n", {})
}

@(test)
test_the_turtle_is_read_in_space_when_the_sketch_says_turtle_space :: proc(t: ^testing.T) {
	// a flat sketch reads a position of two numbers and the angle, as always
	flat := check_text("p = turtle.pos\na = turtle.angle\nforward 10\n")
	testing.expect_value(t, len(flat.checked.diagnostics), 0)
	expect_errors(t, "print turtle.forward", {.Unknown_Field})
	// one that says `turtle space` has three numbers and the three directions, even in a line above it
	expect_errors(t, "p = turtle.pos\nf = turtle.forward\nu = turtle.up\nr = turtle.right\nturtle space\nforward 10\n", {})
	expect_errors(t, "draw [\n  turtle space\n  forward 10\n  print turtle.forward\n  print turtle.pos.z\n]\n", {})
	// and the words are right for what they are: vectors of three, not numbers
	expect_errors(t, "turtle space\nx = turtle.forward * 2\nprint x", {})
	expect_errors(t, "turtle space\nprint turtle.up.nothing", {.Bad_Field})
}

@(test)
test_says_turtle_space_finds_the_word_where_a_line_or_a_block_starts :: proc(t: ^testing.T) {
	says :: proc(text: string) -> bool {
		src := make_source("t.roci", text, 0, context.temp_allocator)
		return says_turtle_space(src, lex(src, context.temp_allocator))
	}
	testing.expect(t, says("turtle space\n"))
	testing.expect(t, says("draw [\n  turtle space\n]\n"))
	testing.expect(t, says("draw [ turtle space ]\n"))
	testing.expect(t, says("x = 1\nturtle space"))
	testing.expect(t, !says("print turtle.pos\n"))
	testing.expect(t, !says("print turtle space\n")) // in the middle of a line it is not the verb
	testing.expect(t, !says("show turtle\n"))
	testing.expect(t, !says(""))
}

@(test)
test_colors_pins_and_faces_are_options_of_mesh_and_still_names_a_sketch_may_use :: proc(t: ^testing.T) {
	// the options of a mesh
	expect_errors(t, "corners = [ { 0, 0, 0 } { 1, 0, 0 } { 0, 1, 0 } ]\nmesh corners colors [ red lime blue ] pins [ { 0, 0 } { 1, 0 } { 0, 1 } ] faces [ 1 2 3 ]", {})
	// and a sketch's own names, which a name given a value anywhere in it makes free for everything but the option itself
	expect_errors(t, "colors = [ red blue ]\nfaces = [ 1 2 3 ]\npins = [ { 0, 0 } ]\nprint (count colors)\nprint (count faces)\ncorners = [ { 0, 0, 0 } { 1, 0, 0 } { 0, 1, 0 } ]\nmesh corners colors colors faces faces pins pins", {})
	expect_errors(t, "colors = [ red blue ]\np = picture from colors size 2 1\nprint p", {})
	// a number where a list is wanted is said
	expect_errors(t, "corners = [ { 0, 0, 0 } { 1, 0, 0 } { 0, 1, 0 } ]\nmesh corners colors 5", {.Wrong_Argument_Kind})
}

@(test)
test_the_outline_of_a_text_is_a_list_of_contours_and_the_outline_of_a_picture_a_list_of_corners :: proc(t: ^testing.T) {
	expect_errors(t, "letters = outline \"Hello\" at 10 20 size 100 align center leading 1.5 width 300\nfor each part in letters [\n  for each corner in part [ print corner.x ]\n]\npolygon letters", {})
	expect_errors(t, "photo = picture from [ white white white white ] size 2 2\ncorners = outline photo size 20 20 alpha 40\nprint (count corners)", {})
	// a corner of a letter is a vector of two
	expect_errors(t, "letters = outline \"o\" size 50\ncorner = item 1 of (item 1 of letters)\nprint corner.x", {})
	expect_errors(t, "letters = outline \"o\" size 50\nx = item 1 of letters + 1\nprint x", {.Operator_Types})
}

@(test)
test_a_name_a_verb_gives_a_value_is_the_verbs_own_and_hides_nothing_elsewhere :: proc(t: ^testing.T) {
	box :: "box = { pos: { 10, 10 }, size: { 50, 50 } }\n"
	// `inside` is a name in the verb that gives it a value, and the built-in verb everywhere else
	expect_errors(t, box + "learn keep_in spot [\n  inside = { clamp spot.x 0 100, clamp spot.y 0 100 }\n  give inside\n]\nif inside { 20, 20 } box [ print 1 ]\nprint (keep_in { 150, 5 })", {})
	// the same when the verb is the last thing in the file and when another verb comes after it
	expect_errors(t, box + "learn a x [\n  inside = x\n  give inside\n]\nlearn b p [\n  if inside p box [ print 1 ]\n]\nb { 20, 20 }\nprint (a 1)", {})
	// a name the sketch gives a value outside every verb still hides the verb, in the verbs too
	expect_errors(t, "count = 0\nherd = [ 1 2 3 ]\nlearn f [\n  n = count herd\n  give n\n]\nprint (f)", {.Name_Hides_Verb})
	// and one given in a verb hides it for the rest of that verb
	expect_errors(t, "herd = [ 1 2 3 ]\nlearn f [\n  count = 0\n  n = count herd\n  give n\n]\nprint (f)", {.Name_Hides_Verb})
	expect_errors(t, "herd = [ 1 2 3 ]\nlearn f [\n  count = 0\n  give count\n]\nprint (f)\nprint (count herd)", {})
}

@(test)
test_a_library_keeps_the_words_of_the_language_whatever_the_sketch_names_its_values :: proc(t: ^testing.T) {
	files := []File_Text{
		{name = "libs/stars/stars.roci", library = "stars", text = "learn tally xs [\n  give count xs\n]\n"},
		{name = "sketch.roci", text = "count = 7\nprint count\nprint (tally [ 1 2 3 ])\n"},
	}
	got := check_files(files)
	testing.expect_value(t, len(got.checked.diagnostics), 0)
}

@(test)
test_udp_blocks_read_a_packet_and_udp_send_needs_a_port :: proc(t: ^testing.T) {
	expect_errors(t, "on udp 9000 [ print packet.text ]", {})
	expect_errors(t, "on udp 9000 [ b = packet.bytes\n  print ((count b) + packet.port)\n  print packet.from ]", {})
	expect_errors(t, "udp send \"hello\" port 9000", {})
	expect_errors(t, "udp send [ 1 2 3 ] to \"localhost\" port 9000", {})
	expect_errors(t, "draw [ print packet.text ]", {.Packet_Outside_Event})
	expect_errors(t, "on udp \"nine\" [ print 1 ]", {.Wrong_Kind_Here})
	expect_errors(t, "on udp 9000 [ print packet.nothing ]", {.Unknown_Field})
}

@(test)
test_tcp_blocks_read_received_and_the_verbs_need_a_label_and_a_port :: proc(t: ^testing.T) {
	expect_errors(t, "on tcp \"chat\" [ print received.text ]", {})
	expect_errors(t, "on tcp open \"chat\" [ print received.client ]", {})
	expect_errors(t, "on tcp close \"chat\" [ print received.from ]", {})
	expect_errors(t, "tcp connect \"chat\" to \"localhost\" port 9400", {})
	expect_errors(t, "tcp listen \"server\" port 9400", {})
	expect_errors(t, "tcp send \"chat\" \"hi\"", {})
	expect_errors(t, "tcp send \"server\" [ 1 2 3 ] to 2", {})
	expect_errors(t, "tcp close \"server\" to 2", {})
	expect_errors(t, "draw [ print received.text ]", {.Received_Outside_Event})
	expect_errors(t, "on tcp \"chat\" [ print received.nothing ]", {.Unknown_Field})
}

@(test)
test_websocket_blocks_read_received_and_the_verbs_need_a_label_and_an_address :: proc(t: ^testing.T) {
	expect_errors(t, "on websocket \"feed\" [ print received.text ]", {})
	expect_errors(t, "on websocket open \"feed\" [ print received.from ]", {})
	expect_errors(t, "on websocket close \"feed\" [ print received.text ]", {})
	expect_errors(t, "websocket connect \"feed\" to \"wss://example.org/live\"", {})
	expect_errors(t, "websocket send \"feed\" \"hi\"", {})
	expect_errors(t, "websocket send \"feed\" [ 1 2 3 ]", {})
	expect_errors(t, "websocket close \"feed\"", {})
	expect_errors(t, "draw [ print received.text ]", {.Received_Outside_Event})
	expect_errors(t, "websocket connect \"feed\"", {.Missing_Required_Word})
}

@(test)
test_the_words_of_a_text_do_not_keep_a_constant_from_being_made_first :: proc(t: ^testing.T) {
	// `ENGLISH` holds words that are also a variable (`ship`), a constant (`OCEAN`) and a word of the language (`time`), but only
	// as text, so it is made first; a name in a hole of the text is code, so a variable there keeps the constant where it is
	// written and a line above it still has no value to read.
	expect_errors(t, "ship = 1\nprint ENGLISH.title\nENGLISH = { title: \"THE OCEAN time ship\" }", {})
	waits := check_text("n = 2\nprint SHOWN\nSHOWN = \"n is {n}\"")
	found := false
	for d in waits.checked.diagnostics {
		found ||= d.id == .No_Value_Yet
	}
	testing.expect(t, found, "a text with a variable in a hole is not moved")
}

@(test)
test_a_for_that_counts_up_to_a_number_below_its_start_is_a_hint :: proc(t: ^testing.T) {
	hints :: proc(t: ^testing.T, text: string, want: int, loc := #caller_location) {
		got := check_text(text)
		count := 0
		for d in got.checked.diagnostics {
			if d.id == .Loop_Runs_No_Times {
				count += 1
			}
		}
		testing.expect_value(t, count, want, loc)
		testing.expect(t, !has_errors(got.checked.diagnostics), loc = loc)
	}
	hints(t, "for i from 12 to 0 [ print i ]", 1)
	hints(t, "for i from 3 to -1 [ print i ]", 1)
	hints(t, "for i from -1 to -3 [ print i ]", 1)
	// the loop that counts down, up, once, by a step, or by names that are not known until it runs
	hints(t, "for i from 12 down to 0 [ print i ]", 0)
	hints(t, "for i from 0 to 12 [ print i ]", 0)
	hints(t, "for i from 4 to 4 [ print i ]", 0)
	hints(t, "for i from 10 to 0 by -2 [ print i ]", 0)
	hints(t, "n = 0\nfor i from 12 to n [ print i ]", 0)
	hints(t, "for i from 1 to 2 + 3 [ print i ]", 0)
	// the hint shows where the word goes
	got := check_text("for i from 12 to 0 [ print i ]")
	for d in got.checked.diagnostics {
		if d.id == .Loop_Runs_No_Times {
			testing.expect_value(t, d.args[3], "for i from 12 down to 0 [ print i ]")
		}
	}
}

@(test)
test_reverse_join_and_items_give_lists_of_what_they_are_given :: proc(t: ^testing.T) {
	expect_errors(t, "a = [ 1 2 3 ]\nb = [ 4 ]\nr = reverse a\nj = join a b\nk = a + b\ni = items 1 to 2 of a\nprint (item 1 of j + item 1 of i)", {})
	expect_errors(t, "a = [ 1 2 3 ]\nj = join a [ \"x\" ]", {.Wrong_Argument_Kind})
	// the result is a list of the same thing, so a verb that wants numbers can use it
	expect_errors(t, "a = [ 1 2 3 ]\nfor each n in (reverse a) [ circle at n n radius 2 ]\nfor each n in (items 2 to 3 of a) [ circle at n n radius 2 ]", {})
	expect_errors(t, "a = [ \"x\" ]\nfor each n in (a + a) [ circle at n n radius 2 ]", {.Wrong_Argument_Kind})
}

@(test)
test_a_verb_that_gives_records_with_different_fields_is_a_hint :: proc(t: ^testing.T) {
	hints :: proc(t: ^testing.T, text: string, want: int, loc := #caller_location) {
		got := check_text(text)
		count := 0
		for d in got.checked.diagnostics {
			if d.id == .Give_Fields_Differ {
				count += 1
			}
		}
		testing.expect_value(t, count, want, loc)
		testing.expect(t, !has_errors(got.checked.diagnostics), loc = loc)
	}
	// the second record lacks `bye`
	hints(t, "learn words_for language [\n  if language is \"en\" [ give { hello: \"hello\", bye: \"bye\" } ]\n  give { hello: \"ola\" }\n]\nprint (words_for \"pt\")", 1)
	// and the other way round: the second has a field the first lacks
	hints(t, "learn words_for language [\n  if language is \"en\" [ give { hello: \"hello\" } ]\n  give { hello: \"ola\", bye: \"tchau\" }\n]\nprint (words_for \"pt\")", 1)
	// the same fields, in any order, are nothing to say; so is one record, and so are two verbs
	hints(t, "learn words_for language [\n  if language is \"en\" [ give { hello: \"hello\", bye: \"bye\" } ]\n  give { bye: \"tchau\", hello: \"ola\" }\n]\nprint (words_for \"pt\")", 0)
	hints(t, "learn one [ give { a: 1 } ]\nlearn two [ give { b: 2 } ]\nprint (one)\nprint (two)", 0)
	hints(t, "learn pair [ give { a: 1, b: 2 } ]\nprint (pair)", 0)
	// the hint says what differs and shows the record with the field added
	got := check_text("learn words_for language [\n  if language is \"en\" [ give { hello: \"hello\", bye: \"bye\" } ]\n  give { hello: \"ola\" }\n]\nprint (words_for \"pt\")")
	for d in got.checked.diagnostics {
		if d.id == .Give_Fields_Differ {
			testing.expect_value(t, d.args[1], "this one has no `bye`")
			testing.expect(t, strings.contains(d.args[3], "{ hello: \"ola\", bye: "), d.args[3])
		}
	}
}

@(test)
test_save_takes_in_sketch_or_in_output_and_no_other_place :: proc(t: ^testing.T) {
	expect_errors(t, "swatch = picture from [ red ] size 1 1\nsave swatch \"a.png\" in sketch\nsave swatch \"b.png\" in output\nsave [ 1 2 ] \"c.json\" in sketch\ncircle at 1 1 radius 1\nsave \"s.png\" in sketch", {})
	testing.expect(t, has_errors(check_text("swatch = picture from [ red ] size 1 1\nsave swatch \"a.png\" in nowhere").checked.diagnostics))
}

// The shaders a program names in its own text, once each, for the back ends to translate before the first frame.
@(test)
test_the_program_lists_the_shaders_its_effect_and_shade_lines_name :: proc(t: ^testing.T) {
	text := `guitar = synth saw
effect guitar "delay"
effect "melt.hlsl" by { amount: 1 }
draw [
  shade "spiral.hlsl"
  circle at 1 1 radius 1
  effect "melt.hlsl"
  effect "glow"
]
learn pour [ effect "streams.hlsl" ]
on key "space" [ pour ]
scene "title" [ draw [ shade "melt.hlsl" ] ]
n = 2
draw [ effect "wave{n}.hlsl" ]`
	got := check_text(text)
	if !testing.expectf(t, !has_errors(got.checked.diagnostics), "%v", got.checked.diagnostics) {
		return
	}
	names := make([dynamic]string, context.temp_allocator)
	for named in got.checked.program.shaders {
		append(&names, fmt.tprintf("%s %v", named.name, named.fill))
	}
	testing.expect_value(t, strings.join(names[:], ", ", context.temp_allocator), "melt.hlsl false, spiral.hlsl true, glow false, streams.hlsl false, melt.hlsl true")
	testing.expect_value(t, len(check_text("circle at 1 1 radius 1").checked.program.shaders), 0)
}

// A word the language keeps, given as a name in any of the places a line names something, is said once,
// in the words `at = 1` gets, where the name is given; a later use of it reads as that name.
@(test)
test_every_kept_word_given_as_a_name_is_said_once_as_already_a_word :: proc(t: ^testing.T) {
	forms := [?]string{
		"%s = 1\nprint %s",
		"for each %s in [ 1 2 ] [ print %s ]",
		"for %s from 1 to 2 [ print %s ]",
		"w = window size 10 10\non w receive %s [ print %s ]",
	}
	words := make([dynamic]string, context.temp_allocator)
	append(&words, ..registry.KEYWORDS[:])
	append(&words, ..registry.GRAMMAR_WORDS[:])
	for form in forms {
		for word in words {
			if word == "each" && strings.has_prefix(form, "for %s from") {
				continue // `for each from` starts a `for each`, which is then missing its `in`: said as that, rightly
			}
			text, _ := strings.replace_all(form, "%s", word, context.temp_allocator)
			got := check_text(text)
			ids := make([dynamic]Message_Id, context.temp_allocator)
			for d in got.checked.diagnostics {
				append(&ids, d.id)
			}
			if !testing.expectf(t, len(ids) == 1 && ids[0] == .Reserved_Name, "`%s` gave %v", text, ids) {
				continue
			}
			d := got.checked.diagnostics[0]
			testing.expectf(t, text[d.span.start:d.span.end] == word, "`%s`: said at %q", text, text[d.span.start:d.span.end])
		}
	}
}

// A verb `learn` could not teach, under a word the language keeps, is said once where it is taught: a
// later line that calls it says nothing more, and a mistake of its own elsewhere is still said.
@(test)
test_a_verb_learn_could_not_teach_is_said_once_and_its_calls_say_nothing_more :: proc(t: ^testing.T) {
	once :: proc(t: ^testing.T, text, word: string, loc := #caller_location) {
		got := check_text(text)
		ids := make([dynamic]Message_Id, context.temp_allocator)
		for d in got.checked.diagnostics {
			append(&ids, d.id)
		}
		if testing.expectf(t, len(ids) == 1 && ids[0] == .Learn_Reserved_Name, "`%s` gave %v", text, ids, loc = loc) {
			testing.expect_value(t, got.checked.diagnostics[0].args[0], word, loc = loc)
		}
	}
	once(t, "learn post [ print 1 ]\npost", "post")
	once(t, "learn post [ print 1 ]\nx = post\nprint (post)", "post")
	once(t, "learn circle x [ print x ]\ncircle 3", "circle")
	once(t, "learn hidden [ print 1 ]\nhidden", "hidden")
	once(t, "learn repeat [ print 1 ]\nrepeat", "repeat")
	once(t, "learn at [ print 1 ]\nat", "at")
	once(t, "learn walk if [ print if ]\nwalk 3", "if")
	once(t, "learn walk with if 2 [ print if ]\nwalk", "if")
	// a keyword that heads a statement of its own kind is still that statement, and a parameter's word is its
	// name only inside its verb
	once(t, "learn repeat [ print 1 ]\nrepeat 3 [ print 2 ]", "repeat")
	once(t, "learn walk if [ print if ]\nif 1 > 0 [ print 2 ]", "if")
	got := check_text("learn post [ print 1 ]\npost\ncircle at 1 1")
	ids := make([dynamic]Message_Id, context.temp_allocator)
	for d in got.checked.diagnostics {
		append(&ids, d.id)
	}
	testing.expectf(t, len(ids) == 2 && ids[1] == .Missing_Required_Word, "a mistake of another line is still said: %v", ids)
}

// A line that asks to fill the screen in its own text, so a Mac can do it without a Space.
@(test)
test_the_program_says_whether_a_line_asks_for_fullscreen_in_its_own_text :: proc(t: ^testing.T) {
	asks :: proc(text: string) -> bool {
		got := check_text(text)
		return !has_errors(got.checked.diagnostics) && got.checked.program.fullscreen
	}
	testing.expect(t, asks("w = window size 720 1280 fullscreen true"))
	testing.expect(t, asks("w = window size 300 200 title \"game\" fullscreen true resizable false"))
	testing.expect(t, asks("w = window size 300 200\non key \"f\" [ set w fullscreen true ]"))
	testing.expect(t, asks("fullscreen\ncircle at 1 1 radius 1"))
	testing.expect(t, !asks("w = window size 300 200 fullscreen false"))
	testing.expect(t, !asks("small = true\nw = window size 300 200 fullscreen (not small)"), "worked out while it runs")
	testing.expect(t, !asks("w = window size 300 200\nset w title \"t\""))
	testing.expect(t, !asks("circle at 1 1 radius 1"))
}
