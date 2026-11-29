// SPDX-License-Identifier: 0BSD
package roci

import "core:math"
import "core:testing"

@(test)
test_no_pads_plugged_in :: proc(t: ^testing.T) {
	start_headless(1)
	defer shutdown()
	step()
	testing.expect_value(t, len(gamepads()), 0)
	testing.expect_value(t, len(joysticks()), 0)
	_, ok := gamepad()
	testing.expect(t, !ok)
	testing.expect(t, pads_in == nil, "a headless sketch opens no device")
	testing.expect(t, !rumble(1, 1), "nothing to shake")
}

@(test)
test_fed_gamepads_are_what_is_plugged_in :: proc(t: ^testing.T) {
	start_headless(1)
	defer shutdown()
	feed_pads({
		{id = 7, name = "First", bottom = true, left_stick = {0.5, -1}, dpad = {1, 0}, left_trigger = 0.25, extra = {2 = true}},
		{id = 9, name = "Second", start = true, right_shoulder = true},
	})
	step()
	all := gamepads()
	testing.expect_value(t, len(all), 2)
	testing.expect_value(t, all[0].name, "First")
	testing.expect(t, all[0].bottom && !all[0].right)
	testing.expect_value(t, all[0].left_stick, [2]f64{0.5, -1})
	testing.expect_value(t, all[0].dpad, [2]f64{1, 0})
	testing.expect_value(t, all[0].left_trigger, 0.25)
	testing.expect(t, all[0].extra[2] && !all[0].extra[0])
	testing.expect(t, all[1].start && all[1].right_shoulder && !all[1].bottom)
	first, ok := gamepad()
	testing.expect(t, ok && first.id == 7)
	// the pads stay as fed from frame to frame, and unplugging them takes them away
	step()
	testing.expect_value(t, len(gamepads()), 2)
	feed_pads(nil)
	testing.expect_value(t, len(gamepads()), 0)
	_, found := gamepad()
	testing.expect(t, !found)
}

@(test)
test_fed_joysticks_keep_their_lists :: proc(t: ^testing.T) {
	start_headless(1)
	defer shutdown()
	axes := []f64{-1, 0, 0.5}
	buttons := []bool{false, true, false, false, true}
	feed_pads(nil, {{id = 3, name = "Flight stick", axes = axes, buttons = buttons}})
	// the lists were copied: changing the originals changes nothing
	axes[0], buttons[1] = 9, false
	list := joysticks()
	testing.expect_value(t, len(list), 1)
	testing.expect_value(t, list[0].name, "Flight stick")
	testing.expect_value(t, len(list[0].axes), 3)
	testing.expect_value(t, list[0].axes[0], -1)
	testing.expect(t, list[0].buttons[1] && list[0].buttons[4])
	testing.expect_value(t, len(gamepads()), 0)
}

// Feeding again replaces everything, and a sketch started again begins with nothing plugged in.
@(test)
test_feeding_replaces_and_shutdown_forgets :: proc(t: ^testing.T) {
	start_headless(1)
	feed_pads({{id = 1, name = "A"}}, {{id = 2, name = "B", axes = {1}}})
	feed_pads({{id = 5, name = "C"}})
	testing.expect_value(t, len(gamepads()), 1)
	testing.expect_value(t, gamepads()[0].id, 5)
	testing.expect_value(t, len(joysticks()), 0)
	shutdown()
	start_headless(1)
	defer shutdown()
	testing.expect_value(t, len(gamepads()), 0)
}

// Rumble goes to the pad asked for, the first when none is said, and to no pad when there is none.
@(test)
test_rumble_goes_to_the_pad_asked_for :: proc(t: ^testing.T) {
	start_headless(1)
	defer shutdown()
	testing.expect(t, !rumble(50, 1), "no pads, nothing to shake")
	feed_pads({{id = 7, name = "One"}, {id = 9, name = "Two"}})
	testing.expect(t, rumble(80, 0.5))
	testing.expect(t, rumble(30, 2, 2))
	testing.expect(t, !rumble(30, 2, 3), "there is no third pad")
	testing.expect(t, rumble(10, 1, 0), "pad 0 is the first")
	got := rumble_requests()
	testing.expect_value(t, len(got), 3)
	testing.expect_value(t, got[0], Rumble_Request{7, 80, 0.5})
	testing.expect_value(t, got[1], Rumble_Request{9, 30, 2})
	testing.expect_value(t, got[2], Rumble_Request{7, 10, 1})
}

@(test)
test_a_pads_motion_is_read_in_the_units_and_axes_of_a_phones :: proc(t: ^testing.T) {
	// SDL's readings of a pad held in front of you are those of a phone in its natural orientation: the accelerometer feels the reaction
	// to gravity (up, away from the ground), the gyroscope turns counter-clockwise in radians a second
	flat, _ := pad_motion({0, 0, STANDARD_GRAVITY}, {})
	testing.expect_value(t, flat, [3]f64{0, 0, 1}) // lying flat, face up
	upright, _ := pad_motion({0, STANDARD_GRAVITY, 0}, {})
	testing.expect_value(t, upright, [3]f64{0, 1, 0}) // held up in front of you
	right, _ := pad_motion({-STANDARD_GRAVITY, 0, 0}, {})
	testing.expect_value(t, right, [3]f64{1, 0, 0}) // its right side down
	// the phone's own conversion gives the same for the same readings
	phone := motion_to_screen({0, 0, STANDARD_GRAVITY} / -STANDARD_GRAVITY, .Natural)
	testing.expect_value(t, phone, flat)
	_, turning := pad_motion({}, {math.PI, 0, 0})
	testing.expect_value(t, turning, [3]f64{180, 0, 0}) // half a turn a second about x
	_, back := pad_motion({}, {0, math.PI / 2, -math.PI / 4})
	testing.expect_value(t, back, [3]f64{0, -90, 45}) // y and z turn the other way, as the screen's y and z point the other way
}

@(test)
test_a_fed_pad_with_motion_says_so_and_one_without_reads_zeros :: proc(t: ^testing.T) {
	start_headless(1)
	defer shutdown()
	feed_pads({
		{id = 1, name = "Moving", has_motion = true, accelerometer = {0.5, 0, 0.8}, gyroscope = {10, 20, 30}},
		{id = 2, name = "Plain"},
	})
	list := gamepads()
	testing.expect_value(t, len(list), 2)
	testing.expect(t, list[0].has_motion && list[0].accelerometer == {0.5, 0, 0.8} && list[0].gyroscope == {10, 20, 30})
	testing.expect(t, !list[1].has_motion && list[1].accelerometer == {} && list[1].gyroscope == {})
}
