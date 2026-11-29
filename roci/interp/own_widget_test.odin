// SPDX-License-Identifier: 0BSD
package interp

import "../"
import "../platform"
import "../ui"
import "core:testing"

BUTTON_SKETCH :: `clicks = 0
held_now = false
ui [
  w = widget "go" at 20 20 size 80 30
  if w.pressed [ clicks = clicks + 1 ]
  held_now = w.held
]
`

@(private = "file")
record_of :: proc(w: roci.Window, text: string) -> (ui.Record, bool) {
	for r in roci.ui_records(w) {
		if r.label == text {
			return r, true
		}
	}
	return {}, false
}

@(test)
test_a_widget_of_the_sketchs_own_is_a_button_that_says_the_frame_it_was_pressed :: proc(t: ^testing.T) {
	p := run_text(t, BUTTON_SKETCH, 4)
	defer finish(p)
	w := first_window()
	record, found := record_of(w, "go")
	if !testing.expect(t, found, "a widget is noted for a screen reader") {return}
	testing.expect_value(t, record.role, ui.Role.Button)
	testing.expect_value(t, record.rect.max.x - record.rect.min.x, 80)
	testing.expect_value(t, record.rect.max.y - record.rect.min.y, 30)
	testing.expect_value(t, record.rect.min.x, 20)
	click_widget(t, w, "go")
	testing.expect_value(t, as_number(global_named(p, "clicks")), 1) // true on the one frame only
	steps(3)
	testing.expect_value(t, as_number(global_named(p, "clicks")), 1)
	click_widget(t, w, "go")
	testing.expect_value(t, as_number(global_named(p, "clicks")), 2)
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_the_pointer_over_a_widget_is_hovering_and_held_and_says_where :: proc(t: ^testing.T) {
	p := run_text(t, `hovering = false
held_now = false
at_x = 0
at_y = 0
ui [
  w = widget "pad" at 20 20 size 100 50
  hovering = w.hovered
  held_now = w.held
  at_x = w.across
  at_y = w.down
]
`, 4)
	defer finish(p)
	w := first_window()
	record, _ := record_of(w, "pad")
	x, y := record.rect.min.x + 75, record.rect.min.y + 10
	steps(3, {platform.Mouse_Moved{window = platform.Window_Id(w), x = x, y = y}})
	testing.expect_value(t, as_bool(global_named(p, "hovering")), true)
	testing.expect_value(t, as_bool(global_named(p, "held_now")), false)
	testing.expect(t, abs(as_number(global_named(p, "at_x")) - 0.75) < 0.01, "three quarters across")
	testing.expect(t, abs(as_number(global_named(p, "at_y")) - 0.2) < 0.01, "a fifth down")
	steps(3, {mouse_at(w, x, y, true)})
	testing.expect_value(t, as_bool(global_named(p, "held_now")), true)
	steps(3, {mouse_at(w, x, y, false)})
	testing.expect_value(t, as_bool(global_named(p, "held_now")), false)
	// away from it nothing is hovered, and the pointer's place stays inside the area
	steps(3, {platform.Mouse_Moved{window = platform.Window_Id(w), x = 600, y = 400}})
	testing.expect_value(t, as_bool(global_named(p, "hovering")), false)
	testing.expect_value(t, as_number(global_named(p, "at_x")), 1)
	testing.expect_value(t, as_number(global_named(p, "at_y")), 1)
}

@(test)
test_a_toggle_widget_keeps_its_value_turns_over_when_pressed_and_starts_where_told :: proc(t: ^testing.T) {
	p := run_text(t, `lamp = false
level = -1
ui [
  w = widget "lamp" at 20 20 size 40 40 as toggle
  lamp = w.on
  level = w.value
]
`, 4)
	defer finish(p)
	w := first_window()
	record, _ := record_of(w, "lamp")
	testing.expect_value(t, record.role, ui.Role.Toggle)
	testing.expect_value(t, as_bool(global_named(p, "lamp")), false)
	click_widget(t, w, "lamp")
	testing.expect_value(t, as_bool(global_named(p, "lamp")), true)
	testing.expect_value(t, as_number(global_named(p, "level")), 1)
	click_widget(t, w, "lamp")
	testing.expect_value(t, as_bool(global_named(p, "lamp")), false)
	testing.expect_value(t, as_number(global_named(p, "level")), 0)
	// it starts on when `start` says
	q := run_text(t, "lamp = false\nui [\n  w = widget \"lit\" at 20 20 size 40 40 as toggle start 1\n  lamp = w.on\n]\n", 4)
	defer finish(q)
	testing.expect_value(t, as_bool(global_named(q, "lamp")), true)
}

@(test)
test_a_slider_widget_follows_the_pointer_across_its_area_and_keeps_inside_its_range :: proc(t: ^testing.T) {
	p := run_text(t, `amount = -1
ui [
  w = widget "amount" at 20 20 size 200 30 as slider from 10 to 50 start 20
  amount = w.value
]
`, 4)
	defer finish(p)
	w := first_window()
	record, _ := record_of(w, "amount")
	testing.expect_value(t, record.role, ui.Role.Slider)
	testing.expect_value(t, record.low, 10)
	testing.expect_value(t, record.high, 50)
	testing.expect_value(t, as_number(global_named(p, "amount")), 20) // starts at `start`
	y := record.rect.min.y + 15
	x := record.rect.min.x + 150 // three quarters across
	steps(3, {platform.Mouse_Moved{window = platform.Window_Id(w), x = x, y = y}})
	steps(3, {mouse_at(w, x, y, true)})
	testing.expect(t, abs(as_number(global_named(p, "amount")) - 40) < 0.5, "three quarters of the way from 10 to 50")
	// dragged past the right end it stops at the top of the range
	steps(3, {platform.Mouse_Moved{window = platform.Window_Id(w), x = 900, y = y}})
	testing.expect_value(t, as_number(global_named(p, "amount")), 50)
	steps(3, {mouse_at(w, 900, y, false)})
	testing.expect_value(t, as_number(global_named(p, "amount")), 50) // kept when let go
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_a_value_of_a_widget_survives_a_reload :: proc(t: ^testing.T) {
	p := run_text(t, `lit = false
ui [
  w = widget "lamp" at 20 20 size 40 40 as toggle
  lit = w.on
]
`, 4)
	w := first_window()
	click_widget(t, w, "lamp")
	testing.expect_value(t, as_bool(global_named(p, "lit")), true)
	after, _ := reload(p, "lit = false\nui [\n  w = widget \"lamp\" at 20 20 size 40 40 as toggle\n  lit = w.on\n]\n")
	defer finish_all() // frees the interpreter the reload replaced as well
	steps(4)
	testing.expect_value(t, as_bool(global_named(after, "lit")), true) // kept, though `start` is not written
}

@(test)
test_a_widget_made_in_a_loop_is_one_for_each_time_round_and_a_pressed_slider_widget_has_the_focus :: proc(t: ^testing.T) {
	p := run_text(t, `ui [
  for i from 1 to 3 [
    w = widget "cell" at (20 + i * 60) 20 size 40 40 as toggle
  ]
  v = widget "level" at 20 100 size 200 30 as slider from 0 to 100 start 50
]
`, 4)
	defer finish(p)
	cells := 0
	for r in roci.ui_records(first_window()) {
		if r.label == "cell" {
			cells += 1
		}
	}
	testing.expect_value(t, cells, 3)
	// the arrow keys move a focused slider widget by a hundredth of the range, as they move a built-in slider
	w := first_window()
	record, _ := record_of(w, "level")
	steps(3, {platform.Mouse_Moved{window = platform.Window_Id(w), x = record.rect.min.x + 100, y = record.rect.min.y + 15}})
	steps(3, {mouse_at(w, record.rect.min.x + 100, record.rect.min.y + 15, true)})
	steps(3, {mouse_at(w, record.rect.min.x + 100, record.rect.min.y + 15, false)}) // pressed and let go: it has focus
	focused, _ := record_of(w, "level")
	testing.expect(t, focused.focused, "it has the keyboard focus")
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_the_own_widgets_example_lights_its_lamp_moves_its_fader_and_counts_its_presses :: proc(t: ^testing.T) {
	p := run_text(t, example_text("own_widgets"), 6)
	defer finish(p)
	w := first_window()
	lamp, found := record_of(w, "lamp")
	testing.expect(t, found && lamp.role == .Toggle && lamp.value == 0)
	fader, _ := record_of(w, "volume")
	testing.expect(t, fader.role == .Slider && fader.value == 35)
	click_widget(t, w, "lamp")
	lamp, _ = record_of(w, "lamp")
	testing.expect_value(t, lamp.value, 1)
	click_widget(t, w, "pad")
	click_widget(t, w, "pad")
	testing.expect_value(t, as_number(global_named(p, "presses")), 2)
	testing.expect_value(t, len(p.errors), 0)
}
