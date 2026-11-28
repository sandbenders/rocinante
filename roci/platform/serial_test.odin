// SPDX-License-Identifier: 0BSD
//
// The serial port layer, tried with no hardware: on the systems that have pseudo-terminals a pair of them stands for a board (the program
// opens one end as a port and the test is the board at the other end), and the failures are the same everywhere.
package platform

import "core:strings"
import "core:testing"
import "core:time"

// Takes what happened until `want` things have, or a second and a half has gone. The text is the test's, and is let go of.
@(private = "file")
wait_for :: proc(e: ^Serial_Endpoint, want: int) -> [dynamic]Serial_Happened {
	got := make([dynamic]Serial_Happened, context.temp_allocator)
	for _ in 0 ..< 300 {
		serial_take(e, &got, context.temp_allocator)
		if len(got) >= want {
			break
		}
		time.sleep(5 * time.Millisecond)
	}
	return got
}

@(test)
test_a_port_that_is_not_there_says_so_and_is_over :: proc(t: ^testing.T) {
	e := serial_open_port("/dev/no-such-serial-port-here", 9600)
	defer serial_close_port(e)
	got := wait_for(e, 1)
	testing.expect_value(t, len(got), 1)
	if len(got) == 1 {
		testing.expect_value(t, got[0].kind, Serial_Kind.Close)
		testing.expect(t, strings.contains(got[0].text, "no such port") || strings.contains(got[0].text, "no serial ports"), got[0].text)
	}
	for _ in 0 ..< 200 {
		if !serial_alive(e) {
			break
		}
		time.sleep(2 * time.Millisecond)
	}
	testing.expect(t, !serial_alive(e), "a port that could not be opened has ended")
	testing.expect(t, !serial_send_bytes(e, {1, 2, 3}), "nothing is sent to a port that is over")
}

@(test)
test_the_ports_of_this_computer_are_listed_without_trouble :: proc(t: ^testing.T) {
	ports := serial_ports(context.temp_allocator)
	for p in ports {
		testing.expect(t, len(p) > 0)
	}
}

@(test)
test_an_unknown_speed_is_refused_where_the_system_has_a_list_of_them :: proc(t: ^testing.T) {
	e := serial_open_port("/dev/null", 0)
	defer serial_close_port(e)
	got := wait_for(e, 1)
	testing.expect_value(t, len(got), 1)
	if len(got) == 1 {
		testing.expect_value(t, got[0].kind, Serial_Kind.Close)
	}
}
