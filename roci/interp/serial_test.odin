// SPDX-License-Identifier: 0BSD
package interp

import "core:testing"

import "../platform"

import "../"

// A sketch opens a port from its set-up, answers what the board says, and reads `received`.
@(test)
test_serial_in_a_sketch :: proc(t: ^testing.T) {
	text := `heard = ""
source = ""
opened = 0
closed = ""
serial open "uno" port "/dev/ttyACM0" baud 115200
on serial open "uno" [ opened = opened + 1 ]
on serial "uno" [
  heard = received.text
  source = received.from
  serial send "uno" ("got " + received.text)
]
on serial close "uno" [ closed = received.text ]
draw [ background 0 ]
`
	p := run_text(t, text)
	defer finish(p)
	defer roci.serial_clear_sent()
	asked := roci.serial_asked_for()
	if testing.expect_value(t, len(asked), 1) {
		testing.expect_value(t, asked[0].label, "uno")
		testing.expect_value(t, asked[0].port, "/dev/ttyACM0")
		testing.expect_value(t, asked[0].baud, 115200)
	}
	roci.feed_serial(.Open, "uno", "", "/dev/ttyACM0")
	roci.feed_serial(.Line, "uno", "temperature 21", "/dev/ttyACM0")
	roci.feed_serial(.Line, "other", "nobody listens to this")
	roci.step()
	testing.expect_value(t, as_number(global_named(p, "opened")), 1)
	testing.expect_value(t, as_text(global_named(p, "heard")), "temperature 21")
	testing.expect_value(t, as_text(global_named(p, "source")), "/dev/ttyACM0")
	sent := roci.serial_sent_messages()
	if testing.expect_value(t, len(sent), 1) {
		testing.expect_value(t, sent[0].label, "uno")
		testing.expect_value(t, string(sent[0].data), "got temperature 21\n") // a text goes as a line
	}
	roci.feed_serial(.Close, "uno", "the port was lost")
	roci.step()
	testing.expect_value(t, as_text(global_named(p, "closed")), "the port was lost")
	testing.expect_value(t, len(p.errors), 0)
}

// With no port named the first the computer lists is opened, at 9600 unless a speed is given; bytes go as exactly those bytes.
@(test)
test_serial_open_takes_the_first_listed_port_and_send_takes_bytes :: proc(t: ^testing.T) {
	roci.set_serial_ports({"/dev/cu.usbmodem1101", "/dev/cu.other"})
	defer roci.set_serial_ports(nil, false)
	text := `serial open "board"
serial send "board" [ 1 2 300 -5 ]
draw [ background 0 ]
`
	p := run_text(t, text)
	defer finish(p)
	defer roci.serial_clear_sent()
	asked := roci.serial_asked_for()
	if testing.expect_value(t, len(asked), 1) {
		testing.expect_value(t, asked[0].port, "/dev/cu.usbmodem1101")
		testing.expect_value(t, asked[0].baud, 9600)
	}
	sent := roci.serial_sent_messages()
	if testing.expect_value(t, len(sent), 1) {
		testing.expect_value(t, len(sent[0].data), 4)
		if len(sent[0].data) == 4 {
			testing.expect(t, sent[0].data[0] == 1 && sent[0].data[1] == 2 && sent[0].data[2] == 255 && sent[0].data[3] == 0, "bytes are clamped to 0..255")
		}
	}
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_serial_ports_is_the_list_of_text_the_computer_has :: proc(t: ^testing.T) {
	roci.set_serial_ports({"COM3", "COM4"})
	defer roci.set_serial_ports(nil, false)
	p := run_text(t, `ports = serial ports
first = item 1 of ports
n = count ports
draw [ background 0 ]
`)
	defer finish(p)
	testing.expect_value(t, as_text(global_named(p, "first")), "COM3")
	testing.expect_value(t, as_number(global_named(p, "n")), 2)
}

// Every request that cannot be done says why at its place, does nothing, and the sketch goes on.
@(test)
test_serial_requests_that_cannot_be_done_say_so :: proc(t: ^testing.T) {
	roci.set_serial_ports({}, true) // a computer with no port
	defer roci.set_serial_ports(nil, false)
	p := run_text(t, `serial open "a"
serial open "b" port "COM1" baud 0
serial open "c" port "COM1" baud 9600.5
serial send "ghost" "hi"
serial close "ghost"
serial open "d" port "COM1" baud 9600
serial send "d" []
serial send "d" [ 1 "x" ]
draw [ background 0 ]
`)
	defer finish(p)
	defer roci.serial_clear_sent()
	testing.expect_value(t, len(p.errors), 7)
}

// A second `serial open` of the same port at the same speed is what a reload does and changes nothing; another port replaces the old one.
@(test)
test_serial_open_again_changes_nothing_and_another_port_replaces_the_first :: proc(t: ^testing.T) {
	p := run_text(t, `serial open "uno" port "COM1" baud 9600
serial open "uno" port "COM1" baud 9600
serial open "uno" port "COM2" baud 9600
draw [ background 0 ]
`)
	defer finish(p)
	defer roci.serial_clear_sent()
	testing.expect_value(t, len(roci.serial_asked_for()), 2) // the second asked for nothing
	testing.expect_value(t, len(p.errors), 0)
}

// At most eight ports are open at once.
@(test)
test_a_sketch_has_at_most_eight_serial_ports_open :: proc(t: ^testing.T) {
	p := run_text(t, `for i from 1 to 9 [ serial open ("p" + i) port "COM1" baud 9600 ]
draw [ background 0 ]
`)
	defer finish(p)
	defer roci.serial_clear_sent()
	testing.expect_value(t, len(roci.serial_asked_for()), 8)
	testing.expect_value(t, len(p.errors), 1)
}

// `on serial` with the label of another port is not run for this one, and a closed port says so once and is let go of.
@(test)
test_serial_close_says_the_port_is_closed_and_lets_go_of_it :: proc(t: ^testing.T) {
	p := run_text(t, `closed = 0
serial open "uno" port "COM1" baud 9600
on serial close "uno" [ closed = closed + 1 ]
draw [ background 0 ]
`)
	defer finish(p)
	defer roci.serial_clear_sent()
	testing.expect(t, roci.serial_is_open("uno"))
	testing.expect_value(t, roci.serial_close("uno"), roci.Serial_Result.Ok)
	testing.expect(t, !roci.serial_is_open("uno"))
	roci.step()
	testing.expect_value(t, as_number(global_named(p, "closed")), 1)
	roci.step()
	testing.expect_value(t, as_number(global_named(p, "closed")), 1) // once
	testing.expect_value(t, roci.serial_send("uno", {1}), roci.Serial_Result.Unknown_Label)
}

// `received.number` and `received.numbers` are the readings a board printed, and a line with none has 0 and an empty list.
@(test)
test_received_gives_the_numbers_in_a_line :: proc(t: ^testing.T) {
	p := run_text(t, `last = -1
all = []
how_many = -1
serial open "uno" port "COM1" baud 9600
on serial "uno" [
  last = received.number
  all = received.numbers
  how_many = count received.numbers
]
draw [ background 0 ]
`)
	defer finish(p)
	defer roci.serial_clear_sent()
	roci.feed_serial(.Line, "uno", "512,17 1023")
	roci.step()
	testing.expect_value(t, as_number(global_named(p, "last")), 512)
	testing.expect_value(t, as_number(global_named(p, "how_many")), 3)
	numbers := as_list(global_named(p, "all"))
	if numbers != nil && testing.expect_value(t, len(numbers.items), 3) {
		testing.expect_value(t, as_number(numbers.items[1]), 17)
	}
	roci.feed_serial(.Line, "uno", "no readings here")
	roci.step()
	testing.expect_value(t, as_number(global_named(p, "last")), 0)
	testing.expect_value(t, as_number(global_named(p, "how_many")), 0)
	testing.expect_value(t, len(p.errors), 0)
}

// The serial example plots what a board prints: it keeps the last 200 readings, says it is listening once the port is open, and
// a click sends a line back.
@(test)
test_the_serial_example_keeps_the_last_200_readings_of_a_board :: proc(t: ^testing.T) {
	roci.set_serial_ports({"/dev/cu.usbmodem1101"})
	defer roci.set_serial_ports(nil, false)
	p := run_text(t, example_text("serial"), 0)
	defer finish(p)
	defer roci.serial_clear_sent()
	asked := roci.serial_asked_for()
	if testing.expect_value(t, len(asked), 1) {
		testing.expect_value(t, asked[0].port, "/dev/cu.usbmodem1101")
		testing.expect_value(t, asked[0].baud, 115200)
	}
	roci.feed_serial(.Open, "board", "", "/dev/cu.usbmodem1101")
	roci.step()
	testing.expect_value(t, as_text(global_named(p, "status")), "listening to /dev/cu.usbmodem1101")
	for i in 0 ..< 250 {
		roci.feed_serial(.Line, "board", "512" if i % 2 == 0 else "100")
		roci.step()
	}
	readings := as_list(global_named(p, "readings"))
	testing.expect_value(t, len(readings.items), 200)
	roci.step({platform.Mouse_Moved{window = platform.Window_Id(first_window()), x = 10, y = 10}, click_event(first_window(), 10, 10)})
	sent := roci.serial_sent_messages()
	if testing.expect_value(t, len(sent), 1) {
		testing.expect_value(t, string(sent[0].data), "ping\n")
	}
	roci.feed_serial(.Close, "board", "the port was lost")
	roci.step()
	testing.expect_value(t, as_text(global_named(p, "status")), "closed: the port was lost")
	testing.expect_value(t, len(p.errors), 0)
}
