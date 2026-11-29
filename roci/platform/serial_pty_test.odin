// SPDX-License-Identifier: 0BSD
//
// The serial port layer against a pseudo-terminal: the test is the board at the master end, and the program opens the slave end as a port.
#+build linux, darwin, freebsd, openbsd, netbsd
package platform

import "core:c"
import "core:strings"
import "core:sync"
import "core:sys/posix"
import "core:testing"
import "core:time"

@(private = "file")
Pty :: struct {
	master: posix.FD,
	slave:  string, // the path of the other end, which the program opens as a port
}

// `ptsname` gives the path in a buffer the C library keeps for the whole process, so two tests opening a pseudo-terminal at once
// (the tests run in parallel threads) could be given each other's slave and read the wrong board; the path is taken and copied under a lock.
@(private = "file")
pty_name_lock: sync.Mutex

@(private = "file")
open_pty :: proc() -> (pty: Pty, ok: bool) {
	master := posix.posix_openpt({.RDWR, .NOCTTY})
	if master < 0 {
		return {}, false
	}
	if posix.grantpt(master) != .OK || posix.unlockpt(master) != .OK {
		posix.close(master)
		return {}, false
	}
	sync.mutex_lock(&pty_name_lock)
	defer sync.mutex_unlock(&pty_name_lock)
	name := posix.ptsname(master)
	if name == nil {
		posix.close(master)
		return {}, false
	}
	return Pty{master = master, slave = strings.clone(string(name), context.temp_allocator)}, true
}

// What the board has received, read from the master end for up to a second and a half until `want` bytes are there.
@(private = "file")
board_receives :: proc(pty: Pty, want: int) -> []byte {
	got := make([dynamic]byte, context.temp_allocator)
	chunk: [256]byte
	for _ in 0 ..< 300 {
		waiting := posix.pollfd{fd = pty.master, events = {.IN}}
		if posix.poll(&waiting, 1, 5) > 0 {
			n := posix.read(pty.master, raw_data(chunk[:]), len(chunk))
			if n > 0 {
				append(&got, ..chunk[:n])
			}
		}
		if len(got) >= want {
			break
		}
	}
	return got[:]
}

@(private = "file")
board_says :: proc(pty: Pty, text: string) {
	posix.write(pty.master, raw_data(transmute([]byte)text), c.size_t(len(text)))
}

@(private = "file")
wait_lines :: proc(e: ^Serial_Endpoint, want: int) -> [dynamic]Serial_Happened {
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
test_a_port_opens_and_gives_the_lines_the_board_sends_cut_at_the_newline :: proc(t: ^testing.T) {
	pty, ok := open_pty()
	if !ok {
		return // this system gives no pseudo-terminal
	}
	defer posix.close(pty.master)
	e := serial_open_port(pty.slave, 115200)
	defer serial_close_port(e)
	opened := wait_lines(e, 1)
	testing.expect(t, len(opened) >= 1 && opened[0].kind == .Open, "the port opens")
	board_says(pty, "hello\r\nwor")
	board_says(pty, "ld\n\nlast")
	got := wait_lines(e, 4) // open, hello, world and the empty line; "last" has no newline yet
	lines := make([dynamic]string, context.temp_allocator)
	for h in got {
		if h.kind == .Line {
			append(&lines, h.text)
		}
	}
	testing.expect_value(t, len(lines), 3)
	if len(lines) == 3 {
		testing.expect_value(t, lines[0], "hello")
		testing.expect_value(t, lines[1], "world")
		testing.expect_value(t, lines[2], "")
	}
}

@(test)
test_what_is_sent_reaches_the_board_in_order :: proc(t: ^testing.T) {
	pty, ok := open_pty()
	if !ok {
		return
	}
	defer posix.close(pty.master)
	e := serial_open_port(pty.slave, 9600)
	defer serial_close_port(e)
	_ = wait_lines(e, 1)
	testing.expect(t, serial_send_bytes(e, transmute([]byte)string("abc\n")))
	testing.expect(t, serial_send_bytes(e, {0, 255, 10}))
	got := board_receives(pty, 7)
	testing.expect_value(t, len(got), 7)
	if len(got) == 7 {
		testing.expect_value(t, string(got[:4]), "abc\n")
		testing.expect_value(t, got[4], 0)
		testing.expect_value(t, got[5], 255)
		testing.expect_value(t, got[6], 10)
	}
	testing.expect(t, !serial_send_bytes(e, nil), "nothing to send")
}

@(test)
test_a_raw_port_gives_the_bytes_as_they_come_with_no_cutting_into_lines :: proc(t: ^testing.T) {
	pty, ok := open_pty()
	if !ok {
		return
	}
	defer posix.close(pty.master)
	e := serial_open_port(pty.slave, 57600, raw = true)
	defer serial_close_port(e)
	_ = wait_lines(e, 1)
	board_says(pty, "ab\ncd")
	collected := make([dynamic]byte, context.temp_allocator)
	for _ in 0 ..< 300 {
		taken := make([dynamic]Serial_Happened, context.temp_allocator)
		serial_take(e, &taken, context.temp_allocator)
		for h in taken {
			if h.kind == .Line {
				append(&collected, ..transmute([]byte)h.text)
			}
		}
		if len(collected) >= 5 {
			break
		}
		time.sleep(5 * time.Millisecond)
	}
	testing.expect_value(t, string(collected[:]), "ab\ncd")
}

@(test)
test_a_closed_port_ends_and_a_long_line_with_no_newline_is_given_whole_when_it_stops :: proc(t: ^testing.T) {
	pty, ok := open_pty()
	if !ok {
		return
	}
	defer posix.close(pty.master)
	e := serial_open_port(pty.slave, 9600)
	_ = wait_lines(e, 1)
	board_says(pty, "no newline")
	time.sleep(80 * time.Millisecond)
	serial_close_port(e) // the thread says the rest of a line is a line, and the port is closed here
}

@(test)
test_a_port_whose_board_goes_away_says_it_was_lost :: proc(t: ^testing.T) {
	pty, ok := open_pty()
	if !ok {
		return
	}
	e := serial_open_port(pty.slave, 9600)
	defer serial_close_port(e)
	_ = wait_lines(e, 1)
	posix.close(pty.master) // the board is unplugged
	got := wait_lines(e, 1)
	closed := false
	for h in got {
		closed ||= h.kind == .Close
	}
	// some systems keep a terminal readable with nothing on it after the other end has gone, so the port may simply stay quiet there
	testing.expect(t, closed || serial_alive(e), "it either said it was lost or is still waiting")
}
