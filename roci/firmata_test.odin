// SPDX-License-Identifier: 0BSD
package roci

import "core:testing"


// What an Uno-like board says when asked for its pins: eighteen of them, 2 to 13 digital (3, 5, 6, 9, 10 and 11 PWM, 9 and 10 servos), 14 to 17 the
// analog inputs A0 to A3.
@(private = "file")
board_capabilities :: proc() -> []byte {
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
	append(&out, 0xF7)
	return out[:]
}

@(private = "file")
board_mapping :: proc() -> []byte {
	out := make([dynamic]byte, context.temp_allocator)
	append(&out, 0xF0, 0x6A)
	for pin in 0 ..< 18 {
		append(&out, byte(pin - 14) if pin >= 14 else 127)
	}
	append(&out, 0xF7)
	return out[:]
}

@(private = "file")
board_firmware :: proc() -> []byte {
	out := make([dynamic]byte, context.temp_allocator)
	append(&out, 0xF0, 0x79, 2, 5, 'U', 0, 'n', 0, 'o', 0, 0xF7)
	return out[:]
}

// What every write since the last clear says, joined.
@(private = "file")
written :: proc() -> []byte {
	out := make([dynamic]byte, context.temp_allocator)
	for s in firmata_sent_bytes() {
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

@(private = "file")
happened_of :: proc(kind: Happening) -> []Happened {
	out := make([dynamic]Happened, context.temp_allocator)
	for h in happened() {
		if h.kind == kind {
			append(&out, h)
		}
	}
	return out[:]
}

@(test)
test_a_board_is_asked_what_it_is_then_what_its_pins_can_do_and_the_requests_made_meanwhile_are_done_in_order :: proc(t: ^testing.T) {
	begin()
	defer finish()
	defer firmata_clear_sent()
	_ = window(200, 200)
	testing.expect_value(t, firmata_connect("uno", "COM3", 57600), Firmata_Result.Ok)
	asked := firmata_asked_for()
	if testing.expect_value(t, len(asked), 1) {
		testing.expect_value(t, asked[0].port, "COM3")
		testing.expect_value(t, asked[0].baud, 57600)
	}
	// the sketch sets its pins at once, before the board has said a word
	testing.expect_value(t, firmata_pin_mode("uno", Pin_Ref{number = 13}, .Output), Firmata_Result.Ok)
	testing.expect_value(t, firmata_pin_write("uno", Pin_Ref{number = 13}, 100), Firmata_Result.Ok)
	testing.expect_value(t, firmata_pin_mode("uno", Pin_Ref{number = 0, analog = true}, .Analog), Firmata_Result.Ok)
	testing.expect_value(t, firmata_pin_mode("uno", Pin_Ref{number = 9}, .Pwm), Firmata_Result.Ok)
	testing.expect_value(t, firmata_pin_write("uno", Pin_Ref{number = 9}, 50), Firmata_Result.Ok)
	step()
	testing.expect(t, has_run(written(), {0xF0, 0x79, 0xF7}), "it asks for the board's sketch")
	testing.expect(t, !firmata_is_ready("uno"))
	testing.expect_value(t, len(happened_of(.Firmata_Open)), 0)
	firmata_clear_sent()
	feed_firmata("uno", {0xF9, 2, 5})
	feed_firmata("uno", board_firmware())
	step()
	testing.expect(t, has_run(written(), {0xF0, 0x6B, 0xF7}), "then for what the pins can do")
	testing.expect(t, has_run(written(), {0xF0, 0x69, 0xF7}), "and which are analog")
	testing.expect(t, !firmata_is_ready("uno"))
	firmata_clear_sent()
	feed_firmata("uno", board_capabilities())
	feed_firmata("uno", board_mapping())
	step()
	testing.expect(t, firmata_is_ready("uno"))
	opened := happened_of(.Firmata_Open)
	if testing.expect_value(t, len(opened), 1) {
		testing.expect_value(t, opened[0].tcp.label, "uno")
		testing.expect_value(t, opened[0].tcp.from, "COM3")
	}
	sent := written()
	// in the order the sketch asked: pin 13 an output, high; A0 (pin 14) analog and reported; pin 9 PWM, at half of 255
	order := []byte{0xF4, 13, 1, 0xF5, 13, 1, 0xF4, 14, 2, 0xC0, 1, 0xF4, 9, 3, 0xE9, 128 & 0x7F, 1}
	testing.expect(t, has_run(sent, order), "everything asked before the board answered is done, in order")
	testing.expect_value(t, firmata_pin_read("uno", Pin_Ref{number = 13}), 100)
	testing.expect_value(t, firmata_pin_read("uno", Pin_Ref{number = 9}), 50)
}

@(private = "file")
ready_board :: proc(t: ^testing.T) {
	_ = window(200, 200)
	testing.expect_value(t, firmata_connect("uno", "COM3", 57600), Firmata_Result.Ok)
	step()
	feed_firmata("uno", board_firmware())
	step()
	feed_firmata("uno", board_capabilities())
	feed_firmata("uno", board_mapping())
	step()
	testing.expect(t, firmata_is_ready("uno"))
}

@(test)
test_pin_readings_arrive_as_happenings_in_the_languages_units :: proc(t: ^testing.T) {
	begin()
	defer finish()
	defer firmata_clear_sent()
	ready_board(t)
	testing.expect_value(t, firmata_pin_mode("uno", Pin_Ref{number = 0, analog = true}, .Analog), Firmata_Result.Ok) // A0, which is pin 14
	testing.expect_value(t, firmata_pin_mode("uno", Pin_Ref{number = 2}, .Pullup), Firmata_Result.Ok)
	feed_firmata("uno", {0xE0, 0x7F, 0x07}) // channel 0 at 1023
	feed_firmata("uno", {0x90, 0x04, 0x00}) // port 0: pin 2 high
	step()
	changes := happened_of(.Pin_Change)
	if testing.expect_value(t, len(changes), 2) {
		testing.expect_value(t, changes[0].tcp.client, 14)
		testing.expect_value(t, changes[0].tcp.text, "100.0")
		testing.expect_value(t, changes[0].tcp.from, "A0")
		testing.expect_value(t, changes[1].tcp.client, 2)
		testing.expect_value(t, changes[1].tcp.from, "2")
	}
	testing.expect_value(t, firmata_pin_read("uno", Pin_Ref{number = 0, analog = true}), 100)
	testing.expect_value(t, firmata_pin_read("uno", Pin_Ref{number = 14}), 100) // the same pin by its number
	testing.expect_value(t, firmata_pin_read("uno", Pin_Ref{number = 2}), 100)
	feed_firmata("uno", {0xE0, 0x7F, 0x07}) // the same again: nothing new
	step()
	testing.expect_value(t, len(happened_of(.Pin_Change)), 0)
	feed_firmata("uno", {0xE0, 0x00, 0x04}) // 512, about half
	step()
	testing.expect_value(t, firmata_pin_read("uno", Pin_Ref{number = 0, analog = true}), 50)
}

@(test)
test_a_pin_that_cannot_do_what_is_asked_or_is_not_there_is_refused_once_the_board_is_known :: proc(t: ^testing.T) {
	begin()
	defer finish()
	defer firmata_clear_sent()
	ready_board(t)
	testing.expect_value(t, firmata_pin_mode("uno", Pin_Ref{number = 13}, .Servo), Firmata_Result.Cannot)
	testing.expect_value(t, firmata_pin_mode("uno", Pin_Ref{number = 5, analog = true}, .Analog), Firmata_Result.Bad_Pin) // no A5
	testing.expect_value(t, firmata_pin_write("uno", Pin_Ref{number = 13}, 1), Firmata_Result.Not_Written) // no mode set
	testing.expect_value(t, firmata_pin_mode("uno", Pin_Ref{number = 2}, .Input), Firmata_Result.Ok)
	testing.expect_value(t, firmata_pin_write("uno", Pin_Ref{number = 2}, 1), Firmata_Result.Not_Written) // an input is not written to
	testing.expect_value(t, firmata_pin_write("ghost", Pin_Ref{number = 2}, 1), Firmata_Result.Unknown_Label)
	testing.expect_value(t, firmata_pin_read("ghost", Pin_Ref{number = 2}), 0)
	firmata_clear_sent()
	testing.expect_value(t, firmata_pin_mode("uno", Pin_Ref{number = 9}, .Servo), Firmata_Result.Ok)
	testing.expect_value(t, firmata_pin_write("uno", Pin_Ref{number = 9}, 90), Firmata_Result.Ok)
	testing.expect(t, has_run(written(), {0xE9, 90, 0}), "a servo at 90 degrees")
}

@(test)
test_a_board_that_never_answers_is_given_up_on_and_says_why_and_a_closed_board_says_so_once :: proc(t: ^testing.T) {
	begin()
	defer finish()
	defer firmata_clear_sent()
	_ = window(200, 200)
	testing.expect_value(t, firmata_connect("quiet", "COM4", 57600), Firmata_Result.Ok)
	closes := 0
	why := ""
	for _ in 0 ..< 1200 {
		step()
		for h in happened_of(.Firmata_Close) {
			closes += 1
			why = h.tcp.text
		}
	}
	testing.expect_value(t, closes, 1)
	testing.expect(t, len(why) > 0 && why[:9] == "the board", why)
	testing.expect_value(t, firmata_pin_read("quiet", Pin_Ref{number = 2}), 0)
	testing.expect_value(t, firmata_close("quiet"), Firmata_Result.Unknown_Label) // it is gone
	// one that is ready and closed here says so, once
	testing.expect_value(t, firmata_connect("uno", "COM3", 57600), Firmata_Result.Ok)
	step()
	feed_firmata("uno", board_firmware())
	step()
	feed_firmata("uno", board_capabilities())
	feed_firmata("uno", board_mapping())
	step()
	testing.expect_value(t, firmata_close("uno"), Firmata_Result.Ok)
	step()
	testing.expect_value(t, len(happened_of(.Firmata_Close)), 1)
	step()
	testing.expect_value(t, len(happened_of(.Firmata_Close)), 0)
}

@(test)
test_a_board_needs_a_name_a_speed_a_port_and_room :: proc(t: ^testing.T) {
	begin()
	defer finish()
	defer firmata_clear_sent()
	set_serial_ports({}, true)
	defer set_serial_ports(nil, false)
	testing.expect_value(t, firmata_connect("", "COM1", 57600), Firmata_Result.Bad_Name)
	testing.expect_value(t, firmata_connect("a", "COM1", 0), Firmata_Result.Bad_Baud)
	testing.expect_value(t, firmata_connect("a", "COM1", 57600.5), Firmata_Result.Bad_Baud)
	testing.expect_value(t, firmata_connect("a", "", 57600), Firmata_Result.No_Port)
	testing.expect_value(t, firmata_connect("a", "COM1", 57600), Firmata_Result.Ok)
	testing.expect_value(t, firmata_connect("a", "COM1", 57600), Firmata_Result.Ok) // the same again changes nothing
	testing.expect_value(t, len(firmata_asked_for()), 1)
	for name in ([]string{"b", "c", "d"}) {
		testing.expect_value(t, firmata_connect(name, "COM1", 57600), Firmata_Result.Ok)
	}
	testing.expect_value(t, firmata_connect("e", "COM1", 57600), Firmata_Result.Too_Many)
	testing.expect_value(t, firmata_connect("a", "COM2", 57600), Firmata_Result.Ok) // another port replaces the board
	testing.expect_value(t, firmata_close("ghost"), Firmata_Result.Unknown_Label)
}

@(test)
test_pins_are_named_by_number_or_by_analog_name :: proc(t: ^testing.T) {
	cases := []struct {
		text:   string,
		number: int,
		analog: bool,
		ok:     bool,
	}{
		{"13", 13, false, true},
		{"A0", 0, true, true},
		{"a3", 3, true, true},
		{" 7 ", 7, false, true},
		{"A16", 0, false, false},
		{"A", 0, false, false},
		{"", 0, false, false},
		{"x1", 0, false, false},
		{"200", 0, false, false},
		{"-1", 0, false, false},
	}
	for c in cases {
		pin, ok := pin_from_text(c.text)
		testing.expectf(t, ok == c.ok, "`%s` is %v", c.text, ok)
		if ok && c.ok {
			testing.expect_value(t, pin, Pin_Ref{number = c.number, analog = c.analog})
		}
	}
	pin, ok := pin_from_number(5)
	testing.expect(t, ok && pin == Pin_Ref{number = 5})
	_, bad_fraction := pin_from_number(5.5)
	_, bad_negative := pin_from_number(-1)
	_, bad_big := pin_from_number(128)
	testing.expect(t, !bad_fraction && !bad_negative && !bad_big)
}

// A headless run has no ports of its own to pick from, so a sketch that names none still runs there, on every computer: it is given
// the stand-in port and nothing is opened. Only a test that says which ports there are gets "none" back.
@(test)
test_a_headless_run_opens_the_stand_in_port_when_none_is_named :: proc(t: ^testing.T) {
	begin()
	defer finish()
	defer firmata_clear_sent()
	testing.expect_value(t, firmata_connect("uno", "", 57600), Firmata_Result.Ok)
	asked := firmata_asked_for()
	if !testing.expect_value(t, len(asked), 1) {return}
	testing.expect_value(t, asked[0].port, SERIAL_STAND_IN_PORT)
	testing.expect_value(t, serial_open("board", "", 9600), Serial_Result.Ok)
	serial_asked := serial_asked_for()
	if !testing.expect_value(t, len(serial_asked), 1) {return}
	testing.expect_value(t, serial_asked[0].port, SERIAL_STAND_IN_PORT)
	// the list of ports stays empty, so a sketch that looks first still says there is no board
	testing.expect_value(t, len(serial_port_names(context.temp_allocator)), 0)
	// a port that is named is used as it was written
	testing.expect_value(t, serial_open("named", "/dev/ttyACM0", 9600), Serial_Result.Ok)
	// and a test that says the computer has no ports gets none
	set_serial_ports({}, true)
	defer set_serial_ports(nil, false)
	testing.expect_value(t, serial_open("none", "", 9600), Serial_Result.No_Port)
}
