// SPDX-License-Identifier: 0BSD
package roci

import "core:testing"

@(thread_local) @(private = "file") heard_text: [64]u8
@(thread_local) @(private = "file") heard_label: [16]u8

// Keeps what a serial event says, which is only there while the handler runs.
@(private = "file")
hear :: proc "c" (event: ^Abi_Event) {
	context = abi_context()
	abi_note(event)
	if event.kind == i32(Happening.Serial_Line) {
		heard_text, heard_label = {}, {}
		copy(heard_text[:], string(event.tcp.text))
		copy(heard_label[:], string(event.tcp.label))
	}
}

@(test)
test_the_c_serial_functions_open_send_and_close_a_port_and_a_handler_hears_it :: proc(t: ^testing.T) {
	begin()
	defer finish()
	defer serial_clear_sent()
	abi_seen_count = 0
	_ = window(200, 200)
	abi_on(0, "serial open", "uno", hear)
	abi_on(0, "serial", "uno", hear)
	abi_on(0, "serial close", "uno", hear)
	testing.expect_value(t, abi_serial_open("uno", "/dev/ttyACM0", 115200), 1)
	testing.expect_value(t, abi_serial_open("", "/dev/ttyACM0", 115200), 0) // a port needs a name
	testing.expect_value(t, abi_serial_open("bad", "/dev/ttyACM0", 0), 0) // and a speed
	data := [3]u8{1, 2, 3}
	testing.expect_value(t, abi_serial_send("uno", raw_data(data[:]), 3), 1)
	testing.expect_value(t, abi_serial_send("ghost", raw_data(data[:]), 3), 0)
	testing.expect_value(t, abi_serial_send("uno", nil, 3), 0)
	sent := serial_sent_messages()
	if testing.expect_value(t, len(sent), 1) {
		testing.expect_value(t, len(sent[0].data), 3)
	}
	feed_serial(.Open, "uno", "")
	feed_serial(.Line, "uno", "hello")
	feed_serial(.Line, "other", "not for the handlers")
	step()
	testing.expect_value(t, abi_seen_count, 2)
	if abi_seen_count == 2 {
		testing.expect_value(t, abi_seen[0].kind, i32(Happening.Serial_Open))
		testing.expect_value(t, abi_seen[1].kind, i32(Happening.Serial_Line))
		testing.expect_value(t, string(cstring(raw_data(heard_text[:]))), "hello")
		testing.expect_value(t, string(cstring(raw_data(heard_label[:]))), "uno")
	}
	testing.expect_value(t, abi_serial_close("uno"), 1)
	testing.expect_value(t, abi_serial_close("ghost"), 0)
	step()
	testing.expect_value(t, abi_seen_count, 3)
	testing.expect_value(t, abi_seen[2].kind, i32(Happening.Serial_Close))
}

@(test)
test_the_c_serial_port_list_is_the_one_the_computer_has :: proc(t: ^testing.T) {
	begin()
	defer finish()
	set_serial_ports({"COM3", "COM7"})
	defer set_serial_ports(nil, false)
	testing.expect_value(t, abi_serial_port_count(), 2)
	testing.expect_value(t, string(abi_serial_port_name(0)), "COM3")
	testing.expect_value(t, string(abi_serial_port_name(1)), "COM7")
	testing.expect_value(t, string(abi_serial_port_name(2)), "")
	testing.expect_value(t, string(abi_serial_port_name(-1)), "")
}
