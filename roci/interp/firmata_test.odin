// SPDX-License-Identifier: 0BSD
package interp

import "core:testing"

import "../"
import "../platform"

// What an Uno-like board says when asked: its sketch, then eighteen pins (2 to 13 digital, 3, 5, 6, 9, 10 and 11 PWM, 9 and 10 servos, 14 to 17
// the analog inputs A0 to A3) and which are analog.
@(private = "file")
board_firmware :: proc() -> []byte {
	out := make([dynamic]byte, context.temp_allocator)
	append(&out, 0xF0, 0x79, 2, 5, 'U', 0, 'n', 0, 'o', 0, 0xF7)
	return out[:]
}

@(private = "file")
board_pins :: proc() -> []byte {
	out := make([dynamic]byte, context.temp_allocator)
	append(&out, 0xF0, 0x6C)
	for pin in 0 ..< 18 {
		if pin >= 2 {
			append(&out, 0, 1, 1, 1, 11, 1)
		}
		if pin == 3 || pin == 5 || pin == 6 || pin == 9 || pin == 10 || pin == 11 {
			append(&out, 3, 8)
		}
		if pin == 9 || pin == 10 {
			append(&out, 4, 14)
		}
		if pin >= 14 {
			append(&out, 2, 10)
		}
		append(&out, 127)
	}
	append(&out, 0xF7, 0xF0, 0x6A)
	for pin in 0 ..< 18 {
		append(&out, byte(pin - 14) if pin >= 14 else 127)
	}
	append(&out, 0xF7)
	return out[:]
}

@(private = "file")
written :: proc() -> []byte {
	out := make([dynamic]byte, context.temp_allocator)
	for s in roci.firmata_sent_bytes() {
		append(&out, ..s.data)
	}
	return out[:]
}

@(private = "file")
has_run :: proc(haystack, needle: []byte) -> bool {
	for i in 0 ..< len(haystack) - len(needle) + 1 {
		if string(haystack[i:i + len(needle)]) == string(needle) {
			return true
		}
	}
	return false
}

@(test)
test_a_sketch_drives_a_board_reads_its_pins_and_hears_what_changes :: proc(t: ^testing.T) {
	p := run_text(t, `ready = 0
level = -1
presses = 0
which = ""
shown = 0
firmata connect "uno" port "COM3"
pin "uno" 13 as output
pin "uno" "A0" as analog
pin "uno" 2 as pullup
pin "uno" 9 as pwm
on firmata open "uno" [ ready = ready + 1 ]
on pin "uno" "A0" [ level = received.number ]
on pin "uno" 2 [
  presses = presses + 1
  which = received.from
]
draw [
  pin "uno" 13 to (level > 50)
  pin "uno" 9 to (level / 2)
  shown = pin "uno" "A0"
]
`, 3)
	defer finish(p)
	defer roci.firmata_clear_sent()
	asked := roci.firmata_asked_for()
	if testing.expect_value(t, len(asked), 1) {
		testing.expect_value(t, asked[0].baud, 57600)
	}
	roci.feed_firmata("uno", board_firmware())
	roci.step()
	roci.feed_firmata("uno", board_pins())
	roci.step()
	testing.expect_value(t, as_number(global_named(p, "ready")), 1)
	// what the sketch asked at its top was done when the board answered
	testing.expect(t, has_run(written(), {0xF4, 13, 1}), "pin 13 an output")
	testing.expect(t, has_run(written(), {0xF4, 14, 2, 0xC0, 1}), "A0 analog, and its readings asked for")
	testing.expect(t, has_run(written(), {0xF4, 2, 11, 0xD0, 1}), "pin 2 with its pullup, and its readings asked for")
	roci.feed_firmata("uno", {0xE0, 0x7F, 0x07}) // A0 at its top
	roci.step()
	testing.expect_value(t, as_number(global_named(p, "level")), 100)
	roci.step() // the next frame's draw drives the pins from it
	testing.expect_value(t, as_number(global_named(p, "shown")), 100)
	testing.expect(t, has_run(written(), {0xF5, 13, 1}), "pin 13 high, since the level is over 50")
	testing.expect(t, has_run(written(), {0xE9, 0x7F & 128, 1}), "the PWM pin at half of 255")
	roci.feed_firmata("uno", {0x90, 0x04, 0x00}) // pin 2 goes high
	roci.step()
	testing.expect_value(t, as_number(global_named(p, "presses")), 1)
	testing.expect_value(t, as_text(global_named(p, "which")), "2")
	roci.feed_firmata("uno", {0x90, 0x04, 0x00}) // the same: nothing
	roci.step()
	testing.expect_value(t, as_number(global_named(p, "presses")), 1)
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_on_pin_with_no_pin_runs_for_every_pin_of_the_board_and_names_the_pin :: proc(t: ^testing.T) {
	p := run_text(t, `seen = ""
count_seen = 0
firmata connect "uno" port "COM3"
pin "uno" "A1" as analog
pin "uno" 3 as input
on pin "uno" [
  seen = received.from
  count_seen = count_seen + 1
]
draw [ ]
`, 2)
	defer finish(p)
	defer roci.firmata_clear_sent()
	roci.feed_firmata("uno", board_firmware())
	roci.step()
	roci.feed_firmata("uno", board_pins())
	roci.step()
	roci.feed_firmata("uno", {0xE1, 0x7F, 0x07, 0x90, 0x08, 0x00}) // A1 up, pin 3 high
	roci.step()
	testing.expect_value(t, as_number(global_named(p, "count_seen")), 2)
	testing.expect_value(t, as_text(global_named(p, "seen")), "3")
}

@(test)
test_pin_requests_that_cannot_be_done_say_so_once_the_board_is_known :: proc(t: ^testing.T) {
	p := run_text(t, `firmata connect "uno" port "COM3"
on firmata open "uno" [
  pin "uno" 13 as servo
  pin "uno" "A9" as analog
  pin "uno" 2 as input
  pin "uno" 2 to 1
  pin "uno" 1.5 as input
  pin "ghost" 13 as output
]
draw [ ]
`, 1)
	defer finish(p)
	defer roci.firmata_clear_sent()
	roci.feed_firmata("uno", board_firmware())
	roci.step()
	roci.feed_firmata("uno", board_pins())
	roci.step()
	roci.step()
	testing.expect_value(t, len(p.errors), 5)
}

@(test)
test_a_board_that_goes_away_runs_on_firmata_close_with_why :: proc(t: ^testing.T) {
	p := run_text(t, `why = ""
firmata connect "uno" port "COM3"
on firmata close "uno" [ why = received.text ]
draw [ ]
`, 1)
	defer finish(p)
	defer roci.firmata_clear_sent()
	testing.expect_value(t, roci.firmata_close("uno"), roci.Firmata_Result.Ok)
	roci.step()
	testing.expect_value(t, as_text(global_named(p, "why")), "the board was closed here")
	testing.expect_value(t, len(p.errors), 0)
}

// The arduino example waits for the board before it touches a pin, sets them when it answers, and shows the knob and the button.
@(test)
test_the_arduino_example_sets_its_pins_when_the_board_answers_and_follows_the_knob :: proc(t: ^testing.T) {
	roci.set_serial_ports({"/dev/cu.usbmodem1101"})
	defer roci.set_serial_ports(nil, false)
	p := run_text(t, example_text("arduino"), 0)
	defer finish(p)
	defer roci.firmata_clear_sent()
	asked := roci.firmata_asked_for()
	if testing.expect_value(t, len(asked), 1) {
		testing.expect_value(t, asked[0].port, "/dev/cu.usbmodem1101")
	}
	roci.step()
	testing.expect_value(t, as_text(global_named(p, "status")), "looking for a board...")
	testing.expect(t, !has_run(written(), {0xF4}), "no pin is set before the board has answered")
	roci.feed_firmata("uno", board_firmware())
	roci.step()
	roci.feed_firmata("uno", board_pins())
	roci.step()
	testing.expect_value(t, as_text(global_named(p, "status")), "connected to /dev/cu.usbmodem1101")
	testing.expect(t, has_run(written(), {0xF4, 13, 1}), "the LED pin is an output")
	testing.expect(t, has_run(written(), {0xF4, 9, 3}), "pin 9 is PWM")
	roci.feed_firmata("uno", {0xE0, 0x7F, 0x07, 0x90, 0x04, 0x00})
	roci.step()
	roci.step()
	testing.expect_value(t, as_number(global_named(p, "knob")), 100)
	testing.expect(t, has_run(written(), {0xF5, 13, 0}), "the LED is off: no button of the mouse is down")
	testing.expect(t, !has_run(written(), {0xF5, 13, 1}))
	// the left arrow key is not the mouse button
	window := platform.Window_Id(first_window())
	roci.step({platform.Key_Changed{window = window, scancode = .LEFT, down = true}})
	roci.step()
	testing.expect(t, !has_run(written(), {0xF5, 13, 1}), "the left arrow does not light the LED")
	roci.step({platform.Key_Changed{window = window, scancode = .LEFT, down = false}})
	// the left button of the mouse does, for as long as it is held
	roci.step({platform.Mouse_Button_Changed{window = window, button = .Left, down = true}})
	roci.step()
	testing.expect(t, has_run(written(), {0xF5, 13, 1}), "the LED is on while the left mouse button is held")
	testing.expect_value(t, len(p.errors), 0)
}
