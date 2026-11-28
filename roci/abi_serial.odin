// SPDX-License-Identifier: 0BSD
//
// Serial ports for C: roci_serial_open opens a port under a label, roci_serial_send and roci_serial_close use it, and what happens on it
// comes to roci_on handlers for "serial open", "serial" (a line of text) and "serial close" with the label as the argument, as events of
// kinds 27 to 29 whose `tcp` holds the line (`from` is the port).
package roci

import "core:c"

abi_serial_group :: proc(all: ^[dynamic]Abi_Entry) {
	append(all, abi_entry("roci_serial_open", typeid_of(type_of(abi_serial_open)), "int roci_serial_open(const char *label, const char *port, int baud)", "Opens a serial port under a label of up to 64 letters. `port` is the name the system gives it (\"/dev/ttyACM0\", \"COM3\") or NULL for the first roci_serial_port_name lists, `baud` its speed in bits a second (9600, 57600, 115200). Nothing waits: roci_on \"serial open\" says when it is open and \"serial close\" says, with the reason, when it could not be opened or later ends. The same label to the same port and speed again changes nothing. Gives 1, or 0 for a label that is no name, a speed that is no whole number, no port to open or as many ports as a program may have (eight) already open."))
	append(all, abi_entry("roci_serial_send", typeid_of(type_of(abi_serial_send)), "int roci_serial_send(const char *label, const void *data, int size)", "Sends `size` bytes to the device on the port under a label, exactly as given (a line of text needs its own newline). Gives 1, or 0 for a label no port has, nothing to send or a port that is not open."))
	append(all, abi_entry("roci_serial_close", typeid_of(type_of(abi_serial_close)), "int roci_serial_close(const char *label)", "Closes the port under a label; \"serial close\" says so as an event. Gives 1, or 0 for a label no port has."))
	append(all, abi_entry("roci_serial_port_count", typeid_of(type_of(abi_serial_port_count)), "int roci_serial_port_count(void)", "How many serial ports this computer has, a board plugged in by USB first."))
	append(all, abi_entry("roci_serial_port_name", typeid_of(type_of(abi_serial_port_name)), "const char *roci_serial_port_name(int index)", "The name of a serial port (counting from 0), which roci_serial_open takes as its port, or an empty text past the last. It stays valid until the next function that gives text back."))
}

@(private)
serial_ok :: proc(r: Serial_Result) -> c.int {
	return 1 if r == .Ok else 0
}

@(export, link_name = "roci_serial_open")
abi_serial_open :: proc "c" (label, port: cstring, baud: c.int) -> c.int {
	context = abi_context()
	return serial_ok(serial_open(text_from_abi(label), text_from_abi(port), f64(baud)))
}

@(export, link_name = "roci_serial_send")
abi_serial_send :: proc "c" (label: cstring, data: rawptr, size: c.int) -> c.int {
	context = abi_context()
	if data == nil || size <= 0 {
		return 0
	}
	return serial_ok(serial_send(text_from_abi(label), ([^]u8)(data)[:size]))
}

@(export, link_name = "roci_serial_close")
abi_serial_close :: proc "c" (label: cstring) -> c.int {
	context = abi_context()
	return serial_ok(serial_close(text_from_abi(label)))
}

@(export, link_name = "roci_serial_port_count")
abi_serial_port_count :: proc "c" () -> c.int {
	context = abi_context()
	return c.int(len(serial_port_names(context.temp_allocator)))
}

@(export, link_name = "roci_serial_port_name")
abi_serial_port_name :: proc "c" (index: c.int) -> cstring {
	context = abi_context()
	names := serial_port_names(context.temp_allocator)
	if index < 0 || int(index) >= len(names) {
		return abi_give_text("")
	}
	return abi_give_text(names[index])
}
