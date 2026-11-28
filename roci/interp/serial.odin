// SPDX-License-Identifier: 0BSD
//
// Serial ports in the language: `serial open`, `serial send`, `serial close` and `serial ports`, and the `on serial` blocks, which read the
// record `received` as `on tcp` does. The ports and their threads are `roci`'s.
package interp

import "core:math"
import "core:strings"

import "../"
import "../lang"

// Says what went wrong with a request about a port, at the place that asked. Nothing is done then, and the sketch goes on.
@(private)
say_serial_result :: proc(it: ^Interp, result: roci.Serial_Result, label: string, span: lang.Span) {
	switch result {
	case .Ok:
	case .Bad_Name:
		fail(it, .Serial_Refused, span, "a name", "A port is named by its label, up to 64 letters, so the sketch can tell it from the others.", "", "serial open \"uno\" baud 115200")
	case .Bad_Baud:
		fail(it, .Serial_Refused, span, "a speed", "A speed is a whole number of bits a second, such as 9600, 57600 or 115200.", "", "serial open \"uno\" baud 115200")
	case .No_Port:
		fail(it, .Serial_Refused, span, "a port to open", "No port was named and this computer has none that a program can open: plug the board in, or name the port. `print serial ports` lists the ones there are.", "", "serial open \"uno\" port \"/dev/ttyACM0\" baud 115200")
	case .Too_Many:
		fail(it, .Serial_Refused, span, "room", "As many ports as a sketch may have, eight, are open. Close one first with `serial close`.", "", "serial close \"uno\"")
	case .Unknown_Label:
		fail(it, .Serial_Unknown_Label, span, label, "", "", strings.concatenate({"serial open \"", label, "\" baud 115200"}, context.temp_allocator))
	case .Empty:
		fail(it, .Serial_Refused, span, "something to send", "There is nothing in this to send.", "", "serial send \"uno\" \"hello\"")
	case .Not_Sent:
		fail(it, .Serial_Refused, span, "an open port", "The port is not open yet, or is over. `on serial open` says when it is open.", "", "on serial open \"uno\" [ serial send \"uno\" \"hello\" ]")
	}
}

@(private)
serial_verb :: proc(it: ^Interp, e: ^lang.IR, call: lang.IR_Call, code: Verb_Code) {
	label := as_text(eval(it, call.args[0]))
	#partial switch code {
	case .Serial_Open:
		port, baud := "", f64(roci.SERIAL_DEFAULT_BAUD)
		if v, ok := option_value(it, call.options, "port"); ok {
			port = as_text(v)
		}
		if v, ok := option_value(it, call.options, "baud"); ok {
			baud = as_number(v)
		}
		say_serial_result(it, roci.serial_open(label, port, baud), label, e.span)
	case .Serial_Send:
		if call.shape == 1 {
			items := as_list(eval(it, call.args[1]))
			bytes := make([dynamic]byte, context.temp_allocator)
			if items != nil {
				for item in items.items {
					number, is_number := item.(f64)
					if !is_number {
						fail(it, .Serial_Refused, e.span, "numbers to send", "The bytes of a message are numbers from 0 to 255, and this list holds something else.", "", "serial send \"uno\" [ 1 2 255 ]")
						return
					}
					append(&bytes, byte(clamp(math.round(number), 0, 255)))
				}
			}
			say_serial_result(it, roci.serial_send(label, bytes[:]), label, e.span)
		} else {
			line := strings.concatenate({as_text(eval(it, call.args[1])), "\n"}, context.temp_allocator)
			say_serial_result(it, roci.serial_send(label, transmute([]byte)line), label, e.span)
		}
	case .Serial_Close:
		say_serial_result(it, roci.serial_close(label), label, e.span)
	}
}

// `serial ports`: the names as a list of text.
@(private)
serial_ports_verb :: proc(it: ^Interp) -> Value {
	names := roci.serial_port_names(context.temp_allocator)
	items := make([]Value, len(names), context.temp_allocator)
	for n, i in names {
		items[i] = strings.clone(n, it.alloc)
	}
	return new_list(it, ..items)
}
