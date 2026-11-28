// SPDX-License-Identifier: 0BSD
//
// Boards for C: roci_firmata_connect connects to an Arduino (or any board that runs StandardFirmata) under a label, roci_pin_mode, roci_pin_write
// and roci_pin_read set, drive and read its pins, and what happens comes to roci_on handlers for "firmata open", "pin" and "firmata close" with
// the label as the argument, as events of kinds 30 to 32 whose `tcp` holds the news: for "pin", `client` is the pin's number, `from` its name and
// `text` its new reading. A pin is a whole number from 0 (13 is an Uno's LED), or ROCI_A(n) for an analog input (ROCI_A(0) is A0).
package roci

import "core:c"

abi_firmata_group :: proc(all: ^[dynamic]Abi_Entry) {
	append(all, abi_entry("roci_firmata_connect", typeid_of(type_of(abi_firmata_connect)), "int roci_firmata_connect(const char *label, const char *port, int baud)", "Connects to a board that runs StandardFirmata under a label of up to 64 letters. `port` is the serial port's name or NULL for the first roci_serial_port_name lists, `baud` its speed (StandardFirmata's is 57600). Nothing waits: an Arduino starts again when it is connected, and roci_on \"firmata open\" says when it has answered and its pins are usable; \"firmata close\" says, with the reason, when it never answers or is unplugged. What is asked of pins before then is done in order the moment it has. The same label to the same port again changes nothing. Gives 1, or 0 for a label that is no name, a speed that is no whole number, no port or as many boards (four) already connected."))
	append(all, abi_entry("roci_firmata_close", typeid_of(type_of(abi_firmata_close)), "int roci_firmata_close(const char *label)", "Disconnects from the board under a label; \"firmata close\" says so as an event. Gives 1, or 0 for a label no board has."))
	append(all, abi_entry("roci_pin_mode", typeid_of(type_of(abi_pin_mode)), "int roci_pin_mode(const char *label, int pin, const char *mode)", "Sets what a pin does: \"input\", \"output\", \"pullup\", \"analog\", \"pwm\" or \"servo\". Gives 1, or 0 for a label no board has, a pin that is not there, a mode the board says the pin cannot have or a mode that is none of those."))
	append(all, abi_entry("roci_pin_write", typeid_of(type_of(abi_pin_write)), "int roci_pin_write(const char *label, int pin, double value)", "Drives a pin: for an output, 50 and over is high and less is low; for a PWM pin 0 to 100; for a servo degrees from 0 to 180. Gives 1, or 0 for a label no board has, a pin that is not there or one that is not an output, a PWM pin or a servo."))
	append(all, abi_entry("roci_pin_read", typeid_of(type_of(abi_pin_read)), "double roci_pin_read(const char *label, int pin)", "What a pin reads now: 0 or 100 for a digital input, 0 to 100 for an analog one, what was last written for an output; 0 for a board that has not answered, or a pin it does not have."))
}

// A pin from a number: 1000 and up is an analog input, A0 being 1000.
@(private)
abi_pin_ref :: proc(pin: c.int) -> (Pin_Ref, bool) {
	if pin >= 1000 {
		if pin >= 1016 {
			return {}, false
		}
		return Pin_Ref{number = int(pin - 1000), analog = true}, true
	}
	return pin_from_number(f64(pin))
}

@(private)
firmata_ok :: proc(r: Firmata_Result) -> c.int {
	return 1 if r == .Ok else 0
}

@(export, link_name = "roci_firmata_connect")
abi_firmata_connect :: proc "c" (label, port: cstring, baud: c.int) -> c.int {
	context = abi_context()
	return firmata_ok(firmata_connect(text_from_abi(label), text_from_abi(port), f64(baud)))
}

@(export, link_name = "roci_firmata_close")
abi_firmata_close :: proc "c" (label: cstring) -> c.int {
	context = abi_context()
	return firmata_ok(firmata_close(text_from_abi(label)))
}

@(export, link_name = "roci_pin_mode")
abi_pin_mode :: proc "c" (label: cstring, pin: c.int, mode: cstring) -> c.int {
	context = abi_context()
	ref, ok := abi_pin_ref(pin)
	if !ok {
		return 0
	}
	chosen: Firmata_Mode
	switch text_from_abi(mode) {
	case "input":  chosen = .Input
	case "output": chosen = .Output
	case "pullup": chosen = .Pullup
	case "analog": chosen = .Analog
	case "pwm":    chosen = .Pwm
	case "servo":  chosen = .Servo
	case:          return 0
	}
	return firmata_ok(firmata_pin_mode(text_from_abi(label), ref, chosen))
}

@(export, link_name = "roci_pin_write")
abi_pin_write :: proc "c" (label: cstring, pin: c.int, value: f64) -> c.int {
	context = abi_context()
	ref, ok := abi_pin_ref(pin)
	if !ok {
		return 0
	}
	return firmata_ok(firmata_pin_write(text_from_abi(label), ref, value))
}

@(export, link_name = "roci_pin_read")
abi_pin_read :: proc "c" (label: cstring, pin: c.int) -> f64 {
	context = abi_context()
	ref, ok := abi_pin_ref(pin)
	if !ok {
		return 0
	}
	return firmata_pin_read(text_from_abi(label), ref)
}
