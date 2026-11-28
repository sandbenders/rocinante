// SPDX-License-Identifier: 0BSD
//
// Serial ports for `serial open`: a port is read by a thread of its own that waits on nothing but the port (a short
// timeout, so it also looks at what is to be sent and whether it was told to stop), and what happens (the port
// opened, a line of text arrived, the port closed) waits in a locked queue until the sketch takes it once a frame. The
// sketch never waits. A line is the bytes up to a newline, the newline and a carriage return before it left off, which
// is what an Arduino's `println` sends. The bytes themselves are read and written by one backend for each family of
// systems (`serial_unix.odin` for macOS, Linux, FreeBSD and OpenBSD, `serial_windows.odin`, `serial_other.odin` for the
// systems that have no serial ports a program can open, such as the phones), which all give the same few procedures.
package platform

import "base:runtime"
import "core:strings"
import "core:sync"
import "core:thread"

// What happened on a port.
Serial_Kind :: enum {
	Open, // the port is open and its settings are made
	Line, // a line of text arrived
	Close, // the port ended, or could not be opened: `text` says why
}

Serial_Happened :: struct {
	kind: Serial_Kind,
	text: string,
}

// Why a port could not be opened.
Serial_Problem :: enum {
	None,
	Not_Found, // no such port
	Not_Allowed, // the system would not let this program open it (on Linux, the user is not in the group that owns it)
	Busy, // another program has it
	Bad_Rate, // a speed the system cannot set
	Unavailable, // this system has no serial ports to open
}

// The longest line read: a longer one comes in pieces.
SERIAL_MAX_LINE :: 1 << 20

// How long a read waits for a byte before it looks at what is to be sent and whether it was told to stop.
SERIAL_READ_WAIT_MS :: 20

// What `serial open` made: one port, read by one thread.
Serial_Endpoint :: struct {
	lock:     sync.Mutex,
	queue:    [dynamic]Serial_Happened,
	outbox:   [dynamic][]byte, // under the lock
	thread:   ^thread.Thread,
	handle:   uintptr,
	name:     string,
	baud:     int,
	stop:     bool, // told to end (atomic)
	done:     bool, // the thread has finished (atomic)
	raw:      bool, // bytes are given as they come, not cut into lines
}

// Opens a port: `name` is how the system calls it ("/dev/ttyACM0", "tty.usbmodem1101", "COM3"), `baud` its speed. The open is done by the
// thread, so nothing waits here: the queue gets `.Open` when it is made, or `.Close` with the reason when it could not be. A port may be
// opened `raw`, in which case what arrives is given as it comes, in pieces of whatever size, and not cut into lines (Firmata is read so).
serial_open_port :: proc(name: string, baud: int, raw := false, allocator := context.allocator) -> ^Serial_Endpoint {
	e := new(Serial_Endpoint, allocator)
	e.name, e.baud, e.raw = strings.clone(name, allocator), baud, raw
	e.queue = make([dynamic]Serial_Happened, 0, 16, allocator)
	heap := runtime.heap_allocator()
	context.allocator = heap
	e.thread = thread.create_and_start_with_data(e, serial_thread)
	return e
}

// Ends the port and lets go of everything the endpoint held. The thread notices within a read's wait.
serial_close_port :: proc(e: ^Serial_Endpoint) {
	if e == nil {
		return
	}
	sync.atomic_store(&e.stop, true)
	if e.thread != nil {
		thread.join(e.thread)
		thread.destroy(e.thread)
	}
	heap := runtime.heap_allocator()
	for b in e.outbox {
		delete(b, heap)
	}
	for h in e.queue {
		delete(h.text, heap)
	}
	allocator := e.queue.allocator
	delete(e.queue)
	delete(e.outbox)
	delete(e.name, allocator)
	free(e, allocator)
}

// Whether the port can still do something: until its thread has ended.
serial_alive :: proc(e: ^Serial_Endpoint) -> bool {
	return e != nil && !sync.atomic_load(&e.done)
}

// Moves what happened into `out`, oldest first, the text copied with `allocator`: the caller frees it.
serial_take :: proc(e: ^Serial_Endpoint, out: ^[dynamic]Serial_Happened, allocator := context.allocator) {
	if e == nil {
		return
	}
	sync.guard(&e.lock)
	heap := runtime.heap_allocator()
	for h in e.queue {
		append(out, Serial_Happened{kind = h.kind, text = strings.clone(h.text, allocator)})
		delete(h.text, heap)
	}
	clear(&e.queue)
}

// Sends bytes to the device, in the order they were given. False when the port is not open or there is nothing to send.
serial_send_bytes :: proc(e: ^Serial_Endpoint, data: []byte) -> bool {
	if e == nil || len(data) == 0 || sync.atomic_load(&e.done) {
		return false
	}
	sync.guard(&e.lock)
	copied := make([]byte, len(data), runtime.heap_allocator())
	copy(copied, data)
	append(&e.outbox, copied)
	return true
}

@(private)
serial_push :: proc(e: ^Serial_Endpoint, kind: Serial_Kind, text: string) {
	sync.guard(&e.lock)
	append(&e.queue, Serial_Happened{kind = kind, text = strings.clone(text, runtime.heap_allocator())})
}

// Words for why a port could not be opened, for the sketch's `on serial close`.
serial_problem_words :: proc(p: Serial_Problem) -> string {
	switch p {
	case .None:        return ""
	case .Not_Found:   return "there is no such port"
	case .Not_Allowed: return "the system does not let this program use the port"
	case .Busy:        return "another program has the port"
	case .Bad_Rate:    return "the port cannot be set to that speed"
	case .Unavailable: return "this system has no serial ports a program can open"
	}
	return ""
}

@(private)
serial_thread :: proc(data: rawptr) {
	e := (^Serial_Endpoint)(data)
	context.allocator = runtime.heap_allocator()
	defer sync.atomic_store(&e.done, true)
	handle, problem := serial_backend_open(e.name, e.baud)
	if problem != .None {
		serial_push(e, .Close, serial_problem_words(problem))
		return
	}
	e.handle = handle
	serial_push(e, .Open, "")
	chunk := make([]byte, 4096)
	pending := make([dynamic]byte)
	defer {
		delete(chunk)
		delete(pending)
	}
	reason := "the port was closed here"
	loop: for !sync.atomic_load(&e.stop) {
		n, ok := serial_backend_read(handle, chunk)
		if !ok {
			reason = "the port was lost"
			break loop
		}
		if n > 0 {
			if e.raw {
				serial_push(e, .Line, string(chunk[:n]))
			} else {
				append(&pending, ..chunk[:n])
				serial_cut_lines(e, &pending)
			}
		}
		// what is waiting to go
		outgoing: [dynamic][]byte
		{
			sync.guard(&e.lock)
			outgoing = e.outbox
			e.outbox = make([dynamic][]byte)
		}
		failed := false
		for b in outgoing {
			if !failed && !serial_backend_write(handle, b) {
				failed = true
			}
			delete(b)
		}
		delete(outgoing)
		if failed {
			reason = "the port was lost"
			break loop
		}
	}
	if len(pending) > 0 {
		serial_push(e, .Line, string(pending[:]))
	}
	serial_backend_close(handle)
	serial_push(e, .Close, reason)
}

// Pushes each whole line of what has arrived, and keeps the rest.
@(private)
serial_cut_lines :: proc(e: ^Serial_Endpoint, pending: ^[dynamic]byte) {
	for {
		newline := -1
		for b, i in pending^ {
			if b == '\n' {
				newline = i
				break
			}
		}
		if newline < 0 {
			if len(pending^) >= SERIAL_MAX_LINE {
				serial_push(e, .Line, string(pending[:]))
				clear(pending)
			}
			return
		}
		line := pending[:newline]
		if len(line) > 0 && line[len(line) - 1] == '\r' {
			line = line[:len(line) - 1]
		}
		serial_push(e, .Line, string(line))
		remove_range(pending, 0, newline + 1)
	}
}

// The names of the serial ports this computer has, the ones a board plugged in by USB makes first.
serial_ports :: proc(allocator := context.allocator) -> []string {
	return serial_backend_list(allocator)
}
