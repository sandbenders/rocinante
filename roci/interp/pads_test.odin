// SPDX-License-Identifier: 0BSD
package interp

import "../"
import "../folder"
import "core:testing"
import sdl "vendor:sdl3"

// With nothing plugged in `gamepad` is a pad at rest that says so, and both lists are empty.
@(test)
test_no_gamepad_is_a_pad_at_rest :: proc(t: ^testing.T) {
	p := run_text(t, `
plugged = gamepad.connected
bottom = gamepad.bottom
stick = gamepad.leftstick
shoulders = gamepads
sticks = joysticks
extras = gamepad.extra
`, 1)
	defer finish(p)
	testing.expect_value(t, as_bool(global_named(p, "plugged")), false)
	testing.expect_value(t, as_bool(global_named(p, "bottom")), false)
	testing.expect_value(t, as_pair(global_named(p, "stick")), [2]f64{0, 0})
	testing.expect_value(t, len(as_list(global_named(p, "shoulders")).items), 0)
	testing.expect_value(t, len(as_list(global_named(p, "sticks")).items), 0)
	testing.expect_value(t, len(as_list(global_named(p, "extras")).items), roci.PAD_EXTRA_COUNT)
	testing.expect_value(t, len(p.errors), 0)
}

// A sketch reads the first pad's buttons and sticks, every pad in a list, and a joystick's lists; a
// pad plugged in while it runs is there on the next frame, and one unplugged is gone.
@(test)
test_a_sketch_reads_gamepads_and_joysticks :: proc(t: ^testing.T) {
	p := run_text(t, `
draw [
  first_on = gamepad.connected
  first_name = gamepad.name
  jumping = gamepad.bottom
  steer = gamepad.leftstick
  dir = gamepad.dpad
  pull = gamepad.righttrigger
  pressed_in = gamepad.leftstickpress
  total = 0
  for each pad in gamepads [ total = total + pad.id ]
  made = count gamepads
  wheel_axis = 0
  pressed_buttons = 0
  for each stick in joysticks [
    wheel_axis = item 2 of stick.axes
    for each b in stick.buttons [ if b [ pressed_buttons = pressed_buttons + 1 ] ]
  ]
]
`, 1)
	defer finish(p)
	roci.feed_pads({
		{id = 4, name = "Pad one", bottom = true, left_stick = {0.5, -0.25}, dpad = {-1, 0}, right_trigger = 0.75, left_stick_press = true},
		{id = 6, name = "Pad two"},
	}, {{id = 2, name = "Wheel", axes = {0, -1}, buttons = {true, false, true}}})
	roci.step()
	testing.expect_value(t, as_bool(global_named(p, "first_on")), true)
	testing.expect_value(t, as_text(global_named(p, "first_name")), "Pad one")
	testing.expect_value(t, as_bool(global_named(p, "jumping")), true)
	testing.expect_value(t, as_pair(global_named(p, "steer")), [2]f64{0.5, -0.25})
	testing.expect_value(t, as_pair(global_named(p, "dir")), [2]f64{-1, 0})
	testing.expect_value(t, as_number(global_named(p, "pull")), 0.75)
	testing.expect_value(t, as_bool(global_named(p, "pressed_in")), true)
	testing.expect_value(t, as_number(global_named(p, "total")), 10)
	testing.expect_value(t, as_number(global_named(p, "made")), 2)
	testing.expect_value(t, as_number(global_named(p, "wheel_axis")), -1)
	testing.expect_value(t, as_number(global_named(p, "pressed_buttons")), 2)
	// the first pad is unplugged: the second becomes the first
	roci.feed_pads({{id = 6, name = "Pad two", top = true}})
	roci.step()
	testing.expect_value(t, as_text(global_named(p, "first_name")), "Pad two")
	testing.expect_value(t, as_bool(global_named(p, "jumping")), false)
	testing.expect_value(t, as_number(global_named(p, "made")), 1)
	testing.expect_value(t, as_number(global_named(p, "wheel_axis")), 0)
	// and with none left the pad is at rest again
	roci.feed_pads(nil)
	roci.step()
	testing.expect_value(t, as_bool(global_named(p, "first_on")), false)
	testing.expect_value(t, as_text(global_named(p, "first_name")), "")
	testing.expect_value(t, len(p.errors), 0)
}

// `rumble` shakes the first pad for half a second unless told otherwise, and a sketch with no pad
// goes on without a word.
@(test)
test_rumble_in_a_sketch :: proc(t: ^testing.T) {
	p := run_text(t, "on key \"a\" [ rumble 80 ]\non key \"b\" [ rumble 40 for 2 player 2 ]\ndraw [ circle at 10 10 radius 5 ]\n", 1)
	defer finish(p)
	w := first_window()
	roci.step({key_event(w, sdl.Scancode.A)})
	roci.step({key_event(w, sdl.Scancode.A, false)})
	testing.expect_value(t, len(roci.rumble_requests()), 0)
	testing.expect_value(t, len(p.errors), 0)
	roci.feed_pads({{id = 3, name = "One"}, {id = 5, name = "Two"}})
	roci.step({key_event(w, sdl.Scancode.A)})
	roci.step({key_event(w, sdl.Scancode.A, false)})
	roci.step({key_event(w, sdl.Scancode.B)})
	roci.step({key_event(w, sdl.Scancode.B, false)})
	got := roci.rumble_requests()
	if !testing.expectf(t, len(got) == 2, "requests: %v, errors: %v, window %v", got, p.errors, w) {
		return
	}
	testing.expect_value(t, got[0], roci.Rumble_Request{3, 80, 0.5})
	testing.expect_value(t, got[1], roci.Rumble_Request{5, 40, 2})
	testing.expect_value(t, len(p.errors), 0)
}

// The gamepad example: with no pad it asks for one; each pad plugged in gets a panel, and the bottom
// button of a pad shakes it once for each press, not once a frame.
@(test)
test_the_gamepad_example_follows_the_pads :: proc(t: ^testing.T) {
	program, problem := folder.read_program("examples/gamepad/sketch.roci")
	testing.expect_value(t, problem, "")
	roci.start_headless(1)
	defer roci.shutdown()
	p, ok := load_files(program.files)
	defer destroy(p)
	if !testing.expect(t, ok, "the example has errors") {
		return
	}
	start(p)
	roci.step()
	testing.expect_value(t, len(roci.rumble_requests()), 0)
	roci.feed_pads({{id = 4, name = "One", bottom = true}, {id = 6, name = "Two"}})
	roci.step()
	roci.step()
	roci.step()
	got := roci.rumble_requests()
	testing.expect_value(t, len(got), 1) // held for three frames, shaken once
	testing.expect_value(t, got[0], roci.Rumble_Request{4, 60, 0.3})
	// let go and press again, and the second pad's button shakes the second pad
	roci.feed_pads({{id = 4, name = "One"}, {id = 6, name = "Two", bottom = true}})
	roci.step()
	roci.feed_pads({{id = 4, name = "One", bottom = true}, {id = 6, name = "Two", bottom = true}})
	roci.step()
	roci.step()
	got = roci.rumble_requests()
	testing.expect_value(t, len(got), 3)
	testing.expect_value(t, got[1], roci.Rumble_Request{6, 60, 0.3})
	testing.expect_value(t, got[2], roci.Rumble_Request{4, 60, 0.3})
	testing.expect_value(t, len(p.errors), 0)
}

// The gamepad example shows a bubble for a pad that feels its tilt, and none for one that does not.
@(test)
test_the_gamepad_example_shows_a_bubble_only_for_a_pad_with_a_motion_sensor :: proc(t: ^testing.T) {
	program, problem := folder.read_program("examples/gamepad/sketch.roci")
	testing.expect_value(t, problem, "")
	roci.start_headless(1)
	defer roci.shutdown()
	p, ok := load_files(program.files)
	defer destroy(p)
	if !testing.expect(t, ok, "the example has errors") {
		return
	}
	start(p)
	circles :: proc() -> (n: int) {
		for c in roci.recorded(first_window()) {
			n += int(c.kind == .Circle)
		}
		return
	}
	roci.feed_pads({{id = 4, name = "Plain"}})
	roci.step()
	without := circles()
	roci.feed_pads({{id = 4, name = "Moving", has_motion = true, accelerometer = {0.5, -0.5, 0.7}}})
	roci.step()
	testing.expect_value(t, circles(), without + 2) // the ring and the dot
	testing.expect_value(t, len(p.errors), 0)
}

// A pad with a motion sensor reads which way it is tilted and how fast it turns, as a phone does; a pad with none, and no pad, read zeros.
@(test)
test_a_pad_with_a_motion_sensor_gives_the_tilt_and_the_turning_and_one_without_gives_zeros :: proc(t: ^testing.T) {
	p := run_text(t, `
draw [
  has = gamepad.motion
  tilt = gamepad.accelerometer
  spin = gamepad.gyroscope
  moving = 0
  for each pad in gamepads [ if pad.motion [ moving = moving + 1 ] ]
]
`, 1)
	defer finish(p)
	testing.expect_value(t, as_bool(global_named(p, "has")), false) // no pad
	roci.feed_pads({
		{id = 4, name = "Moving", has_motion = true, accelerometer = {0.25, -0.5, 0.75}, gyroscope = {90, 0, -45}},
		{id = 6, name = "Plain"},
	})
	roci.step()
	testing.expect_value(t, as_bool(global_named(p, "has")), true)
	testing.expect_value(t, as_vec(global_named(p, "tilt")).v, [4]f64{0.25, -0.5, 0.75, 0})
	testing.expect_value(t, as_vec(global_named(p, "spin")).v, [4]f64{90, 0, -45, 0})
	testing.expect_value(t, as_number(global_named(p, "moving")), 1)
	// the first pad is unplugged: the plain one is the first, and reads zeros
	roci.feed_pads({{id = 6, name = "Plain"}})
	roci.step()
	testing.expect_value(t, as_bool(global_named(p, "has")), false)
	testing.expect_value(t, as_vec(global_named(p, "tilt")).v, [4]f64{0, 0, 0, 0})
	testing.expect_value(t, len(p.errors), 0)
}
