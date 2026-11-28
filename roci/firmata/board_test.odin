// SPDX-License-Identifier: 0BSD
package firmata

import "core:testing"

// A board like an Uno with its pins cut down to eighteen: 0 and 1 are serial, 2 to 13 digital (3, 5, 6, 9, 10 and 11 PWM, 9 a servo too),
// 14 to 17 analog inputs A0 to A3.
@(private = "file")
uno :: proc() -> Board {
	b: Board
	board_init(&b)
	caps := make([dynamic][16]u8, context.temp_allocator)
	for pin in 0 ..< 18 {
		c: [16]u8
		if pin >= 2 {
			c[Pin_Mode.Input], c[Pin_Mode.Output], c[Pin_Mode.Pullup] = 1, 1, 1
		}
		if pin == 3 || pin == 5 || pin == 6 || pin == 9 || pin == 10 || pin == 11 {
			c[Pin_Mode.Pwm] = 8
		}
		if pin == 9 || pin == 10 {
			c[Pin_Mode.Servo] = 14
		}
		if pin >= 14 {
			c[Pin_Mode.Analog] = 10
		}
		append(&caps, c)
	}
	mapping := make([]u8, 18, context.temp_allocator)
	for &m in mapping {
		m = NO_CHANNEL
	}
	for channel in 0 ..< 4 {
		mapping[14 + channel] = u8(channel)
	}
	changed := make([dynamic]int, context.temp_allocator)
	board_apply(&b, Version{2, 5}, &changed, context.temp_allocator)
	board_apply(&b, Firmware{major = 2, minor = 5, name = "StandardFirmata.ino"}, &changed, context.temp_allocator)
	board_apply(&b, Capabilities{pins = caps[:]}, &changed, context.temp_allocator)
	board_apply(&b, Analog_Mapping{channels = mapping}, &changed, context.temp_allocator)
	return b
}

@(test)
test_a_board_is_ready_when_it_has_given_its_name_its_pins_and_its_analog_mapping :: proc(t: ^testing.T) {
	b: Board
	board_init(&b)
	defer board_destroy(&b, context.temp_allocator)
	testing.expect(t, !board_ready(&b))
	changed := make([dynamic]int, context.temp_allocator)
	board_apply(&b, Firmware{name = "x"}, &changed, context.temp_allocator)
	testing.expect(t, !board_ready(&b))
	b = uno()
	testing.expect(t, board_ready(&b))
	testing.expect_value(t, b.firmware.name, "StandardFirmata.ino")
	testing.expect_value(t, b.pin_count, 18)
	testing.expect_value(t, board_pin_of_channel(&b, 0), 14)
	testing.expect_value(t, board_pin_of_channel(&b, 3), 17)
	testing.expect_value(t, board_pin_of_channel(&b, 4), -1)
	testing.expect_value(t, board_pin_of_channel(&b, -1), -1)
}

@(test)
test_pins_can_only_be_set_to_what_the_board_says_they_can_do :: proc(t: ^testing.T) {
	b := uno()
	testing.expect(t, board_can(&b, 13, .Output))
	testing.expect(t, board_can(&b, 9, .Servo))
	testing.expect(t, !board_can(&b, 13, .Servo))
	testing.expect(t, !board_can(&b, 0, .Output), "pin 0 is the serial line")
	testing.expect(t, !board_can(&b, 99, .Output))
	testing.expect(t, !board_can(&b, -1, .Output))
	out := make([dynamic]byte, context.temp_allocator)
	testing.expect(t, !board_set_mode(&b, 13, .Pwm, &out))
	testing.expect_value(t, len(out), 0)
	// before the capabilities have come, any pin may be asked anything
	fresh: Board
	board_init(&fresh)
	testing.expect(t, board_can(&fresh, 40, .Servo))
}

@(test)
test_setting_a_mode_writes_the_mode_and_asks_for_the_readings_of_an_input :: proc(t: ^testing.T) {
	b := uno()
	out := make([dynamic]byte, context.temp_allocator)
	testing.expect(t, board_set_mode(&b, 14, .Analog, &out))
	testing.expect_value(t, len(out), 5)
	testing.expect(t, len(out) == 5 && out[0] == 0xF4 && out[1] == 14 && out[2] == 2 && out[3] == 0xC0 && out[4] == 1, "mode, then reports of channel 0")
	clear(&out)
	testing.expect(t, board_set_mode(&b, 10, .Input, &out)) // port 1 holds pins 8 to 15
	testing.expect(t, len(out) == 5 && out[3] == 0xD1 && out[4] == 1, "reports of port 1")
	clear(&out)
	testing.expect(t, board_set_mode(&b, 9, .Servo, &out))
	testing.expect_value(t, len(out), 11) // the pulse lengths, then the mode
	testing.expect(t, len(out) == 11 && out[1] == 0x70 && out[7] == 0xF7 && out[8] == 0xF4)
	clear(&out)
	testing.expect(t, board_set_mode(&b, 13, .Output, &out))
	testing.expect_value(t, len(out), 3)
}

@(test)
test_an_analog_reading_is_zero_to_a_hundred_and_a_change_is_reported_once :: proc(t: ^testing.T) {
	b := uno()
	out := make([dynamic]byte, context.temp_allocator)
	changed := make([dynamic]int, context.temp_allocator)
	_ = board_set_mode(&b, 14, .Analog, &out)
	testing.expect_value(t, board_reading(&b, 14), 0)
	board_apply(&b, Analog{channel = 0, value = 1023}, &changed, context.temp_allocator)
	testing.expect_value(t, board_reading(&b, 14), 100)
	testing.expect_value(t, len(changed), 1)
	board_apply(&b, Analog{channel = 0, value = 1023}, &changed, context.temp_allocator) // the same again
	testing.expect_value(t, len(changed), 1)
	board_apply(&b, Analog{channel = 0, value = 512}, &changed, context.temp_allocator)
	testing.expect_value(t, board_reading(&b, 14), 50)
	testing.expect_value(t, len(changed), 2)
	board_apply(&b, Analog{channel = 2, value = 9}, &changed, context.temp_allocator) // a channel nothing was set up for
	board_apply(&b, Analog{channel = 9, value = 9}, &changed, context.temp_allocator) // one the board has not
	testing.expect_value(t, len(changed), 2)
}

@(test)
test_a_digital_input_reads_zero_or_a_hundred_from_the_bits_of_its_port :: proc(t: ^testing.T) {
	b := uno()
	out := make([dynamic]byte, context.temp_allocator)
	changed := make([dynamic]int, context.temp_allocator)
	_ = board_set_mode(&b, 2, .Pullup, &out)
	_ = board_set_mode(&b, 4, .Input, &out)
	_ = board_set_mode(&b, 13, .Output, &out)
	board_apply(&b, Digital_Port{port = 0, bits = 0b0000_0100}, &changed, context.temp_allocator)
	testing.expect_value(t, board_reading(&b, 2), 100)
	testing.expect_value(t, board_reading(&b, 4), 0)
	testing.expect_value(t, len(changed), 1)
	board_apply(&b, Digital_Port{port = 0, bits = 0b0001_0100}, &changed, context.temp_allocator)
	testing.expect_value(t, board_reading(&b, 4), 100)
	testing.expect_value(t, len(changed), 2)
	board_apply(&b, Digital_Port{port = 1, bits = 0xFF}, &changed, context.temp_allocator) // pin 13 is an output: its bit is not a reading
	testing.expect_value(t, len(changed), 2)
	board_apply(&b, Digital_Port{port = 40, bits = 0xFF}, &changed, context.temp_allocator) // no such port
	testing.expect_value(t, len(changed), 2)
}

@(test)
test_values_are_written_in_the_languages_units_by_mode :: proc(t: ^testing.T) {
	b := uno()
	out := make([dynamic]byte, context.temp_allocator)
	_ = board_set_mode(&b, 13, .Output, &out)
	_ = board_set_mode(&b, 9, .Pwm, &out)
	_ = board_set_mode(&b, 10, .Servo, &out)
	_ = board_set_mode(&b, 2, .Input, &out)
	clear(&out)
	testing.expect(t, board_write(&b, 13, 100, &out))
	testing.expect(t, len(out) == 3 && out[0] == 0xF5 && out[1] == 13 && out[2] == 1)
	clear(&out)
	testing.expect(t, board_write(&b, 13, 49, &out))
	testing.expect(t, out[2] == 0, "below 50 is low")
	testing.expect_value(t, board_reading(&b, 13), 0)
	clear(&out)
	testing.expect(t, board_write(&b, 9, 50, &out))
	testing.expect(t, len(out) == 3 && out[0] == 0xE9 && out[1] == 128 & 0x7F && out[2] == 1, "half of 255, 8 bits")
	testing.expect_value(t, board_reading(&b, 9), 50)
	clear(&out)
	testing.expect(t, board_write(&b, 9, 250, &out)) // too much is all there is
	testing.expect_value(t, board_reading(&b, 9), 100)
	clear(&out)
	testing.expect(t, board_write(&b, 10, 90, &out))
	testing.expect(t, len(out) == 3 && out[0] == 0xEA && out[1] == 90)
	testing.expect(t, board_write(&b, 10, 400, &out))
	testing.expect_value(t, board_reading(&b, 10), 180)
	clear(&out)
	testing.expect(t, !board_write(&b, 2, 1, &out), "an input is not written to")
	testing.expect(t, !board_write(&b, 5, 1, &out), "a pin with no mode set")
	testing.expect(t, !board_write(&b, 99, 1, &out))
	testing.expect(t, !board_write(&b, 13, nan(), &out))
	testing.expect_value(t, len(out), 0)
}

@(private = "file")
nan :: proc() -> f64 {
	zero := 0.0
	return zero / zero
}
