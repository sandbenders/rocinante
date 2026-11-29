// SPDX-License-Identifier: 0BSD
package ui

import "core:testing"
import sdl "vendor:sdl3"

import "../gfx"

// A widget the sketch draws itself, of each of the three kinds, and what the sketch was told of each.
Own :: struct {
	presses:    int,
	button_was: Own_Widget,
	lamp:       f32,
	lamp_was:   Own_Widget,
	level:      f32,
	level_was:  Own_Widget,
	none:       f32, // a button's value, which is never touched
}

@(thread_local) own_form: Own

own_body :: proc(s: ^State) {
	f := &own_form
	f.button_was = own_widget(s, "pad", {80, 30}, .Button, &f.none, 0, 0)
	if f.button_was.pressed {
		f.presses += 1
	}
	f.lamp_was = own_widget(s, "lamp", {40, 40}, .Toggle, &f.lamp, 0, 1)
	f.level_was = own_widget(s, "level", {200, 24}, .Slider, &f.level, 0, 100)
}

own_start :: proc() -> ^State {
	own_form = {level = 50}
	s := create(gfx.INTER_REGULAR)
	placed_frames(s, own_body)
	return s
}

own_press :: proc(s: ^State, code: sdl.Scancode) {
	key(s, code, true, {})
	placed_frames(s, own_body)
	key(s, code, false, {})
	placed_frames(s, own_body)
}

@(test)
test_tab_reaches_a_widget_of_the_sketchs_own_and_enter_and_space_press_it :: proc(t: ^testing.T) {
	s := own_start()
	defer destroy(s)
	testing.expect_value(t, own_form.presses, 0)
	own_press(s, .TAB)
	role, name := focused_node(s)
	testing.expect(t, role == .Button && name == "pad", "tab reaches the button first")
	testing.expect(t, own_form.button_was.focused, "and says it has the focus")
	own_press(s, .RETURN)
	testing.expect_value(t, own_form.presses, 1)
	own_press(s, .SPACE)
	testing.expect_value(t, own_form.presses, 2)
	// pressed is true the frame it is pressed and not after
	placed_frames(s, own_body)
	testing.expect_value(t, own_form.presses, 2)
	// a widget that is not focused is not pressed by Enter
	own_press(s, .TAB)
	own_press(s, .RETURN)
	testing.expect_value(t, own_form.presses, 2)
}

@(test)
test_a_toggle_widget_turns_over_with_space_and_a_slider_widget_moves_with_the_arrow_keys_inside_its_range :: proc(t: ^testing.T) {
	s := own_start()
	defer destroy(s)
	own_press(s, .TAB)
	own_press(s, .TAB)
	role, name := focused_node(s)
	testing.expect(t, role == .Check_Box && name == "lamp", "the toggle is a check box to a screen reader")
	testing.expect_value(t, own_form.lamp, 0)
	own_press(s, .SPACE)
	testing.expect_value(t, own_form.lamp, 1)
	testing.expect(t, own_form.lamp_was.changed || own_form.lamp_was.value == 1, "its value is told")
	own_press(s, .SPACE)
	testing.expect_value(t, own_form.lamp, 0)
	own_press(s, .TAB)
	role, name = focused_node(s)
	testing.expect(t, role == .Slider && name == "level", "the slider is a slider to a screen reader")
	own_press(s, .RIGHT)
	own_press(s, .UP)
	testing.expect(t, abs(own_form.level - 52) < 0.001, "right and up each add a hundredth of the range")
	own_press(s, .LEFT)
	own_press(s, .DOWN)
	own_press(s, .DOWN)
	testing.expect(t, abs(own_form.level - 49) < 0.001, "left and down take it away")
	role, name = focused_node(s)
	testing.expect(t, role == .Slider && name == "level", "the arrows never moved the focus")
	for _ in 0 ..< 120 {
		own_press(s, .RIGHT)
	}
	testing.expect_value(t, own_form.level, 100)
	for _ in 0 ..< 120 {
		own_press(s, .LEFT)
	}
	testing.expect_value(t, own_form.level, 0)
}

@(test)
test_a_screen_reader_presses_toggles_and_moves_the_widgets_of_the_sketchs_own :: proc(t: ^testing.T) {
	s := own_start()
	defer destroy(s)
	tree := build_tree(s, "test")
	pad, found_pad := node_named(tree, "pad")
	lamp, found_lamp := node_named(tree, "lamp")
	level, found_level := node_named(tree, "level")
	destroy_tree(&tree)
	testing.expect(t, found_pad && found_lamp && found_level, "each is a node of the tree")
	push_action(s, pad, .Click)
	push_action(s, lamp, .Click)
	push_action(s, level, .Increment)
	placed_frames(s, own_body)
	testing.expect_value(t, own_form.presses, 1)
	testing.expect_value(t, own_form.lamp, 1)
	testing.expect_value(t, own_form.level, 51)
	push_action(s, level, .Set_Value, 25)
	push_action(s, level, .Decrement)
	placed_frames(s, own_body)
	testing.expect(t, own_form.level >= 24 && own_form.level <= 25, "set, then a step down")
	push_action(s, level, .Set_Value, 500)
	placed_frames(s, own_body)
	testing.expect_value(t, own_form.level, 100) // kept inside the range
}

@(test)
test_a_widget_of_the_sketchs_own_is_noted_with_its_role_its_place_and_its_range :: proc(t: ^testing.T) {
	s := own_start()
	defer destroy(s)
	roles := map[string]Role{}
	defer delete(roles)
	for r in s.finished {
		roles[r.label] = r.role
		switch r.label {
		case "pad":
			testing.expect_value(t, r.rect.max.x - r.rect.min.x, 80)
			testing.expect_value(t, r.rect.max.y - r.rect.min.y, 30)
		case "level":
			testing.expect_value(t, r.low, 0)
			testing.expect_value(t, r.high, 100)
			testing.expect_value(t, r.step, 1)
			testing.expect_value(t, r.value, 50)
			testing.expect_value(t, r.text, "50.00")
		}
	}
	testing.expect(t, roles["pad"] == .Button && roles["lamp"] == .Toggle && roles["level"] == .Slider)
}
