// SPDX-License-Identifier: 0BSD
package roci

import "core:testing"

@(test)
test_the_c_firmata_functions_connect_set_pins_and_read_them :: proc(t: ^testing.T) {
	begin()
	defer finish()
	defer firmata_clear_sent()
	_ = window(200, 200)
	testing.expect_value(t, abi_firmata_connect("uno", "COM3", 57600), 1)
	testing.expect_value(t, abi_firmata_connect("", "COM3", 57600), 0) // a board needs a name
	testing.expect_value(t, abi_firmata_connect("x", "COM3", 0), 0) // and a speed
	testing.expect_value(t, abi_pin_mode("uno", 13, "output"), 1) // kept until the board answers
	testing.expect_value(t, abi_pin_mode("uno", ROCI_A_FOR_TEST, "analog"), 1)
	testing.expect_value(t, abi_pin_mode("uno", 13, "nonsense"), 0)
	testing.expect_value(t, abi_pin_mode("uno", -1, "output"), 0)
	testing.expect_value(t, abi_pin_mode("uno", 1016, "analog"), 0)
	testing.expect_value(t, abi_pin_mode("ghost", 13, "output"), 0)
	testing.expect_value(t, abi_pin_write("uno", 13, 100), 1)
	testing.expect_value(t, abi_pin_write("ghost", 13, 100), 0)
	testing.expect_value(t, abi_pin_read("uno", 13), 0) // not answered yet
	step()
	feed_firmata("uno", {0xF0, 0x79, 2, 5, 'U', 0, 0xF7})
	step()
	caps := make([dynamic]byte, context.temp_allocator)
	append(&caps, 0xF0, 0x6C)
	for pin in 0 ..< 16 {
		append(&caps, 0, 1, 1, 1)
		if pin == 14 || pin == 15 {
			append(&caps, 2, 10)
		}
		append(&caps, 127)
	}
	append(&caps, 0xF7, 0xF0, 0x6A)
	for pin in 0 ..< 16 {
		append(&caps, byte(pin - 14) if pin >= 14 else 127)
	}
	append(&caps, 0xF7)
	feed_firmata("uno", caps[:])
	step()
	testing.expect(t, firmata_is_ready("uno"))
	testing.expect_value(t, abi_pin_read("uno", 13), 100)
	feed_firmata("uno", {0xE0, 0x7F, 0x07})
	step()
	testing.expect_value(t, abi_pin_read("uno", ROCI_A_FOR_TEST), 100)
	testing.expect_value(t, abi_pin_write("uno", 14, 1), 0) // an analog input is not written to
	testing.expect_value(t, abi_firmata_close("uno"), 1)
	testing.expect_value(t, abi_firmata_close("ghost"), 0)
}

// ROCI_A(0), the first analog input.
@(private = "file")
ROCI_A_FOR_TEST :: 1000
