// SPDX-License-Identifier: 0BSD
package firmata

import "core:testing"

@(private = "file")
read_all :: proc(p: ^Parser, pieces: ..[]byte) -> [dynamic]Message {
	out := make([dynamic]Message, context.temp_allocator)
	for piece in pieces {
		parse(p, piece, &out, context.temp_allocator)
	}
	return out
}

@(test)
test_a_version_and_the_readings_are_parsed_and_a_message_may_come_in_pieces :: proc(t: ^testing.T) {
	p: Parser
	defer parser_destroy(&p)
	got := read_all(&p, {0xF9, 2, 5}, {0xE3, 0x7F}, {0x07}, {0x91, 0x05, 0x01})
	if !testing.expect_value(t, len(got), 3) {
		return
	}
	version, is_version := got[0].(Version)
	testing.expect(t, is_version)
	testing.expect_value(t, version, Version{2, 5})
	analog, is_analog := got[1].(Analog)
	testing.expect(t, is_analog)
	testing.expect_value(t, analog, Analog{channel = 3, value = 1023})
	port, is_port := got[2].(Digital_Port)
	testing.expect(t, is_port)
	testing.expect_value(t, port, Digital_Port{port = 1, bits = 0x85})
}

@(test)
test_a_firmware_report_gives_its_name_from_the_pairs_of_seven_bits :: proc(t: ^testing.T) {
	p: Parser
	defer parser_destroy(&p)
	got := read_all(&p, {0xF0, 0x79, 2, 5, 'S', 0, 'F', 0}, {'.', 0, 'i', 0, 0xF7})
	if !testing.expect_value(t, len(got), 1) {
		return
	}
	firmware, is_firmware := got[0].(Firmware)
	testing.expect(t, is_firmware)
	testing.expect_value(t, firmware.name, "SF.i")
	testing.expect_value(t, firmware.major, 2)
	testing.expect_value(t, firmware.minor, 5)
	// a character above 127 is two bytes
	more := read_all(&p, {0xF0, 0x79, 1, 0, 0x41 & 0x7F, 0, 0xF7})
	testing.expect_value(t, len(more), 1)
}

@(test)
test_the_capabilities_and_the_analog_mapping_of_a_board_are_parsed :: proc(t: ^testing.T) {
	p: Parser
	defer parser_destroy(&p)
	// pin 0: input and output, pin 1: input, output, analog (10 bits) and PWM (8 bits); each pin ends with 127
	caps := []byte{0xF0, 0x6C, 0, 1, 1, 1, 127, 0, 1, 1, 1, 2, 10, 3, 8, 127, 0xF7}
	mapping := []byte{0xF0, 0x6A, 127, 0, 0xF7}
	got := read_all(&p, caps, mapping)
	if !testing.expect_value(t, len(got), 2) {
		return
	}
	capabilities, ok := got[0].(Capabilities)
	testing.expect(t, ok)
	if testing.expect_value(t, len(capabilities.pins), 2) {
		testing.expect_value(t, capabilities.pins[0][Pin_Mode.Input], 1)
		testing.expect_value(t, capabilities.pins[0][Pin_Mode.Analog], 0)
		testing.expect_value(t, capabilities.pins[1][Pin_Mode.Analog], 10)
		testing.expect_value(t, capabilities.pins[1][Pin_Mode.Pwm], 8)
	}
	analog, mapped := got[1].(Analog_Mapping)
	testing.expect(t, mapped)
	testing.expect_value(t, len(analog.channels), 2)
	testing.expect_value(t, analog.channels[0], NO_CHANNEL)
	testing.expect_value(t, analog.channels[1], 0)
}

@(test)
test_bytes_that_belong_to_no_message_are_let_by_and_a_new_command_ends_an_unfinished_one :: proc(t: ^testing.T) {
	p: Parser
	defer parser_destroy(&p)
	// what a board prints while it starts, then a half message that a version report cuts off, then a command the library does not read
	got := read_all(&p, {'h', 'i', 10, 0xE1, 0x05, 0xF9, 2, 3, 0xA5, 1, 2, 3, 0xE0, 1, 0})
	if !testing.expect_value(t, len(got), 2) {
		return
	}
	version, is_version := got[0].(Version)
	testing.expect(t, is_version)
	testing.expect_value(t, version, Version{2, 3})
	analog, is_analog := got[1].(Analog)
	testing.expect(t, is_analog)
	testing.expect_value(t, analog, Analog{channel = 0, value = 1})
	// a system exclusive message of a kind the library does not read, and a string
	text := read_all(&p, {0xF0, 0x33, 1, 2, 3, 0xF7}, {0xF0, 0x71, 'o', 0, 'k', 0, 0xF7})
	if testing.expect_value(t, len(text), 1) {
		testing.expect_value(t, text[0].(Text).text, "ok")
	}
	// an empty one, and the end of one that never began
	testing.expect_value(t, len(read_all(&p, {0xF0, 0xF7}, {0xF7})), 0)
}

@(test)
test_a_message_longer_than_the_most_kept_is_let_by_and_the_next_one_still_reads :: proc(t: ^testing.T) {
	p: Parser
	defer parser_destroy(&p)
	long := make([]byte, MAX_MESSAGE + 100, context.temp_allocator)
	for &b in long {
		b = 1
	}
	got := read_all(&p, {0xF0, 0x6A}, long, {0xF7}, {0xF9, 2, 5})
	if testing.expect_value(t, len(got), 1) {
		version, is_version := got[0].(Version)
		testing.expect(t, is_version)
		testing.expect_value(t, version, Version{2, 5})
	}
}

@(test)
test_what_is_sent_is_the_bytes_of_the_protocol :: proc(t: ^testing.T) {
	out := make([dynamic]byte, context.temp_allocator)
	expect :: proc(t: ^testing.T, out: ^[dynamic]byte, want: []byte, loc := #caller_location) {
		testing.expect_value(t, len(out^), len(want), loc)
		for b, i in want {
			if i < len(out^) {
				testing.expectf(t, out[i] == b, "byte %d is %#x and should be %#x", i, out[i], b, loc = loc)
			}
		}
		clear(out)
	}
	encode_query_version(&out)
	expect(t, &out, {0xF9})
	encode_query_firmware(&out)
	expect(t, &out, {0xF0, 0x79, 0xF7})
	encode_query_capabilities(&out)
	expect(t, &out, {0xF0, 0x6B, 0xF7})
	encode_query_analog_mapping(&out)
	expect(t, &out, {0xF0, 0x69, 0xF7})
	encode_reset(&out)
	expect(t, &out, {0xFF})
	encode_set_pin_mode(&out, 13, .Output)
	expect(t, &out, {0xF4, 13, 1})
	encode_set_pin_mode(&out, 9, .Pwm)
	expect(t, &out, {0xF4, 9, 3})
	encode_digital_write(&out, 13, true)
	expect(t, &out, {0xF5, 13, 1})
	encode_digital_write(&out, 13, false)
	expect(t, &out, {0xF5, 13, 0})
	encode_analog_write(&out, 9, 255)
	expect(t, &out, {0xE9, 0x7F, 0x01})
	encode_analog_write(&out, 20, 300) // a pin above 15: the longer message, the value in 7-bit pieces
	expect(t, &out, {0xF0, 0x6F, 20, 300 & 0x7F, 300 >> 7, 0xF7})
	encode_analog_write(&out, 3, 20000) // a value above 14 bits: also the longer one
	expect(t, &out, {0xF0, 0x6F, 3, 20000 & 0x7F, (20000 >> 7) & 0x7F, 20000 >> 14, 0xF7})
	encode_analog_write(&out, 3, -5)
	expect(t, &out, {0xE3, 0, 0})
	encode_report_analog(&out, 2, true)
	expect(t, &out, {0xC2, 1})
	encode_report_digital(&out, 1, false)
	expect(t, &out, {0xD1, 0})
	encode_servo_config(&out, 9, 544, 2400)
	expect(t, &out, {0xF0, 0x70, 9, 544 & 0x7F, 544 >> 7, 2400 & 0x7F, 2400 >> 7, 0xF7})
	encode_sampling_interval(&out, 19)
	expect(t, &out, {0xF0, 0x7A, 19, 0, 0xF7})
}
