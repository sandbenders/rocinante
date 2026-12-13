package codegen

import "../lang"
import "../registry"
import "core:fmt"
import "core:strings"
import "core:testing"

// Checks a sketch and generates its program, in the temporary memory.
@(private = "file")
compile :: proc(text: string) -> Result {
	src := lang.make_source("test.roci", text, 0, context.temp_allocator)
	checked := lang.check(src, registry.ALL_VERBS, nil, context.temp_allocator)
	lang.optimise(&checked.program, lang.ALL_PASSES, context.temp_allocator)
	return generate(&checked.program, src, Options{sketch = "test", source = "test.roci"}, context.temp_allocator)
}

@(private = "file")
refused_for :: proc(t: ^testing.T, text, what: string) {
	result := compile(text)
	testing.expectf(t, len(result.problems) > 0, "`%s` should be refused", text)
	said := false
	for p in result.problems {
		said ||= strings.contains(p.what, what)
	}
	testing.expectf(t, said, "`%s`: no problem mentions `%s`: %v", text, what, result.problems)
	testing.expect_value(t, result.source, "")
}

@(test)
test_the_smallest_sketch_is_a_program_that_draws_a_circle :: proc(t: ^testing.T) {
	result := compile("circle at 100 100 radius 50\n")
	testing.expect_value(t, len(result.problems), 0)
	source := result.source
	testing.expect(t, strings.contains(source, "package sketch"))
	testing.expect(t, strings.contains(source, "roci.circle_xyr(100.0, 100.0, 50.0)"))
	testing.expect(t, strings.contains(source, "// line 1: circle at 100 100 radius 50"), "each statement says its line")
	testing.expect(t, strings.contains(source, "rt.execute(run, setup, roots)"))
	testing.expect(t, !strings.contains(source, "hook"), "no handlers, no hook")
}

@(test)
test_names_keep_the_sketchs_own_and_are_declared_once_at_the_top :: proc(t: ^testing.T) {
	result := compile("speed = 3\nsize = { 1, 2 }\nname = \"x\"\nlist = [ 1 2 ]\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "speed: f64\n"))
	testing.expect(t, strings.contains(result.source, "size: [2]f64\n"))
	testing.expect(t, strings.contains(result.source, "name: string\n"))
	testing.expect(t, strings.contains(result.source, "list: ^rt.List(f64)\n"))
}

@(test)
test_a_name_odin_uses_gets_an_underscore :: proc(t: ^testing.T) {
	result := compile("context = 1\nproc = 2\nmap = 3\nprint (context + proc + map)\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "context_: f64"))
	testing.expect(t, strings.contains(result.source, "proc_: f64"))
	testing.expect(t, strings.contains(result.source, "map_: f64"))
}

@(test)
test_a_sum_of_number_literals_is_worked_out_as_the_interpreter_does :: proc(t: ^testing.T) {
	result := compile("print (0.1 + 0.2)\nprint (7 / 0)\nprint (-7 % 5)\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "0.30000000000000004"), "not Odin's exact 0.3")
	testing.expect(t, strings.contains(result.source, "rt.show(0.0"), "a division by zero is 0")
	testing.expect(t, strings.contains(result.source, "rt.show(3.0"), "the sign of the divisor: -7 % 5 is 3")
}

@(test)
test_division_and_remainders_that_can_meet_zero_go_through_the_runtime :: proc(t: ^testing.T) {
	result := compile("a = 3\nb = 0\nprint (a / b)\nprint (a % b)\nprint (a / 2)\nprint (a ^ 2)\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "rt.divide_at(a, b, &site_"))
	testing.expect(t, strings.contains(result.source, "rt.modulo_at(a, b, &site_"))
	testing.expect(t, strings.contains(result.source, "(a / 2.0)"), "a divisor that is not zero is a plain division")
	testing.expect(t, strings.contains(result.source, "rt.power(a, 2.0)"))
}

@(test)
test_a_record_shape_is_a_struct_and_records_are_pointers :: proc(t: ^testing.T) {
	result := compile("p = { x: 1, y: 2 }\np.x = p.x + 1\nprint p.x\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "Record_1 :: struct {"))
	testing.expect(t, strings.contains(result.source, "x: f64,"))
	testing.expect(t, strings.contains(result.source, "p: ^Record_1"))
	testing.expect(t, strings.contains(result.source, "rt.new_record(Record_1{x = 1.0, y = 2.0})"), "a record with no heap objects in it has nothing to trace")
	testing.expect(t, strings.contains(result.source, "using gc__: rt.Header"))
}

@(test)
test_a_taught_verb_is_a_procedure_with_a_result_when_it_gives :: proc(t: ^testing.T) {
	result := compile("learn twice n [ give n * 2 ]\nprint (twice 4)\nlearn shout with word \"hey\" [ print word ]\nshout\nshout word \"ho\"\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "twice :: proc(n: f64) -> (result__: f64) {"))
	testing.expect(t, strings.contains(result.source, "return\n}"), "a verb that gives ends by handing back its result")
	testing.expect(t, strings.contains(result.source, "shout :: proc(word: string = \"hey\")"))
	testing.expect(t, strings.contains(result.source, "shout(word = \"ho\")"))
}

@(test)
test_draw_every_and_on_are_procedures_the_program_registers :: proc(t: ^testing.T) {
	result := compile("n = 0\ndraw [\n  n = n + 1\n  circle at n 5 radius 3\n]\nevery 2 seconds [ print n ]\non key \"space\" [ n = 0 ]\n")
	testing.expect_value(t, len(result.problems), 0)
	source := result.source
	testing.expect(t, strings.contains(source, "draw_0 :: proc() {"))
	testing.expect(t, strings.contains(source, "roci.draw(draw_0)"))
	testing.expect(t, strings.contains(source, "every_1 :: proc() {"))
	testing.expect(t, strings.contains(source, "on_2 :: proc() {"))
	testing.expect(t, strings.contains(source, "hook :: proc(w: roci.Window) {"))
	testing.expect(t, strings.contains(source, "happening.kind == .Key_Down && happening.name == \"space\""))
	testing.expect(t, strings.contains(source, "rt.execute(run, setup, roots, hook)"))
}

@(test)
test_a_style_word_after_a_shape_makes_a_look :: proc(t: ^testing.T) {
	result := compile("circle at 1 2 radius 3 fill red thickness 2 alpha 50\ntext \"hi\" at 5 5 size 20 align center\nrect at 1 1 size 2 2 as center\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "roci.circle_xyr(1.0, 2.0, 3.0, roci.Look{fill = maths.Colour{"))
	testing.expect(t, strings.contains(result.source, "thickness = 2.0, alpha = rt.alpha_to_byte(50.0)}"))
	testing.expect(t, strings.contains(result.source, "size = 20.0, align = roci.Align.Center}"))
	testing.expect(t, strings.contains(result.source, "roci.rect_xywh(1.0, 1.0, 2.0, 2.0, roci.Look{}, roci.Origin.Center)"))
}

@(test)
test_list_blocks_become_procedures_with_plain_loops :: proc(t: ^testing.T) {
	result := compile("xs = [ 1 2 3 ]\nbig = keep xs [ it > 1 ]\nsmall = skip xs [ it > 1 ]\ndouble = collect xs [ it * 2 ]\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "keep_0 :: proc(list: ^rt.List(f64)) -> ^rt.List(f64) {"))
	testing.expect(t, strings.contains(result.source, "if (it_ > 1.0) { rt.add(it_, out) }"))
	testing.expect(t, strings.contains(result.source, "if !(it_ > 1.0) { rt.add(it_, out) }"))
	testing.expect(t, strings.contains(result.source, "rt.add((it_ * 2.0), out)"))
}

@(test)
test_a_record_is_shown_by_a_procedure_made_for_its_type :: proc(t: ^testing.T) {
	result := compile("r = { hp: 3, name: \"n\", pos: { 1, 2 }, tags: [ 1 2 ] }\nprint r\nprint [ r r ]\nprint (\"it: \" + r)\nprint red\n")
	testing.expectf(t, len(result.problems) == 0, "a record is printed: %v", result.problems)
	testing.expect(t, strings.contains(result.source, "rt.show_record_text([]string{\"hp\", \"name\", \"pos\", \"tags\"}"), "the fields are shown in the order of the shape")
	testing.expect(t, strings.contains(result.source, "rt.show_items_text("), "a list of records is shown item by item")
	testing.expect(t, strings.contains(result.source, "\"...\" if depth + 1 > 8"), "a value is cut off eight levels down")
	testing.expect(t, strings.contains(result.source, "rt.show_box(rt.Box("), "a colour is shown as the interpreter shows it")
	// one procedure for a type, however often it is shown
	twice := compile("r = { hp: 3 }\nprint r\nprint r\nprint [ r ]\n")
	testing.expect_value(t, strings.count(twice.source, ":: proc(x: ^Record_1, depth: int) -> string"), 1)
	// an empty list or table nothing ever put anything in is shown as empty
	empty := compile("print { items: [ ], n: 1 }\nnothing = table\nprint nothing\n")
	testing.expectf(t, len(empty.problems) == 0, "an empty list and table are printed: %v", empty.problems)
}

@(test)
test_a_mesh_passes_the_colors_pins_and_faces_it_was_given_and_nil_for_the_rest :: proc(t: ^testing.T) {
	both := compile("quad = [ { 0, 0, 0 } { 1, 0, 0 } { 1, 1, 0 } { 0, 1, 0 } ]\nshades = [ red lime blue yellow ]\nplaces = [ { 0, 0 } { 1, 0 } { 1, 1 } { 0, 1 } ]\nwhich = [ 1 2 3 1 3 4 ]\ndraw [\n  fill white\n  mesh quad colors shades pins places faces which\n]\n")
	testing.expectf(t, len(both.problems) == 0, "the options are compiled: %v", both.problems)
	testing.expect(t, strings.contains(both.source, "rt.mesh(2, quad, false, shades, places, which"), both.source)
	plain := compile("quad = [ { 0, 0, 0 } { 1, 0, 0 } { 1, 1, 0 } ]\ndraw [\n  fill white\n  mesh quad\n]\n")
	testing.expect(t, strings.contains(plain.source, "rt.mesh(2, quad, false, nil, nil, nil"), plain.source)
	// each on its own, whichever order they are written in
	some := compile("quad = [ { 0, 0, 0 } { 1, 0, 0 } { 1, 1, 0 } ]\nwhich = [ 1 2 3 ]\ndraw [\n  fill white\n  mesh quad as wireframe faces which\n]\n")
	testing.expectf(t, len(some.problems) == 0, "%v", some.problems)
	testing.expect(t, strings.contains(some.source, "rt.mesh(2, quad, (\"wireframe\" == \"wireframe\"), nil, nil, which"), some.source)
}

@(test)
test_the_outline_of_a_text_is_made_by_the_runtime_with_the_style_words_given :: proc(t: ^testing.T) {
	result := compile("letters = outline \"Hello\" at 40 70 size 150 align center leading 2 width 300\nprint (count letters)\n")
	testing.expectf(t, len(result.problems) == 0, "compiled: %v", result.problems)
	testing.expect(t, strings.contains(result.source, "rt.outline_text(\"Hello\", [2]f64{40.0, 70.0}, 300.0, roci.Look{"), result.source)
	testing.expect(t, strings.contains(result.source, "size = 150.0"), result.source)
	plain := compile("letters = outline \"Hello\"\nprint (count letters)\n")
	testing.expect(t, strings.contains(plain.source, "rt.outline_text(\"Hello\", [2]f64{}, 0.0)"), plain.source)
	// the picture's outline is still the picture's
	photo := compile("photo = picture from [ white white white white ] size 2 2\ncorners = outline photo\nprint (count corners)\n")
	testing.expect(t, strings.contains(photo.source, "rt.outline_of("), photo.source)
	// a font written in the call is refused, as `text` refuses it
	refused_for(t, "letters = outline \"Hello\" font \"Inter Bold\"\nprint (count letters)\n", "`font`")
}

@(test)
test_an_svg_with_a_depth_is_passed_the_depth_and_the_place_of_its_call :: proc(t: ^testing.T) {
	flat := compile("svg \"logo.svg\" at 10 20\nsvg \"logo.svg\" at 10 20 size 30 40\n")
	testing.expect(t, strings.contains(flat.source, "rt.svg(\"logo.svg\", [2]f64{10.0, 20.0}, nil)"), flat.source)
	testing.expect(t, strings.contains(flat.source, "rt.svg(\"logo.svg\", [2]f64{10.0, 20.0}, [2]f64{30.0, 40.0})"), flat.source)
	solid := compile("draw [\n  svg \"logo.svg\" at 10 20 depth 5\n  svg \"logo.svg\" at { 1, 2 } size { 30, 40 } depth 6\n  svg \"logo.svg\" at { 1, 2 } depth 7\n  svg \"logo.svg\" at 1 2 size 3 4 depth 8\n]\n")
	testing.expectf(t, len(solid.problems) == 0, "compiled: %v", solid.problems)
	testing.expect(t, strings.contains(solid.source, "rt.svg(\"logo.svg\", [2]f64{10.0, 20.0}, nil, 5.0, "), solid.source)
	testing.expect(t, strings.contains(solid.source, ", 6.0, "), solid.source)
	testing.expect(t, strings.contains(solid.source, ", 7.0, "), solid.source)
	testing.expect(t, strings.contains(solid.source, ", 8.0, "), solid.source)
}

@(test)
test_the_gamepad_record_has_the_motion_of_the_pad_in_both_builders :: proc(t: ^testing.T) {
	result := compile("tilt = gamepad.accelerometer\nspin = gamepad.gyroscope\nhas = gamepad.motion\nfor each pad in gamepads [\n  print pad.accelerometer\n]\nprint tilt\nprint spin\nprint has\n")
	testing.expectf(t, len(result.problems) == 0, "compiled: %v", result.problems)
	testing.expect(t, strings.count(result.source, "accelerometer = p.accelerometer") >= 2, "the pad of `gamepad` and the pads of `gamepads`")
	testing.expect(t, strings.count(result.source, "gyroscope = p.gyroscope") >= 2, result.source)
	testing.expect(t, strings.count(result.source, "motion = p.has_motion") >= 2, result.source)
}

@(test)
test_a_widget_of_the_sketchs_own_is_a_call_of_the_runtime_giving_a_record :: proc(t: ^testing.T) {
	result := compile("presses = 0\nui [\n  w = widget \"pad\" at 20 20 size 80 30\n  if w.pressed [ presses = presses + 1 ]\n  v = widget \"level\" at 20 80 size 200 24 as slider from 10 to 50 start 20\n  print v.value\n  l = widget \"lamp\" at 20 120 size 40 40 as toggle\n  print l.on\n]\n")
	testing.expectf(t, len(result.problems) == 0, "compiled: %v", result.problems)
	testing.expect(t, strings.contains(result.source, "rt.ui_widget(rt.Placing{site = "), result.source)
	testing.expect(t, strings.contains(result.source, ", \"slider\", 10.0, 50.0, 20.0)"), result.source)
	testing.expect(t, strings.contains(result.source, ", \"toggle\", nil, nil, nil)"), result.source)
	testing.expect(t, strings.contains(result.source, "[2]f64{80.0, 30.0}, \"\", nil, nil, nil)"), result.source)
	testing.expect(t, strings.contains(result.source, "hovered = w.hovered"), result.source)
}

@(test)
test_a_shared_list_of_a_mix_says_where_the_mix_began :: proc(t: ^testing.T) {
	// a list written with items of different kinds
	refused_for(t, "nums = [ 1 2 ]\nmixed = [ 1 \"a\" ]\nnums = mixed\n", "the mix began at line 2, column 9: the items of this list are of different kinds")
	// the mix kept through a field
	refused_for(t, "box = { items: [ 1 \"a\" ] }\nnums = [ 1 2 ]\nnums = box.items\n", "the mix began at line 1, column 16: the items of this list are of different kinds")
	// and through an item taken out of it and put in a new list
	refused_for(t, "m = [ 1 \"a\" ]\nv = item 1 of m\nlst = [ v v ]\nnums = [ 1 2 ]\nnums = lst\n", "the mix began at line 1, column 5: the items of this list are of different kinds")
	// the other way round: a list of one kind put in a name that holds a mix
	refused_for(t, "mixed = [ 1 \"a\" ]\nnums = [ 1 2 ]\nmixed = nums\n", "the mix began at line 1, column 9: the items of this list are of different kinds")
	// a mix that comes from no line of the sketch says what it is instead
	refused_for(t, "nums = [ 1 2 ]\non osc \"/x\" [\n  nums = osc.args\n]\n", "the mix began where `args` holds every value a message carried")
}

@(test)
test_what_cannot_be_compiled_yet_is_refused_with_its_name_and_never_half_done :: proc(t: ^testing.T) {
	refused_for(t, "xs = [ 1 \"a\" ]\nys = xs\nzs = [ 1 2 ]\nys = zs\nprint (collect ys [ it ])\n", "is shared with")
	// the two lists are named, with where each starts and what it holds, and the problem is marked so `roci check` can say it
	refused_for(t, "nums = [ 1 2 ]\nmixed = [ 1 \"a\" ]\nnums = mixed\n", "`mixed` (a list of mixed values, first given a value at line 2) is shared with `nums` (a list of numbers, first given a value at line 1)")
	result := compile("nums = [ 1 2 ]\nmixed = [ 1 \"a\" ]\nnums = mixed\n")
	testing.expect(t, len(result.problems) == 1 && result.problems[0].shared, "a shared list of a mix is marked")
	other := compile("scene \"a\" [ draw [ scene \"b\" [ ] ] ]\n")
	testing.expect(t, len(other.problems) > 0, "a scene inside a draw is refused")
	for problem in other.problems {
		testing.expect(t, !problem.shared, "a scene inside a draw is not a shared list")
	}
	refused_for(t, "scene \"a\" [ draw [ scene \"b\" [ ] ] ]\n", "another block")
	refused_for(t, "nums = [ 1 2 ]\nmixed = [ 1 \"a\" ]\nnums = mixed\n", "is shared with")
	refused_for(t, "draw [ push [ circle at 1 1 radius 1 ] ]\nevery 1 second [ draw [ circle at 1 1 radius 1 ] ]\n", "inside another block")
}

@(test)
test_every_problem_is_said_not_just_the_first :: proc(t: ^testing.T) {
	result := compile("scene \"a\" [ draw [ scene \"b\" [ ] ] ]\nnums = [ 1 2 ]\nmixed = [ 1 \"a\" ]\nnums = mixed\ndraw [ push [ circle at 1 1 radius 1 ] ]\nevery 1 second [ draw [ circle at 1 1 radius 1 ] ]\n")
	testing.expect(t, len(result.problems) >= 3, "three things to say")
}

@(test)
test_a_repeat_takes_its_count_once :: proc(t: ^testing.T) {
	result := compile("xs = []\nrepeat 5 - (count xs) [ add 1 to xs ]\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "times_0 := int("), "Odin works out the end of a range again each turn")
	testing.expect(t, strings.contains(result.source, "for _ in 0 ..< times_0 {"))
}

@(test)
test_a_move_by_a_vector_known_only_as_it_runs_chooses_the_canvas_or_space_then :: proc(t: ^testing.T) {
	// the list holds a vector of two and one of three, so each item is boxed
	result := compile("spots = [ { 10, 20 } { 1, 2, 3 } ]\nfor each s in spots [\n  push [\n    move s\n    circle at 0 0 radius 5\n  ]\n]\nmove { 4, 5 }\nmove { 1, 2, 3 }\n")
	testing.expect_value(t, len(result.problems), 0)
	source := result.source
	testing.expect(t, strings.contains(source, "rt.move_box("), "a boxed vector is moved by what it holds")
	testing.expect(t, !strings.contains(source, "rt.unbox_vector(s"), "never taken as three numbers, which moved only the shapes in space")
	testing.expect(t, strings.contains(source, "roci.move_v([2]f64{4.0, 5.0})"), "a vector of two known as such is still the canvas's move")
	testing.expect(t, strings.contains(source, "roci.move_xyz("), "and one of three the move in space")
}

@(test)
test_the_verbs_in_space_and_the_window_words_are_written_as_calls :: proc(t: ^testing.T) {
	result := compile("window size 400 300 title \"x\" resizable false at 10 20\nlight sun from 0 -1 1 fill white\nmaterial metallic 50\nbox at 0 0 0 size 5\nsphere at { 1, 2, 3 } radius 4\nmove 1 2 3\nturn 30 around y\ncamera at 0 5 10 fov 60\nwith fill red [ circle at 1 1 radius 1 ]\n")
	testing.expect_value(t, len(result.problems), 0)
	source := result.source
	testing.expect(t, strings.contains(source, "roci.set_resizable(window_0, false)"))
	testing.expect(t, strings.contains(source, "roci.title_window(window_0, \"x\")"))
	testing.expect(t, strings.contains(source, "_ = roci.light(.Sun, [3]f64{0.0, -1.0, 1.0}, nil, maths.Colour{"))
	testing.expect(t, strings.contains(source, "roci.material(metallic = 50.0, roughness = nil, emissive = nil)"))
	testing.expect(t, strings.contains(source, "roci.box_xyz_side(0.0, 0.0, 0.0, 5.0)"))
	testing.expect(t, strings.contains(source, "roci.sphere_vr([3]f64{1.0, 2.0, 3.0}, 4.0)"))
	testing.expect(t, strings.contains(source, "roci.move_xyz(1.0, 2.0, 3.0)"))
	testing.expect(t, strings.contains(source, "roci.turn_about(30.0, .Y)"))
	testing.expect(t, strings.contains(source, "roci.camera_xyz(0.0, 5.0, 10.0, 60.0)"))
	testing.expect(t, strings.contains(source, "roci.push(.Style)"))
	testing.expect(t, strings.contains(source, "roci.pop()"))
}

@(test)
test_records_and_lists_that_hold_heap_objects_are_traced_and_the_names_are_the_roots :: proc(t: ^testing.T) {
	result := compile(`sparks = []
names = [ "a" ]
thing = { label: "x", kids: [ 1 2 ], n: 1 }
count_of = 5
add thing to sparks
`)
	testing.expect_value(t, len(result.problems), 0)
	source := result.source
	// the record marks its text and its list; a number needs nothing
	testing.expect(t, strings.contains(source, "trace_Record_1 :: proc(h: ^rt.Header) {"))
	testing.expect(t, strings.contains(source, "rt.mark_text(r.label)"))
	testing.expect(t, strings.contains(source, "if r.kids != nil { rt.mark(&r.kids.gc__) }"))
	// a list of records marks each record, a list of texts each text, a list of numbers nothing
	testing.expect(t, strings.contains(source, "mark_item_"))
	testing.expect(t, strings.contains(source, "rt.mark_text(item)"))
	// the roots are the names that can hold something on the heap, and only those
	roots_at := strings.index(source, "roots :: proc() {")
	testing.expect(t, roots_at >= 0)
	roots := source[roots_at:]
	testing.expect(t, strings.contains(roots, "if sparks != nil { rt.mark(&sparks.gc__) }"))
	testing.expect(t, strings.contains(roots, "if thing != nil { rt.mark(&thing.gc__) }"))
	testing.expect(t, !strings.contains(roots[:strings.index(roots, "}\n")], "count_of"), "a number holds nothing")
}

@(test)
test_pictures_sounds_fonts_and_paints_are_written_as_calls_of_the_runtime :: proc(t: ^testing.T) {
	result := compile(`photo = load "cat.png"
rain = load "rain.wav"
image photo at 1 2 width 30
fill photo as cover
fill [ red blue ] as radial
font "Mono" size 18
play rain volume 50
set rain speed 2
pale = crop photo at 0 0 size 5 5
w = window size 100 100 title "x" at 1 2
`)
	testing.expect_value(t, len(result.problems), 0)
	source := result.source
	testing.expect(t, strings.contains(source, "photo: roci.Image"))
	testing.expect(t, strings.contains(source, "rain: roci.Sound"))
	testing.expect(t, strings.contains(source, "rt.load_image(\"cat.png\")"))
	testing.expect(t, strings.contains(source, "rt.load_sound(\"rain.wav\", 0.0)"))
	testing.expect(t, strings.contains(source, "roci.image_xy(photo, 1.0, 2.0, roci.Look{}, roci.Origin.Default, 30.0, nil)"))
	testing.expect(t, strings.contains(source, "rt.picture_fill(photo, 0, 0.0, [2]f64{})"))
	testing.expect(t, strings.contains(source, "rt.gradient_paint([]maths.Colour{"))
	testing.expect(t, strings.contains(source, "rt.font(\"Mono\", 18.0)"))
	testing.expect(t, strings.contains(source, "roci.play(rain, volume = 50.0, pan = nil"))
	testing.expect(t, strings.contains(source, "roci.set_sound(rain, at = nil, volume = nil, pan = nil, speed = 2.0"))
	testing.expect(t, strings.contains(source, "rt.crop(photo, [2]f64{0.0, 0.0}, [2]f64{5.0, 5.0})"))
	testing.expect(t, strings.contains(source, "window_0 := roci.window(int(100.0), int(100.0), [2]int{int(1.0), int(2.0)}, {})"), "a window used as a value is made on lines before the statement")
	testing.expect(t, strings.contains(source, "roci.title_window(window_0, \"x\")"))
	testing.expect(t, strings.contains(source, "w = window_0"))
}

@(test)
test_tables_tweens_effects_and_canvases_are_written_with_what_the_collector_needs :: proc(t: ^testing.T) {
	result := compile(`counts = table
put counts "cat" 3
labels = table
put labels "a" "alpha"
p = { pos: { 1, 2 } }
tween p.pos to { 5, 5 } over 2 as out
level = 1
tween level to 10 over 1
effect "glow" by { amount: 0.5 }
c = canvas 10 10
draw into c [ circle at 5 5 radius 2 ]
`)
	testing.expect_value(t, len(result.problems), 0)
	source := result.source
	testing.expect(t, strings.contains(source, "counts: ^rt.Table(f64)"))
	testing.expect(t, strings.contains(source, "labels: ^rt.Table(string)"))
	testing.expect(t, strings.contains(source, "rt.put(counts, \"cat\", 3.0)"))
	testing.expect(t, strings.contains(source, "rt.put(labels, \"a\", \"alpha\")"))
	testing.expect(t, strings.contains(source, "rt.tween_vector(&rt.live(p).pos, [2]f64{5.0, 5.0}, 2.0, \"out\", &p.gc__)"), "the record a tween moves is kept while it does")
	testing.expect(t, strings.contains(source, "rt.tween_number(&level, 10.0, 1.0, \"\", nil)"))
	testing.expect(t, strings.contains(source, "rt.step_tweens()"), "the frame hook steps the tweens")
	testing.expect(t, strings.contains(source, "rt.effect(\"glow\", []roci.Effect_Value{rt.effect_number(\"amount\", 0.5)})"))
	testing.expect(t, strings.contains(source, "\trt.warm_shaders({{\"glow\", false}})\n"), "the shaders it names are translated as setup starts")
	testing.expect(t, strings.contains(source, "if rt.begin_into(c_) {"))
	testing.expect(t, strings.contains(source, "if counts != nil { rt.mark(&counts.gc__) }"), "a table held by a name is a root")
}

@(test)
test_setup_first_tells_a_mac_to_fill_the_screen_at_once_when_the_sketch_asks_for_fullscreen :: proc(t: ^testing.T) {
	full := compile("w = window size 300 200 fullscreen true\n")
	testing.expect_value(t, len(full.problems), 0)
	said := strings.index(full.source, "\troci.fullscreen_spaces(false)\n")
	testing.expect(t, said > strings.index(full.source, "setup :: proc() {") && said < strings.index(full.source, "roci.window("), "in setup, before the first window")
	plain := compile("w = window size 300 200\n")
	testing.expect(t, !strings.contains(plain.source, "fullscreen_spaces"))
}

@(test)
test_setup_translates_the_shaders_a_sketch_names_first_and_only_when_it_names_some :: proc(t: ^testing.T) {
	named := compile("draw [\n  shade \"spiral.hlsl\"\n  circle at 1 1 radius 1\n  effect \"melt.hlsl\"\n]\n")
	testing.expect_value(t, len(named.problems), 0)
	warm := strings.index(named.source, "rt.warm_shaders({{\"spiral.hlsl\", true}, {\"melt.hlsl\", false}})")
	testing.expect(t, warm > strings.index(named.source, "setup :: proc() {"), "in setup")
	plain := compile("circle at 1 1 radius 1\n")
	testing.expect(t, !strings.contains(plain.source, "warm_shaders"))
}

@(test)
test_a_list_block_that_reads_a_verbs_own_names_gets_them_as_arguments :: proc(t: ^testing.T) {
	result := compile("nums = [ 1 2 3 ]\nlearn above limit [ give keep nums [ it > limit ] ]\nprint (count (above 1))\nbyname = sort nums by [ 0 - it ]\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "keep_0 :: proc(list: ^rt.List(f64), limit: f64) -> ^rt.List(f64) {"))
	testing.expect(t, strings.contains(result.source, "keep_0(nums, limit)"))
	testing.expect(t, strings.contains(result.source, "sort_1 :: proc(list: ^rt.List(f64)) -> ^rt.List(f64) {"))
	testing.expect(t, strings.contains(result.source, "rt.sorted(list, keys, nil)"))
}

@(test)
test_a_give_ends_the_verb_and_what_follows_is_not_written :: proc(t: ^testing.T) {
	result := compile("learn sign n [\n  if n < 0 [ give \"minus\" ]\n  give \"plus\"\n  print \"never\"\n]\nprint (sign 1)\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "result__ = \"minus\"\n\t\treturn\n"), "a give sets the result and returns")
	testing.expect(t, !strings.contains(result.source, "never"), "a statement after a give is never reached")
}

@(test)
test_two_calls_that_work_something_out_are_worked_out_in_the_order_written :: proc(t: ^testing.T) {
	result := compile("c = hsb (random 255) 255 (random from 40 to 255)\nx = random 5 + random 5\nlearn pair [ give { random 3, random 3 } ]\n")
	testing.expect_value(t, len(result.problems), 0)
	source := result.source
	testing.expect(t, strings.contains(source, "order_1 := roci.random(255.0)\n"))
	testing.expect(t, strings.contains(source, "order_2 := roci.random_between(40.0, 255.0)\n"))
	testing.expect(t, strings.contains(source, "roci.hsb(order_1, 255.0, order_2)"))
	testing.expect(t, strings.contains(source, "(order_3 + order_4)"), "the two sides of a sum too")
}

@(test)
test_an_expression_asked_for_twice_is_written_once :: proc(t: ^testing.T) {
	// `add` works out its item once, even though two parts of the generator look at it
	result := compile("things = []\nadd { a: random 2, b: random 2 } to things\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect_value(t, strings.count(result.source, "roci.random(2.0)"), 2)
}

@(test)
test_scenes_are_run_by_one_draw_procedure_that_picks_the_ones_that_take_part :: proc(t: ^testing.T) {
	result := compile("scene \"a\" [\n  on enter [ print \"in\" ]\n  draw [ if frame is 3 [ go \"b\" ] ]\n]\nscene \"b\" [\n  draw [ circle at 1 1 radius 1 ]\n]\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "roci.draw(scene_draw)"))
	testing.expect(t, strings.contains(result.source, "rt.go(\"b\")"))
	testing.expect(t, strings.contains(result.source, "rt.scene_hooks"))
	testing.expect(t, strings.contains(result.source, "if name == \"enter\" && scene == 1"))
}

@(test)
test_a_message_is_copied_into_the_inbox_of_the_window_that_receives_it :: proc(t: ^testing.T) {
	result := compile("w = window size 10 10\nxs = [ 1 2 ]\non w receive m [ print count m ]\nsend w xs\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "append(&inbox_1_next, copy_1(xs))"))
	testing.expect(t, strings.contains(result.source, "inbox_1_now, inbox_1_next = inbox_1_next, inbox_1_now"))
}

@(test)
test_midi_osc_and_tcp_events_read_what_happened_through_the_runtime :: proc(t: ^testing.T) {
	result := compile("on midi down [ print midi.note ]\non osc \"/a\" [ print osc.value ]\non tcp \"chat\" [ print received.text ]\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "roci.start_midi()"))
	testing.expect(t, strings.contains(result.source, "rt.osc_match("))
	testing.expect(t, strings.contains(result.source, "rt.happening.midi"))
	testing.expect(t, strings.contains(result.source, "rt.happening.tcp"))
}

@(test)
test_saving_a_record_that_holds_itself_stops_at_a_depth :: proc(t: ^testing.T) {
	result := compile(`node = { name: "a", next: 0 }
node.next = node
save node "node.json"
`)
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "rt.datum_enter()"))
}

@(test)
test_a_list_of_mixed_kinds_is_a_list_of_boxes_and_each_use_takes_out_the_kind_it_wants :: proc(t: ^testing.T) {
	result := compile("m = [ 1 \"two\" true ]\nn = item 1 of m\ntotal = 0\nif n is 1 [ total = total + 1 ]\nprint (n + 1)\nadd 4 to m\nprint m\n")
	testing.expect_value(t, len(result.problems), 0)
	source := result.source
	testing.expect(t, strings.contains(source, "rt.list_of(rt.Box, mark_item_"), "the list holds boxes")
	testing.expect(t, strings.contains(source, "rt.box_number(1.0)"), "a number goes in a box")
	testing.expect(t, strings.contains(source, "rt.box_text(\"two\")"), "text goes in a box")
	testing.expect(t, strings.contains(source, "rt.box_bool(true)"), "true goes in a box")
	testing.expect(t, strings.contains(source, "rt.box_equal("), "a comparison of boxes compares kind and contents")
	testing.expect(t, strings.contains(source, "rt.box_arith(.Add, "), "a sum of boxes is worked out from what they hold")
	testing.expect(t, strings.contains(source, "rt.mark_box("), "the collector keeps what a box holds")
}

@(test)
test_the_arguments_of_an_osc_message_are_read_from_the_message :: proc(t: ^testing.T) {
	result := compile("on osc \"/a\" [ print osc.args ]\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "args = rt.osc_args(m)"))
}

@(test)
test_a_part_of_a_box_is_read_while_the_sketch_runs :: proc(t: ^testing.T) {
	result := compile("m = [ { 1, 2 } \"a\" ]\nfor each p in m [ print p.x ]\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "rt.box_part("))
}

@(test)
test_the_blocks_of_a_window_of_its_own_in_a_sketch_with_scenes_run_only_while_their_scene_takes_part :: proc(t: ^testing.T) {
	result := compile("other = window size 100 100\nscene \"a\" [\n  draw other [ circle at 1 1 radius 1 ]\n  draw other [ ui [ ] ]\n]\ndraw other [ circle at 2 2 radius 2 ]\n")
	testing.expect_value(t, len(result.problems), 0)
	source := result.source
	testing.expect(t, strings.contains(source, "if rt.takes_part(1) { draw_"), "a scene's block is gated")
	testing.expect(t, strings.contains(source, "roci.draw_window(other, draw_"), "the block outside every scene is registered as it is")
	testing.expect(t, strings.contains(source, "_in_scene)"), "the gated procedure is the one registered")
}

@(test)
test_files_in_a_folder_and_osc_lists_made_elsewhere_are_written_as_calls :: proc(t: ^testing.T) {
	result := compile("names = files in \"images\"\nall = files\nlist = [ 1 \"a\" true ]\nosc send \"/x\" list\nnums = [ 1 2 ]\nosc send \"/y\" nums\nosc send [ [ \"/a\" 1 ] [ \"/b\" ] ] to \"localhost\" port 9000\nosc send \"/z\" [ 1 \"a\" true ]\n")
	testing.expect_value(t, len(result.problems), 0)
	source := result.source
	testing.expect(t, strings.contains(source, "rt.files_in(\"images\")"))
	testing.expect(t, strings.contains(source, "rt.files_in(\"\")"))
	testing.expect(t, strings.contains(source, "rt.osc_args_of_boxes("))
	testing.expect(t, strings.contains(source, "rt.osc_args_of_values("))
	testing.expect(t, strings.contains(source, "rt.osc_bundle("))
	testing.expect(t, strings.contains(source, "[]rt.Osc_Arg{rt.Osc_Arg(1.0), rt.Osc_Arg(\"a\"), rt.Osc_Arg(true)}"))
}

@(test)
test_a_program_for_a_phone_ends_in_the_entry_its_app_runs :: proc(t: ^testing.T) {
	text := "c = 1\ncircle at 100 100 radius 50\n"
	src := lang.make_source("test.roci", text, 0, context.temp_allocator)
	checked := lang.check(src, registry.ALL_VERBS, nil, context.temp_allocator)
	lang.optimise(&checked.program, lang.ALL_PASSES, context.temp_allocator)
	desktop := generate(&checked.program, src, Options{sketch = "test", source = "test.roci"}, context.temp_allocator)
	testing.expect(t, strings.contains(desktop.source, "main :: proc() {\n\trun := rt.read_run(\"test\""))
	testing.expect(t, !strings.contains(desktop.source, "sdl_main"))
	testing.expect(t, !strings.contains(desktop.source, "vendor:sdl3"))

	ios := generate(&checked.program, src, Options{sketch = "test", source = "test.roci", target = "ios"}, context.temp_allocator)
	testing.expect_value(t, len(ios.problems), 0)
	testing.expect(t, strings.contains(ios.source, "import sdl \"vendor:sdl3\""))
	testing.expect(t, strings.contains(ios.source, "sdl_main :: proc \"c\" (argc: c.int, argv: [^]cstring) -> c.int {"))
	testing.expect(t, strings.contains(ios.source, "rt.use_home(string(sdl.GetBasePath()), string(cstring(sdl.GetPrefPath(\"rocinante\", \"test\"))))"))
	testing.expect(t, strings.contains(ios.source, "main :: proc() {\n\tsdl.RunApp(0, nil, sdl_main, nil)\n}"))
	testing.expect(t, strings.contains(ios.source, "sketch_main :: proc() {"))
	testing.expect(t, strings.contains(ios.source, "c_ = "), "a name of the sketch that is also an import of the program is renamed")

	android := generate(&checked.program, src, Options{sketch = "test", source = "test.roci", target = "android"}, context.temp_allocator)
	testing.expect_value(t, len(android.problems), 0)
	testing.expect(t, strings.contains(android.source, "@(export, link_name = \"rocinante_main\")"))
	testing.expect(t, strings.contains(android.source, "sdl.GetAndroidInternalStoragePath()"))
	testing.expect(t, strings.contains(android.source, "@(export, link_name = \"android_main\")"))
	testing.expect(t, !strings.contains(android.source, "\nmain :: proc() {"), "a library has no main")

	// a packaged Mac app: an ordinary main that first points the program at its bundle and its own folder
	mac := generate(&checked.program, src, Options{sketch = "test", source = "test.roci", target = "macos", app_id = "org.example.test"}, context.temp_allocator)
	testing.expect_value(t, len(mac.problems), 0)
	testing.expect(t, strings.contains(mac.source, "import sdl \"vendor:sdl3\""))
	testing.expect(t, !strings.contains(mac.source, "import \"base:runtime\""), "only what a Mac app uses is imported")
	testing.expect(t, strings.contains(mac.source, "main :: proc() {\n\t_ = sdl.SetAppMetadataProperty(sdl.PROP_APP_METADATA_IDENTIFIER_STRING, \"org.example.test\")\n\trt.enter_app(string(sdl.GetBasePath()), string(cstring(sdl.GetPrefPath(\"\", \"org.example.test\"))))\n\trun := rt.read_run("))
	testing.expect(t, !strings.contains(mac.source, "sdl_main"), "the system starts a Mac app the ordinary way")

	// a packaged Linux app starts the same way: its assets beside the program, what it writes in the app's folder under the user's data
	linux := generate(&checked.program, src, Options{sketch = "test", source = "test.roci", target = "linux", app_id = "org.example.test"}, context.temp_allocator)
	testing.expect_value(t, len(linux.problems), 0)
	testing.expect_value(t, linux.source, strings.clone(mac.source, context.temp_allocator))
	testing.expect(t, !strings.contains(linux.source, "PROP_APP_METADATA_NAME_STRING"), "with no name, SDL keeps its own")

	// a packaged FreeBSD app starts as a Linux one does
	freebsd := generate(&checked.program, src, Options{sketch = "test", source = "test.roci", target = "freebsd", app_id = "org.example.test"}, context.temp_allocator)
	testing.expect_value(t, len(freebsd.problems), 0)
	testing.expect_value(t, freebsd.source, strings.clone(mac.source, context.temp_allocator))

	// and so does a packaged OpenBSD app
	openbsd := generate(&checked.program, src, Options{sketch = "test", source = "test.roci", target = "openbsd", app_id = "org.example.test"}, context.temp_allocator)
	testing.expect_value(t, len(openbsd.problems), 0)
	testing.expect_value(t, openbsd.source, strings.clone(mac.source, context.temp_allocator))

	// and a Windows app: SDL gives the folder beside the .exe and %APPDATA%\<id> for these two
	windows := generate(&checked.program, src, Options{sketch = "test", source = "test.roci", target = "windows", app_id = "org.example.test"}, context.temp_allocator)
	testing.expect_value(t, len(windows.problems), 0)
	testing.expect_value(t, windows.source, strings.clone(mac.source, context.temp_allocator))

	// the app's name, for volume controls, given to SDL after the id; a quote in it is escaped in the Odin source
	named := generate(&checked.program, src, Options{sketch = "test", source = "test.roci", target = "linux", app_id = "org.example.test", app_name = "Wild \"Vex\""}, context.temp_allocator)
	testing.expect_value(t, len(named.problems), 0)
	testing.expect(t, strings.contains(named.source, "IDENTIFIER_STRING, \"org.example.test\")\n\t_ = sdl.SetAppMetadataProperty(sdl.PROP_APP_METADATA_NAME_STRING, \"Wild \\\"Vex\\\"\")\n\trt.enter_app("), named.source)
}

@(test)
test_saving_a_picture_writes_a_png_and_saving_data_still_writes_data :: proc(t: ^testing.T) {
	result := compile("swatch = picture from [ red blue ] size 2 1\nsave (resize swatch size 8 4) \"swatch.png\"\nsave swatch \"again.png\"\nsave [ 1 2 ] \"numbers.json\"\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect_value(t, strings.count(result.source, "rt.save_picture_file("), 2)
	testing.expect(t, strings.contains(result.source, "rt.save_data("), "a list is still data")
}

@(test)
test_round_after_a_rect_or_a_square_is_a_look_field :: proc(t: ^testing.T) {
	result := compile("rect at 1 1 size 20 10 round 4\nsquare at 0 0 size 8 round 2 as center\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "roci.rect_xywh(1.0, 1.0, 20.0, 10.0, roci.Look{round = 4.0})"))
	testing.expect(t, strings.contains(result.source, "roci.square_xys(0.0, 0.0, 8.0, roci.Look{round = 2.0}, roci.Origin.Center)"))
}

@(test)
test_a_clip_to_a_shape_is_a_call_with_the_same_words :: proc(t: ^testing.T) {
	result := compile("clip circle at 50 50 radius 20\nclip ellipse at 5 5 size 6 4 as corner\nclip rect at 0 0 size 10 10 round 3\nclip square at 0 0 size 8\nclip polygon [ { 0, 0 } { 10, 0 } { 5, 8 } ]\nclip polygon [ [ { 0, 0 } { 9, 0 } { 5, 8 } ] [ { 2, 1 } { 6, 1 } { 4, 4 } ] ]\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "rt.clip_circle_xyr(50.0, 50.0, 20.0)"), result.source)
	testing.expect(t, strings.contains(result.source, "rt.clip_ellipse_xywh(5.0, 5.0, 6.0, 4.0, roci.Look{}, roci.Origin.Corner)"), result.source)
	testing.expect(t, strings.contains(result.source, "roci.clip_rect_xywh(0.0, 0.0, 10.0, 10.0, roci.Look{round = 3.0})"), result.source)
	testing.expect(t, strings.contains(result.source, "roci.clip_square_xys(0.0, 0.0, 8.0)"), result.source)
	testing.expect(t, strings.contains(result.source, "rt.clip_polygon("), result.source)
	testing.expect(t, strings.contains(result.source, "rt.clip_polygons("), result.source)
}

@(test)
test_reverse_join_items_and_plus_on_lists_call_the_runtime :: proc(t: ^testing.T) {
	result := compile("a = [ 1 2 3 ]\nb = reverse a\nc = join a b\nd = items 2 to 3 of c\ne = a + b\nprint (count e)\nprint (count d)\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "rt.reverse("), result.source)
	testing.expect(t, strings.contains(result.source, "rt.join_lists("), result.source)
	testing.expect(t, strings.contains(result.source, "rt.items_between("), result.source)
}

@(test)
test_language_is_read_from_the_system :: proc(t: ^testing.T) {
	result := compile("said = language\nprint said\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "roci.language_name("), result.source)
}

@(test)
test_save_in_sketch_says_so_to_the_runtime :: proc(t: ^testing.T) {
	result := compile("swatch = picture from [ red blue ] size 2 1\nsave swatch \"a.png\" in sketch\nsave swatch \"b.png\"\nsave [ 1 2 ] \"c.json\" in sketch\ncircle at 1 1 radius 1\nsave \"s.png\" in sketch\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "rt.save_picture_file(swatch, \"a.png\", true)"), result.source)
	testing.expect(t, strings.contains(result.source, "rt.save_picture_file(swatch, \"b.png\", false)"), result.source)
	testing.expect(t, strings.contains(result.source, "\"c.json\", true)"), result.source)
	testing.expect(t, strings.contains(result.source, "rt.save(\"s.png\", true)"), result.source)
}

@(test)
test_a_record_a_verb_makes_without_a_field_is_checked_when_the_field_is_read :: proc(t: ^testing.T) {
	result := compile("learn words language [\n  if language is \"en\" [ give { a: \"A\", b: \"B\" } ]\n  give { a: \"A\" }\n]\nr = words \"pt\"\nprint r.b\nr.b = \"late\"\ne = copy r\nprint e.a\n")
	testing.expect_value(t, len(result.problems), 0)
	// the `{ }` that leaves `b` out says so, the read of `b` is checked and the read of `a` is not, and giving `b` a value clears it
	testing.expect(t, strings.contains(result.source, "unset__ = 2"), result.source)
	testing.expect(t, strings.contains(result.source, "rt.checked(rt.live(r), 2, &site_"), result.source)
	testing.expect(t, !strings.contains(result.source, "rt.checked(rt.live(e)"), "a is always given")
	testing.expect(t, strings.contains(result.source, "r.unset__ &= ~u64(2)"), result.source)
	testing.expect(t, strings.contains(result.source, "unset__ = r.unset__"), "a copy keeps what was left out")
	testing.expect(t, strings.contains(result.source, "rt.use_source(source_text__, \"test.roci\", source_parts__[:])"), "the program carries its sketch's text to show the line")
	// the parts outlive setup, which use_source keeps, and the text is a constant on its own line rather than inside the call
	testing.expect(t, strings.contains(result.source, "\nsource_parts__ := [?]rt.Part{\n"), result.source)
	testing.expect(t, strings.contains(result.source, "\nsource_text__ :: \"learn words language [\\n"), result.source)
	testing.expect(t, !strings.contains(result.source, "[]rt.Part{"), "no slice literal on setup's stack")
	// a record written in plain sight, and a sketch with no such place, are read directly and carry no text
	plain := compile("r = { a: 1 }\ns = { b: 2 }\nprint r.a\nprint s.b\n")
	testing.expect(t, !strings.contains(plain.source, "rt.checked"), plain.source)
	testing.expect(t, !strings.contains(plain.source, "rt.use_source"), plain.source)
}

@(test)
test_a_constant_that_is_made_by_a_line_that_runs_is_checked_when_a_verb_reads_it :: proc(t: ^testing.T) {
	result := compile("learn grab [ give HELLO.hi ]\nHELLO = { hi: \"x\", n: time }\nLOOK = { hi: \"y\" }\nlearn other [ give LOOK.hi ]\nprint (grab)\nprint (other)\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "HELLO_made__: bool"), result.source)
	testing.expect(t, strings.contains(result.source, "HELLO_made__ = true"), result.source)
	testing.expect(t, strings.contains(result.source, "rt.constant_read(HELLO, HELLO_made__, &site_"), result.source)
	// a constant that is only written down is made before everything else, so it has no flag
	testing.expect(t, !strings.contains(result.source, "LOOK_made__"), result.source)
}

@(test)
test_the_program_says_whether_the_sketch_uses_the_microphone_and_the_camera :: proc(t: ^testing.T) {
	used :: proc(t: ^testing.T, text: string) -> Uses {
		result := compile(text)
		testing.expect_value(t, len(result.problems), 0)
		return result.uses
	}
	// nothing asks a device for anything
	testing.expect_value(t, used(t, "circle at 100 100 radius 20\n"), Uses{})
	// the words alone, in a comment or in a text, ask for nothing
	testing.expect_value(t, used(t, "// mic and webcam\ntext \"mic webcam\" at 10 10\n"), Uses{})
	// the microphone: read as a value, taken as the source of `level` and `bands`, and recorded
	testing.expect_value(t, used(t, "loud = level mic\n"), Uses{microphone = true})
	testing.expect_value(t, used(t, "heard = bands mic 8\n"), Uses{microphone = true})
	testing.expect_value(t, used(t, "record mic \"voice.wav\"\n"), Uses{microphone = true})
	// sound that is played and heard through the speakers does not need the microphone
	testing.expect_value(t, used(t, "loud = level\n"), Uses{})
	// the camera: read as a picture, listed and picked
	testing.expect_value(t, used(t, "image webcam at 0 0\n"), Uses{camera = true})
	testing.expect_value(t, used(t, "cameras = webcam cameras\n"), Uses{camera = true})
	testing.expect_value(t, used(t, "webcam pick 1\n"), Uses{camera = true})
	testing.expect_value(t, used(t, "webcam pick \"front\"\n"), Uses{camera = true})
	// both
	testing.expect_value(t, used(t, "loud = level mic\nimage webcam at 0 0\n"), Uses{microphone = true, camera = true})
}

@(test)
test_the_program_says_what_a_sandboxed_app_would_need_to_be_given_keys_for :: proc(t: ^testing.T) {
	used :: proc(t: ^testing.T, text: string) -> Uses {
		result := compile(text)
		testing.expect_value(t, len(result.problems), 0)
		return result.uses
	}
	// the words in a comment or a text ask for nothing
	testing.expect_value(t, used(t, "// fetch and ask file and serial ports\ntext \"osc listen\" at 10 10\n"), Uses{})
	// going out over the network
	testing.expect_value(t, used(t, "fetch \"https://example.org/\" [\n\tn = 1\n]\n"), Uses{network_out = true})
	testing.expect_value(t, used(t, "udp send \"hi\" to \"localhost\" port 9200\n"), Uses{network_out = true})
	testing.expect_value(t, used(t, "osc send \"/a\" [ 1 ]\n"), Uses{network_out = true})
	testing.expect_value(t, used(t, "tcp connect \"chat\" to \"localhost\" port 9300\n"), Uses{network_out = true})
	testing.expect_value(t, used(t, "websocket connect \"feed\" to \"wss://example.org/\"\n"), Uses{network_out = true})
	// listening
	testing.expect_value(t, used(t, "tcp listen \"server\" port 9300\n"), Uses{network_in = true})
	testing.expect_value(t, used(t, "osc listen 8000\n"), Uses{network_in = true})
	testing.expect_value(t, used(t, "on udp 9200 [\n\tn = 1\n]\n"), Uses{network_in = true})
	// the dialogs, and serial ports and boards
	testing.expect_value(t, used(t, "ask file \"png\" [\n\tn = 1\n]\n"), Uses{files = true})
	testing.expect_value(t, used(t, "ports = serial ports\n"), Uses{serial = true})
	testing.expect_value(t, used(t, "firmata connect \"uno\"\n"), Uses{serial = true})
	// several at once
	testing.expect_value(t, used(t, "osc listen 8000\nosc send \"/a\" [ 1 ]\n"), Uses{network_in = true, network_out = true})
}

@(test)
test_a_name_a_verb_first_gives_a_value_inside_a_block_is_declared_at_the_top_of_the_verb :: proc(t: ^testing.T) {
	result := compile("learn spot_in_push [\n\tpush [\n\t\tat_x = 100\n\t\tcircle at at_x 100 radius 40\n\t]\n]\nlearn spot_in_canvas pic [\n\tdraw into pic [\n\t\tr = 20\n\t\tcircle at 50 50 radius r\n\t]\n]\nlearn spot_in_with [\n\twith fill red [\n\t\tw = 5\n\t\tcircle at w w radius w\n\t]\n]\npic = canvas 100 100\nspot_in_canvas pic\ndraw [\n\tspot_in_push\n\tspot_in_with\n\timage pic at 0 0 width 100\n]\n")
	testing.expect_value(t, len(result.problems), 0)
	for name in ([]string{"at_x", "r", "w"}) {
		testing.expectf(t, strings.contains(result.source, fmt.tprintf("%s: f64", name)), "%s is not declared in:\n%s", name, result.source)
	}
}

@(test)
test_a_division_that_may_have_a_divisor_of_0_is_written_with_its_place_and_a_sure_one_is_not :: proc(t: ^testing.T) {
	result := compile("n = 0 + floor time\nv = { 1, 2 }\nprint (10 / n)\nprint (10 % n)\nprint (10 / 4)\nprint (v / n)\nprint (v / v)\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "rt.divide_at("), result.source)
	testing.expect(t, strings.contains(result.source, "rt.modulo_at("), result.source)
	testing.expect(t, strings.contains(result.source, "rt.divide_vector_by_at("), result.source)
	testing.expect(t, strings.contains(result.source, "rt.divide_vector_at("), result.source)
	testing.expect(t, strings.contains(result.source, "rt.Site{start = "), result.source)
	// a divisor written as a number that is not 0 cannot fail, and carries no place
	sure := compile("print (10 / 4)\n")
	testing.expect(t, !strings.contains(sure.source, "_at("), sure.source)
	testing.expect(t, !strings.contains(sure.source, "rt.use_source"), sure.source)
}

@(test)
test_print_makes_its_text_in_the_memory_of_the_frame_and_not_in_the_program :: proc(t: ^testing.T) {
	result := compile("n = 2\nprint n\nprint \"hi\"\nprint [ 1 2 ]\nprint { 1, 2 }\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, ", context.temp_allocator))"), "the text is in the temporary memory a frame frees")
	testing.expect(t, !strings.contains(result.source, "rt.show(") || !strings.contains(result.source, ", context.allocator))"), "no text of a print is left for ever")
}

@(test)
test_a_sketch_that_receives_messages_gives_its_inboxes_back_when_asked_and_one_that_does_not_has_nothing_to_give :: proc(t: ^testing.T) {
	received := compile("w = window size 10 10\nxs = [ 1 2 ]\non w receive m [ print count m ]\nsend w xs\n")
	testing.expect_value(t, len(received.problems), 0)
	testing.expect(t, strings.contains(received.source, "release_inboxes :: proc() {\n\tdelete(inbox_1_now)\n\tdelete(inbox_1_next)\n}"))
	testing.expect(t, strings.contains(received.source, "setup :: proc() {\n\trt.at_end(release_inboxes)\n"))
	plain := compile("print 1\n")
	testing.expect(t, !strings.contains(plain.source, "release_inboxes"))
	testing.expect(t, !strings.contains(plain.source, "rt.at_end"))
}

@(test)
test_the_bundle_program_runs_the_sketch_its_first_argument_names :: proc(t: ^testing.T) {
	source := bundle_main({"circle", "life"}, context.temp_allocator)
	testing.expect(t, strings.contains(source, "package main"))
	testing.expect(t, strings.contains(source, "import s0 \"circle\"\nimport s1 \"life\"\n"))
	testing.expect(t, strings.contains(source, "case \"circle\":\n\t\ts0.main()"))
	testing.expect(t, strings.contains(source, "case \"life\":\n\t\ts1.main()"))
	testing.expect(t, strings.contains(source, "os.args = rest[:]"), "the sketch's own arguments follow its name")
	testing.expect(t, strings.contains(source, "case:\n\t\tos.exit(2)"), "a name that is none of them stops the program")
	none := bundle_main({}, context.temp_allocator)
	testing.expect(t, !strings.contains(none, "import s0"))
}

@(test)
test_a_sketch_in_a_bundle_gets_a_package_of_its_own :: proc(t: ^testing.T) {
	testing.expect_value(t, bundle_package("circle", context.temp_allocator), "sketch_circle")
	testing.expect_value(t, bundle_package("a-b c.1", context.temp_allocator), "sketch_a_b_c_1")
	testing.expect_value(t, bundle_package("", context.temp_allocator), "sketch_")
}

@(test)
test_the_look_of_the_widgets_is_chosen_through_the_runtime_and_the_core :: proc(t: ^testing.T) {
	result := compile("ui accent tomato\nui size 22\nui font \"Inter Bold\"\nui [ if button \"plain\" [\n  ui accent (rgb 0 0 255)\n  ui size 0\n  ui font \"Inter\"\n] ]\n")
	testing.expect_value(t, len(result.problems), 0)
	testing.expect(t, strings.contains(result.source, "roci.ui_accent("))
	testing.expect(t, strings.contains(result.source, "roci.ui_text_size(22.0)"))
	testing.expect(t, strings.contains(result.source, "rt.ui_font(\"Inter Bold\")"))
	testing.expect(t, strings.contains(result.source, "roci.ui_text_size(0.0)"))
	testing.expect(t, strings.contains(result.source, "rt.ui_font(\"Inter\")"))
}

@(test)
test_as_wireframe_reaches_the_look_of_a_3d_shape_and_of_a_model :: proc(t: ^testing.T) {
	result := compile("box at 0 0 0 size 10 as wireframe thickness 2\nsphere at 0 0 0 radius 5 as solid\nmodel \"ship.glb\" at 0 0 0 size 50 as wireframe\nmodel \"ship.glb\" at 0 0 0 size 50\n")
	// a model file is not found by the checker, so it is only said, not drawn
	testing.expect(t, strings.contains(result.source, "roci.box_xyz_side(0.0, 0.0, 0.0, 10.0, roci.Look{thickness = 2.0, wireframe = true})") || strings.contains(result.source, "wireframe = true"), result.source)
	testing.expect(t, strings.contains(result.source, "rt.model(\"ship.glb\", [3]f64{0.0, 0.0, 0.0}, 50.0, roci.Look{wireframe = true})"), result.source)
	testing.expect(t, strings.contains(result.source, "rt.model(\"ship.glb\", [3]f64{0.0, 0.0, 0.0}, 50.0)"), result.source)
	solid := strings.count(result.source, "wireframe = true")
	testing.expect_value(t, solid, 2) // the box and the first model; `as solid` writes nothing
}

@(test)
test_remember_and_recall_of_lists_and_records_are_compiled :: proc(t: ^testing.T) {
	result := compile("saves = [ { zone: 3, name: \"kelp\", herd: [ { n: 2 } ], aim: { 1, 2 }, met: [ true ] } ]\nremember \"saves\" saves in vault\nback = recall \"saves\" in vault start [ ]\nnums = recall \"nums\"\nremember \"nums\" [ 1 2 ]\nprint (count back)\nprint (count nums)\n")
	testing.expect_value(t, len(result.problems), 0)
	// a writer and a reader for each kind that is kept, a record's fields by their names, and the file's words for each item
	testing.expect(t, strings.contains(result.source, "rt.remember_stored(true, \"saves\", store_"), result.source)
	testing.expect(t, strings.contains(result.source, "rt.recall_stored(true, \"saves\", "), result.source)
	testing.expect(t, strings.contains(result.source, "rt.stored_record({\"zone\", rt.stored_number(r.zone)}"), result.source)
	testing.expect(t, strings.contains(result.source, "case \"name\":"), result.source)
	testing.expect(t, strings.contains(result.source, "rt.unstored_list(v, "), result.source)
	// no start: an empty list of the kind
	testing.expect(t, strings.contains(result.source, "rt.recall_stored(false, \"nums\", rt.new_list(f64"), result.source)
}

