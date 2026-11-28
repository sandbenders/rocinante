// SPDX-License-Identifier: 0BSD
//
// What is known of a board: the version of the protocol and of its sketch, which pins can do what, the mode each pin was set to and what it
// reads or was told. `board_apply` takes the board's messages in; the `board_` procedures that set modes and values write the bytes to send
// into a buffer, so the caller owns the port. Readings are in the language's units: a digital input reads 0 or 100, an analog input 0 to
// 100 of what its converter can say, and a servo is an angle in degrees; the raw numbers of the protocol stay inside.
package firmata

import "core:math"
import "core:strings"

// A pin: what it can do, what it was set to, and its latest value.
Pin :: struct {
	resolution: [16]u8, // bits of each mode it supports, 0 for a mode it does not
	channel:    u8, // its analog channel, NO_CHANNEL for none
	mode:       Pin_Mode,
	mode_set:   bool, // `mode` was chosen (before that, a pin is whatever the board starts it as)
	raw:        int, // the latest reading as the protocol says it: 0 or 1 for a digital pin, the converter's number for an analog one
	written:    f64, // the latest value written, in the language's units
}

Board :: struct {
	protocol:     Version,
	firmware:     Firmware, // its name is the board's, let go of with `board_destroy`
	pins:         [MAX_PINS]Pin,
	pin_count:    int, // from the capabilities; 0 until they come
	have_version: bool,
	have_firmware: bool,
	have_capabilities: bool,
	have_mapping: bool,
	port_bits:    [16]u8, // each digital port as the board last said it
	channel_pin:  [16]int, // the pin of each analog channel, -1 for none
}

board_init :: proc(b: ^Board) {
	b^ = {}
	for &c in b.channel_pin {
		c = -1
	}
	for &p in b.pins {
		p.channel = NO_CHANNEL
	}
}

board_destroy :: proc(b: ^Board, allocator := context.allocator) {
	delete(b.firmware.name, allocator)
	b.firmware = {}
}

// Whether the board has said enough to be used: it has answered, and told which pins do what.
board_ready :: proc(b: ^Board) -> bool {
	return b.have_firmware && b.have_capabilities && b.have_mapping
}

// Takes in a message from the board. `changed` gets the pins whose readings changed (a pin once for each change), so the sketch can be told.
board_apply :: proc(b: ^Board, m: Message, changed: ^[dynamic]int, allocator := context.allocator) {
	switch v in m {
	case Version:
		b.protocol, b.have_version = v, true
	case Firmware:
		delete(b.firmware.name, allocator)
		b.firmware = Firmware{major = v.major, minor = v.minor, name = strings.clone(v.name, allocator)}
		b.have_firmware = true
	case Capabilities:
		b.pin_count = min(len(v.pins), MAX_PINS)
		for i in 0 ..< b.pin_count {
			b.pins[i].resolution = v.pins[i]
		}
		b.have_capabilities = true
	case Analog_Mapping:
		for &c in b.channel_pin {
			c = -1
		}
		for channel, pin in v.channels {
			if pin >= MAX_PINS {
				break
			}
			b.pins[pin].channel = channel
			if channel != NO_CHANNEL && int(channel) < len(b.channel_pin) {
				b.channel_pin[channel] = pin
			}
		}
		b.have_mapping = true
	case Digital_Port:
		if v.port >= len(b.port_bits) {
			return
		}
		b.port_bits[v.port] = v.bits
		for bit in 0 ..< 8 {
			pin := v.port * 8 + bit
			if pin >= MAX_PINS {
				break
			}
			if b.pins[pin].mode_set && (b.pins[pin].mode == .Input || b.pins[pin].mode == .Pullup) {
				now := int((v.bits >> u8(bit)) & 1)
				if now != b.pins[pin].raw {
					b.pins[pin].raw = now
					append(changed, pin)
				}
			}
		}
	case Analog:
		if v.channel >= len(b.channel_pin) || b.channel_pin[v.channel] < 0 {
			return
		}
		pin := b.channel_pin[v.channel]
		if !b.pins[pin].mode_set || b.pins[pin].mode != .Analog {
			return // a reading nobody asked for
		}
		old := board_reading(b, pin)
		b.pins[pin].raw = v.value
		if board_reading(b, pin) != old {
			append(changed, pin)
		}
	case Text:
	}
}

// The pin of an analog channel (A0 is channel 0), or -1 when the board has none such.
board_pin_of_channel :: proc(b: ^Board, channel: int) -> int {
	if channel < 0 || channel >= len(b.channel_pin) {
		return -1
	}
	return b.channel_pin[channel]
}

// Whether the board says a pin can be set to a mode (before the capabilities have come, every pin of the first sixty-four is allowed
// every mode, so a sketch can ask in any order).
board_can :: proc(b: ^Board, pin: int, mode: Pin_Mode) -> bool {
	if pin < 0 || pin >= MAX_PINS {
		return false
	}
	if !b.have_capabilities {
		return true
	}
	return pin < b.pin_count && b.pins[pin].resolution[mode] != 0
}

// The bits an analog pin reads or writes in, with the usual when the board has not said: a 10-bit converter, 8-bit PWM.
@(private)
bits_of :: proc(b: ^Board, pin: int, mode: Pin_Mode) -> u8 {
	if pin >= 0 && pin < MAX_PINS && b.pins[pin].resolution[mode] != 0 {
		return b.pins[pin].resolution[mode]
	}
	return 10 if mode == .Analog else 8
}

// The latest value of a pin in the language's units: 0 or 100 for a digital pin, 0 to 100 for an analog input, and what was last written
// for an output, a PWM pin (0 to 100) or a servo (degrees). 0 for a pin that is not there.
board_reading :: proc(b: ^Board, pin: int) -> f64 {
	if pin < 0 || pin >= MAX_PINS {
		return 0
	}
	p := b.pins[pin]
	switch p.mode {
	case .Analog:
		if !p.mode_set {
			return 0
		}
		top := f64((int(1) << bits_of(b, pin, .Analog)) - 1)
		return math.round_f64(f64(p.raw) / top * 1000) / 10 // to a tenth of a unit
	case .Input, .Pullup:
		return 100 if p.raw != 0 else 0
	case .Output, .Pwm, .Servo:
		return p.written
	case .Shift, .I2c, .One_Wire, .Stepper, .Encoder, .Serial:
	}
	return 0
}

// Sets a pin's mode and writes what tells the board: the mode itself, and for an input that its readings are to be sent (an analog input by
// its channel, a digital input by its port), for a servo its pulse lengths. Gives false for a pin that cannot do it, writing nothing.
board_set_mode :: proc(b: ^Board, pin: int, mode: Pin_Mode, out: ^[dynamic]byte) -> bool {
	if !board_can(b, pin, mode) {
		return false
	}
	b.pins[pin].mode, b.pins[pin].mode_set = mode, true
	b.pins[pin].raw, b.pins[pin].written = 0, 0
	if mode == .Servo {
		encode_servo_config(out, pin, 544, 2400)
	}
	encode_set_pin_mode(out, pin, mode)
	#partial switch mode {
	case .Analog:
		if channel := b.pins[pin].channel; channel != NO_CHANNEL {
			encode_report_analog(out, int(channel), true)
		}
	case .Input, .Pullup:
		encode_report_digital(out, pin / 8, true)
	}
	return true
}

// Writes a value to a pin in the language's units: high or low for a digital output (50 and over is high), 0 to 100 for a PWM pin,
// degrees for a servo. A pin that is not an output of one of these kinds writes nothing and gives false.
board_write :: proc(b: ^Board, pin: int, value: f64, out: ^[dynamic]byte) -> bool {
	if pin < 0 || pin >= MAX_PINS || !b.pins[pin].mode_set || math.is_nan(value) {
		return false
	}
	switch b.pins[pin].mode {
	case .Output:
		high := value >= 50
		b.pins[pin].written = 100 if high else 0
		encode_digital_write(out, pin, high)
		return true
	case .Pwm:
		percent := clamp(value, 0, 100)
		b.pins[pin].written = percent
		top := f64((int(1) << bits_of(b, pin, .Pwm)) - 1)
		encode_analog_write(out, pin, int(math.round_f64(percent / 100 * top)))
		return true
	case .Servo:
		angle := clamp(value, 0, 180)
		b.pins[pin].written = angle
		encode_analog_write(out, pin, int(math.round_f64(angle)))
		return true
	case .Input, .Analog, .Pullup, .Shift, .I2c, .One_Wire, .Stepper, .Encoder, .Serial:
	}
	return false
}
