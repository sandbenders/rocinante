// SPDX-License-Identifier: 0BSD
//
// Firmata, the protocol an Arduino (or any board that runs StandardFirmata) speaks over its serial port so a computer can set its pins
// and read its inputs: https://github.com/firmata/protocol. This package is the protocol and nothing else, in bytes: `parse` turns what
// the board sent into messages as the bytes arrive (a message may come in pieces), `Board` keeps what the board has told us (its
// version, which pins can do what, what each reads), and the `encode_` procedures write the bytes to send. It knows no ports and no
// threads, so all of it is tested with byte strings. Pins are the board's own numbers (13 is the LED of an Uno, A0 is pin 14 there); an
// analog input is also an analog channel (A0 is channel 0), which the board says in its analog mapping.
package firmata

import "core:mem"
import "core:strings"

// What a pin can be set to, in the numbers the protocol gives them.
Pin_Mode :: enum u8 {
	Input    = 0,
	Output   = 1,
	Analog   = 2, // reads a voltage
	Pwm      = 3, // writes a voltage as a pulse width
	Servo    = 4,
	Shift    = 5,
	I2c      = 6,
	One_Wire = 7,
	Stepper  = 8,
	Encoder  = 9,
	Serial   = 10,
	Pullup   = 11, // an input with the board's resistor holding it high
}

// The most pins a board has: the protocol numbers them in 7 bits.
MAX_PINS :: 128

// A message from the board.
Message :: union {
	Version,
	Firmware,
	Digital_Port,
	Analog,
	Capabilities,
	Analog_Mapping,
	Text,
}

// The version of the protocol the board speaks.
Version :: struct {
	major, minor: u8,
}

// The name and version of the sketch on the board ("StandardFirmata.ino").
Firmware :: struct {
	major, minor: u8,
	name:         string, // made with the allocator `parse` was given
}

// The eight pins of a port (pins 8 times the port, up to that plus 7) as they read now, one bit each.
Digital_Port :: struct {
	port: int,
	bits: u8,
}

// An analog input (a channel, counting from 0, which is A0 on an Arduino) and its raw reading.
Analog :: struct {
	channel: int,
	value:   int,
}

// What each pin can do: the resolution in bits of each mode it supports, 0 for a mode it does not.
Capabilities :: struct {
	pins: [][16]u8, // made with the allocator `parse` was given
}

// The analog channel of each pin, 127 for a pin that has none.
Analog_Mapping :: struct {
	channels: []u8, // made with the allocator `parse` was given
}

// A text the board sent on purpose, for a person to read.
Text :: struct {
	text: string, // made with the allocator `parse` was given
}

NO_CHANNEL :: 127

// The longest message the parser keeps: a capability answer for a board with a hundred pins is about 1.5 KB.
MAX_MESSAGE :: 8192

Parser :: struct {
	command:  u8, // the message being read: 0xF0 for a system exclusive one, else the type byte with the pin or port taken off
	argument: int, // the pin or port of a message that has one
	have:     int, // how many data bytes of a short message have come
	data:     [2]u8,
	sysex:    [dynamic]u8,
	skipping: bool, // a message too long to keep: the rest of it is let by
}

parser_destroy :: proc(p: ^Parser) {
	delete(p.sysex)
	p^ = {}
}

// Reads bytes the board sent and appends the messages they finish to `out`. A message may be split between calls, and bytes that are no
// part of a message (what a board prints while it starts, say) are let by. Texts and lists in the messages are made with `allocator`.
parse :: proc(p: ^Parser, input: []byte, out: ^[dynamic]Message, allocator := context.allocator) {
	for b in input {
		if b >= 0x80 {
			// a command byte begins a message and ends any one that was not finished
			switch {
			case b == 0xF0:
				p.command, p.have, p.skipping = 0xF0, 0, false
				clear(&p.sysex)
			case b == 0xF7:
				if p.command == 0xF0 && !p.skipping {
					finish_sysex(p, out, allocator)
				}
				p.command, p.have, p.skipping = 0, 0, false
				clear(&p.sysex)
			case b == 0xF9:
				p.command, p.have = 0xF9, 0
			case b >= 0xE0 && b <= 0xEF:
				p.command, p.argument, p.have = 0xE0, int(b & 0x0F), 0
			case b >= 0x90 && b <= 0x9F:
				p.command, p.argument, p.have = 0x90, int(b & 0x0F), 0
			case:
				p.command, p.have = 0, 0 // a command this does not read: its data bytes are let by
			}
			continue
		}
		switch p.command {
		case 0xF0:
			if len(p.sysex) < MAX_MESSAGE {
				append(&p.sysex, b)
			} else {
				p.skipping = true
			}
		case 0xF9:
			p.data[p.have] = b
			p.have += 1
			if p.have == 2 {
				append(out, Version{major = p.data[0], minor = p.data[1]})
				p.have = 0
			}
		case 0xE0:
			p.data[p.have] = b
			p.have += 1
			if p.have == 2 {
				append(out, Analog{channel = p.argument, value = int(p.data[0]) | int(p.data[1]) << 7})
				p.have = 0
			}
		case 0x90:
			p.data[p.have] = b
			p.have += 1
			if p.have == 2 {
				append(out, Digital_Port{port = p.argument, bits = p.data[0] | (p.data[1] & 1) << 7})
				p.have = 0
			}
		}
	}
}

// The sysex messages the library reads: firmware, capabilities, the analog mapping and strings. Others are let by.
@(private)
finish_sysex :: proc(p: ^Parser, out: ^[dynamic]Message, allocator: mem.Allocator) {
	if len(p.sysex) == 0 {
		return
	}
	body := p.sysex[1:]
	switch p.sysex[0] {
	case 0x79: // report firmware: major, minor, then the name as 7-bit pairs
		if len(body) < 2 {
			return
		}
		out_name := strings.builder_make(allocator)
		for i := 2; i + 1 < len(body); i += 2 {
			strings.write_byte(&out_name, body[i] | body[i + 1] << 7)
		}
		append(out, Firmware{major = body[0], minor = body[1], name = strings.to_string(out_name)})
	case 0x71: // string data: 7-bit pairs
		out_text := strings.builder_make(allocator)
		for i := 0; i + 1 < len(body); i += 2 {
			strings.write_byte(&out_text, body[i] | body[i + 1] << 7)
		}
		append(out, Text{text = strings.to_string(out_text)})
	case 0x6C: // capability response: for each pin pairs of mode and resolution, then 127
		pins := make([dynamic][16]u8, allocator)
		current: [16]u8
		i := 0
		for i < len(body) {
			if body[i] == 127 {
				append(&pins, current)
				current = {}
				i += 1
				continue
			}
			if i + 1 >= len(body) {
				break
			}
			if mode := body[i]; mode < 16 {
				current[mode] = body[i + 1]
			}
			i += 2
		}
		append(out, Capabilities{pins = pins[:]})
	case 0x6A: // analog mapping response: a channel for each pin
		channels := make([]u8, len(body), allocator)
		copy(channels, body)
		append(out, Analog_Mapping{channels = channels})
	}
}

// Lets go of what a message holds.
message_destroy :: proc(m: Message, allocator := context.allocator) {
	switch v in m {
	case Firmware:
		delete(v.name, allocator)
	case Text:
		delete(v.text, allocator)
	case Capabilities:
		delete(v.pins, allocator)
	case Analog_Mapping:
		delete(v.channels, allocator)
	case Version, Digital_Port, Analog:
	}
}

// ---- what to send ----

// The 14 bits of a value as the two 7-bit bytes the protocol sends.
@(private)
low7 :: proc(v: int) -> u8 {
	return u8(v & 0x7F)
}

@(private)
high7 :: proc(v: int) -> u8 {
	return u8((v >> 7) & 0x7F)
}

// Asks for the board's version of the protocol (it also answers by itself when it starts).
encode_query_version :: proc(out: ^[dynamic]byte) {
	append(out, 0xF9)
}

// Asks for the name of the board's sketch; the answer comes as `Firmware`.
encode_query_firmware :: proc(out: ^[dynamic]byte) {
	append(out, 0xF0, 0x79, 0xF7)
}

// Asks what each pin can do; the answer comes as `Capabilities`.
encode_query_capabilities :: proc(out: ^[dynamic]byte) {
	append(out, 0xF0, 0x6B, 0xF7)
}

// Asks which pins are analog inputs; the answer comes as `Analog_Mapping`.
encode_query_analog_mapping :: proc(out: ^[dynamic]byte) {
	append(out, 0xF0, 0x69, 0xF7)
}

// Starts the board as if its reset button was pressed.
encode_reset :: proc(out: ^[dynamic]byte) {
	append(out, 0xFF)
}

// Sets what a pin does.
encode_set_pin_mode :: proc(out: ^[dynamic]byte, pin: int, mode: Pin_Mode) {
	append(out, 0xF4, low7(pin), u8(mode))
}

// Puts a digital output high or low.
encode_digital_write :: proc(out: ^[dynamic]byte, pin: int, high: bool) {
	append(out, 0xF5, low7(pin), 1 if high else 0)
}

// Writes a value to an analog output (a PWM pin or a servo): the short message for pins up to 15 and values up to 14 bits, else the
// longer one.
encode_analog_write :: proc(out: ^[dynamic]byte, pin: int, value: int) {
	raw := max(value, 0)
	if pin <= 15 && raw < 1 << 14 {
		append(out, 0xE0 | u8(pin), low7(raw), high7(raw))
		return
	}
	append(out, 0xF0, 0x6F, low7(pin))
	v := raw
	for {
		append(out, u8(v & 0x7F))
		v >>= 7
		if v == 0 {
			break
		}
	}
	append(out, 0xF7)
}

// Tells the board to send the readings of an analog channel (A0 is channel 0) as they change, or to stop.
encode_report_analog :: proc(out: ^[dynamic]byte, channel: int, on: bool) {
	append(out, 0xC0 | u8(channel & 0x0F), 1 if on else 0)
}

// Tells the board to send the pins of a digital port (8 pins) as they change, or to stop.
encode_report_digital :: proc(out: ^[dynamic]byte, port: int, on: bool) {
	append(out, 0xD0 | u8(port & 0x0F), 1 if on else 0)
}

// Sets the pulse lengths, in microseconds, a servo pin maps 0 and 180 degrees to.
encode_servo_config :: proc(out: ^[dynamic]byte, pin: int, min_pulse, max_pulse: int) {
	append(out, 0xF0, 0x70, low7(pin), low7(min_pulse), high7(min_pulse), low7(max_pulse), high7(max_pulse), 0xF7)
}

// How often the board samples its analog inputs, in milliseconds.
encode_sampling_interval :: proc(out: ^[dynamic]byte, milliseconds: int) {
	append(out, 0xF0, 0x7A, low7(milliseconds), high7(milliseconds), 0xF7)
}
