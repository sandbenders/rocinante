// SPDX-License-Identifier: 0BSD
//
// Boards in the language: `firmata connect`, `firmata close`, and `pin` (which chooses what a pin does with `as`, drives it with `to`, or with
// neither is what it reads), and the `on pin` blocks, which read the record `received`. The boards and the protocol are `roci`'s.
package interp

import "core:strings"

import "../"
import "../lang"

@(private)
say_firmata_result :: proc(it: ^Interp, result: roci.Firmata_Result, label: string, span: lang.Span) {
	switch result {
	case .Ok:
	case .Bad_Name:
		fail(it, .Pin_Refused, span, "a name", "A board is named by its label, up to 64 letters, so the sketch can tell it from the others.", "", "firmata connect \"uno\"")
	case .Bad_Baud:
		fail(it, .Pin_Refused, span, "a speed", "A speed is a whole number of bits a second, and StandardFirmata's is 57600.", "", "firmata connect \"uno\" baud 57600")
	case .No_Port:
		fail(it, .Pin_Refused, span, "a port to open", "No port was named and this computer has none that a program can open: plug the board in, or name the port. `print serial ports` lists the ones there are.", "", "firmata connect \"uno\" port \"/dev/ttyACM0\"")
	case .Too_Many:
		fail(it, .Pin_Refused, span, "room", "As many boards as a sketch may have, four, are connected. Disconnect one first with `firmata close`.", "", "firmata close \"uno\"")
	case .Unknown_Label:
		fail(it, .Pin_Unknown_Label, span, label, "", "", strings.concatenate({"firmata connect \"", label, "\""}, context.temp_allocator))
	case .Bad_Pin:
		fail(it, .Pin_Refused, span, "a pin the board has", "A pin is its number on the board, from 0, or for an analog input a text such as \"A0\" with the number of an input the board has.", "", "pin \"uno\" 13 as output")
	case .Cannot:
		fail(it, .Pin_Refused, span, "a pin that can do that", "The board says this pin cannot do that: PWM is only on some pins (3, 5, 6, 9, 10 and 11 on an Uno), analog inputs are A0 and the like, and a servo needs a pin the board's sketch allows.", "", "pin \"uno\" 9 as pwm")
	case .Not_Written:
		fail(it, .Pin_Refused, span, "a pin that is an output", "Only an output, a PWM pin or a servo can be driven with `to`: choose what the pin does first with `as`.", "", "pin \"uno\" 13 as output")
	}
}

@(private)
firmata_verb :: proc(it: ^Interp, e: ^lang.IR, call: lang.IR_Call, code: Verb_Code) {
	label := as_text(eval(it, call.args[0]))
	#partial switch code {
	case .Firmata_Connect:
		port, baud := "", f64(roci.FIRMATA_DEFAULT_BAUD)
		if v, ok := option_value(it, call.options, "port"); ok {
			port = as_text(v)
		}
		if v, ok := option_value(it, call.options, "baud"); ok {
			baud = as_number(v)
		}
		say_firmata_result(it, roci.firmata_connect(label, port, baud), label, e.span)
	case .Firmata_Close:
		say_firmata_result(it, roci.firmata_close(label), label, e.span)
	}
}

// A pin from what a sketch wrote: a number, or text.
@(private)
pin_of_value :: proc(v: Value) -> (pin: roci.Pin_Ref, ok: bool) {
	#partial switch x in v {
	case f64:
		return roci.pin_from_number(x)
	case string:
		return roci.pin_from_text(x)
	}
	return {}, false
}

// `pin "uno" 13 as output`, `pin "uno" 13 to true` and `pin "uno" "A0"`.
@(private)
pin_verb :: proc(it: ^Interp, e: ^lang.IR, call: lang.IR_Call) -> Value {
	label := as_text(eval(it, call.args[0]))
	pin, pin_ok := pin_of_value(eval(it, call.args[1]))
	setting := len(call.options) > 0
	if !pin_ok {
		say_firmata_result(it, .Bad_Pin, label, e.span)
		return nil if setting else 0.0
	}
	if mode, found := option_value(it, call.options, "as"); found {
		say_firmata_result(it, roci.firmata_pin_mode(label, pin, mode_of_word(as_text(mode))), label, e.span)
	}
	if to, found := option_value(it, call.options, "to"); found {
		value := as_number(to) // true is 1 in the interpreter's numbers, and a digital output wants 50 or more
		if as_bool_value(to) {
			value = 100
		}
		say_firmata_result(it, roci.firmata_pin_write(label, pin, value), label, e.span)
	}
	if setting {
		return nil
	}
	return roci.firmata_pin_read(label, pin)
}

@(private)
as_bool_value :: proc(v: Value) -> bool {
	b, is_bool := v.(bool)
	return is_bool && b
}

// The mode a word names (checked against its list when the sketch was read).
@(private)
mode_of_word :: proc(word: string) -> roci.Firmata_Mode {
	switch word {
	case "output": return .Output
	case "pullup": return .Pullup
	case "analog": return .Analog
	case "pwm":    return .Pwm
	case "servo":  return .Servo
	}
	return .Input
}

// Whether a pin's happening is for the pin an `on pin` names, by its number or by its name ("A0").
@(private)
pin_event_matches :: proc(p: ^Interp, arg: ^lang.IR, happening: roci.Happened) -> bool {
	saved_alloc, saved_frame := p.alloc, p.frame
	p.alloc = context.temp_allocator
	frame := Frame{}
	p.frame = &frame
	want_value := eval(p, arg)
	p.alloc, p.frame = saved_alloc, saved_frame
	want, ok := pin_of_value(want_value)
	if !ok {
		return false
	}
	named, _ := roci.pin_from_text(happening.tcp.from)
	return want == named || (!want.analog && want.number == happening.tcp.client)
}
