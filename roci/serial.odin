// SPDX-License-Identifier: 0BSD
//
// Serial ports, a wire to a board or any device that talks in lines of text: `serial_open` opens one by the name the system gives it
// ("/dev/ttyACM0", "COM3") or, with none given, the first the computer lists (a board plugged in by USB comes first), and each port is
// named by a label the sketch chooses. What happens on them (a port opened, a line arrived, a port closed) is a thing that happened in
// the frame (`Serial_Open`, `Serial_Line`, `Serial_Close`), logged against the window that has the focus (or the first), so the
// language's `on serial "label"` runs once for each. Nothing waits: ports are opened and read by threads (`platform/serial.odin`). A
// headless sketch and a test open nothing; they give it what would happen with `feed_serial` and read what was sent with
// `serial_sent_messages`.
package roci

import "core:strings"

import "platform"

// The most ports a sketch has open at once.
SERIAL_MAX_PORTS :: 8

// The speed a port is opened at when the sketch does not say: what most Arduino sketches begin with.
SERIAL_DEFAULT_BAUD :: 9600

// What became of asking for a port or a send.
Serial_Result :: enum {
	Ok,
	Bad_Name, // a port needs a name
	Bad_Baud, // a speed is a whole number above 0
	No_Port, // no port was named and this computer has none
	Too_Many, // as many ports as a sketch may have are open
	Unknown_Label, // no port has that name
	Empty, // there is nothing to send
	Not_Sent, // the port is not open to send to
}

// What a headless sketch sent, for tests to read: the label and the bytes.
Serial_Sent :: struct {
	label: string,
	data:  []byte,
}

// What a headless sketch asked to open, for tests to read.
Serial_Asked :: struct {
	label: string,
	port:  string,
	baud:  int,
}

@(private)
Serial_Entry :: struct {
	endpoint: ^platform.Serial_Endpoint, // nil in a headless sketch
	port:     string,
	baud:     int,
	closing:  bool, // `serial_close` was asked: it is let go of once it says it is closed
}

@(private)
Serial_Fed :: struct {
	kind:    platform.Serial_Kind,
	message: Tcp_Message,
}

@(thread_local) @(private) serial_entries: map[string]Serial_Entry
@(thread_local) @(private) serial_fed: [dynamic]Serial_Fed
@(thread_local) @(private) serial_sent: [dynamic]Serial_Sent
@(thread_local) @(private) serial_asked: [dynamic]Serial_Asked
// The text of the frame's happenings: it is read after the frame's own memory is let go of (a test reads the log after `step`), so it is
// kept here until the next frame's replaces it.
@(thread_local) @(private) serial_kept: [dynamic]string
// For tests: the ports this computer is said to have, in place of the real list.
@(thread_local) @(private) serial_pretend_ports: []string
@(thread_local) @(private) serial_pretend_listing: bool

@(private)
serial_pretend :: proc() -> bool {
	return the.headless || graphics_refused
}

// The ports of this computer, as `serial ports` says them: a board plugged in comes first. The list is made with the allocator given.
serial_port_names :: proc(allocator := context.allocator) -> []string {
	if serial_pretend_listing {
		out := make([]string, len(serial_pretend_ports), allocator)
		for p, i in serial_pretend_ports {
			out[i] = strings.clone(p, allocator)
		}
		return out
	}
	if serial_pretend() {
		return make([]string, 0, allocator)
	}
	return platform.serial_ports(allocator)
}

// The name a headless run gives the port it was not told to use. A headless run has no computer's ports to choose from (`serial ports`
// is empty), and a sketch that opens one must run the same on every computer, in a test or when the documentation is made, so it
// is given this one: nothing is opened and the sketch goes on, as `tcp connect` does.
SERIAL_STAND_IN_PORT :: "stand-in port"

// The port a request that named none opens: the first this computer lists (a board plugged in comes first). False when there is
// none. A headless run is given the stand-in port, unless a test has said which ports there are.
serial_default_port :: proc() -> (name: string, ok: bool) {
	if serial_pretend() && !serial_pretend_listing {
		return SERIAL_STAND_IN_PORT, true
	}
	ports := serial_port_names(context.temp_allocator)
	if len(ports) == 0 {
		return "", false
	}
	return ports[0], true
}

// A test knob: while it is set, `serial_port_names` gives these (copied here). `listing` false puts the real list back.
set_serial_ports :: proc(ports: []string, listing := true) {
	allocator := osc_allocator()
	for p in serial_pretend_ports {
		delete(p, allocator)
	}
	delete(serial_pretend_ports, allocator)
	serial_pretend_ports, serial_pretend_listing = nil, listing
	if listing {
		copied := make([]string, len(ports), allocator)
		for p, i in ports {
			copied[i] = strings.clone(p, allocator)
		}
		serial_pretend_ports = copied
	}
}

@(private)
serial_register :: proc(label: string, entry: Serial_Entry) {
	allocator := osc_allocator()
	if serial_entries == nil {
		serial_entries = make(map[string]Serial_Entry, allocator)
	}
	if old, found := serial_entries[label]; found {
		serial_release_entry(old)
		serial_entries[label] = entry
		return
	}
	serial_entries[strings.clone(label, allocator)] = entry
}

@(private)
serial_release_entry :: proc(entry: Serial_Entry) {
	platform.serial_close_port(entry.endpoint)
	delete(entry.port, osc_allocator())
}

@(private)
serial_forget_label :: proc(label: string) {
	for key, _ in serial_entries {
		if key == label {
			// the entry goes first: the key is looked up by what it says, which is not safe to read once it is let go of
			delete_key(&serial_entries, key)
			delete(key, osc_allocator())
			return
		}
	}
}

// Opens a port under a label. `port` is its name, or "" for the first this computer lists; `baud` is its speed in bits a second. A port already
// open under the label to the same place at the same speed is left alone; to another place it is closed and replaced. Nothing waits: whether
// it opened comes as a happening.
serial_open :: proc(label, port: string, baud: f64) -> Serial_Result {
	if len(strings.trim_space(label)) == 0 || len(label) > 64 {
		return .Bad_Name
	}
	if baud < 1 || baud != f64(int(baud)) || baud > 4_000_000 {
		return .Bad_Baud
	}
	name := port
	if name == "" {
		found: bool
		if name, found = serial_default_port(); !found {
			return .No_Port
		}
	}
	if old, found := serial_entries[label]; found && old.port == name && old.baud == int(baud) && !old.closing && (old.endpoint == nil || platform.serial_alive(old.endpoint)) {
		return .Ok
	}
	if _, replacing := serial_entries[label]; !replacing && len(serial_entries) >= SERIAL_MAX_PORTS {
		return .Too_Many
	}
	allocator := osc_allocator()
	entry := Serial_Entry{port = strings.clone(name, allocator), baud = int(baud)}
	if serial_pretend() {
		if serial_asked == nil {
			serial_asked = make([dynamic]Serial_Asked, allocator)
		}
		append(&serial_asked, Serial_Asked{label = strings.clone(label, allocator), port = strings.clone(name, allocator), baud = int(baud)})
	} else {
		entry.endpoint = platform.serial_open_port(name, int(baud), false, allocator)
	}
	serial_register(label, entry)
	return .Ok
}

// Sends bytes to the device on a port. A headless sketch sends nothing and keeps what it sent for `serial_sent_messages`.
serial_send :: proc(label: string, data: []u8) -> Serial_Result {
	entry, found := serial_entries[label]
	if !found {
		return .Unknown_Label
	}
	if len(data) == 0 {
		return .Empty
	}
	if entry.endpoint == nil {
		allocator := osc_allocator()
		if serial_sent == nil {
			serial_sent = make([dynamic]Serial_Sent, allocator)
		}
		copied := make([]u8, len(data), allocator)
		copy(copied, data)
		append(&serial_sent, Serial_Sent{label = strings.clone(label, allocator), data = copied})
		return .Ok
	}
	return .Ok if platform.serial_send_bytes(entry.endpoint, data) else .Not_Sent
}

// Closes a port. It says it is closed, as a happening, and is let go of then.
serial_close :: proc(label: string) -> Serial_Result {
	entry, found := &serial_entries[label]
	if !found {
		return .Unknown_Label
	}
	entry.closing = true
	if entry.endpoint != nil {
		// ending the thread takes up to a read's wait; it is done here so the port is free for the next `serial open`
		platform.serial_close_port(entry.endpoint)
		entry.endpoint = nil
	}
	return .Ok
}

// Whether a port under the label is open or being opened.
serial_is_open :: proc(label: string) -> bool {
	entry, found := serial_entries[label]
	if !found || entry.closing {
		return false
	}
	return entry.endpoint == nil || platform.serial_alive(entry.endpoint)
}

// Gives the sketch something that happened on a port as the device would, for the next frame: for tests.
feed_serial :: proc(kind: platform.Serial_Kind, label, text: string, port := "/dev/ttyACM0") {
	allocator := osc_allocator()
	if serial_fed == nil {
		serial_fed = make([dynamic]Serial_Fed, allocator)
	}
	append(&serial_fed, Serial_Fed{kind = kind, message = Tcp_Message{label = strings.clone(label, allocator), text = strings.clone(text, allocator), from = strings.clone(port, allocator)}})
}

// What a headless sketch has sent, and asked to open, since the last clear, oldest first.
serial_sent_messages :: proc() -> []Serial_Sent {
	return serial_sent[:]
}

serial_asked_for :: proc() -> []Serial_Asked {
	return serial_asked[:]
}

serial_clear_sent :: proc() {
	allocator := osc_allocator()
	for m in serial_sent {
		delete(m.label, allocator)
		delete(m.data, allocator)
	}
	clear(&serial_sent)
	for a in serial_asked {
		delete(a.label, allocator)
		delete(a.port, allocator)
	}
	clear(&serial_asked)
}

@(private)
serial_forget_frame :: proc() {
	allocator := osc_allocator()
	for s in serial_kept {
		delete(s, allocator)
	}
	clear(&serial_kept)
}

@(private)
serial_keep :: proc(s: string) -> string {
	if s == "" {
		return ""
	}
	if serial_kept == nil {
		serial_kept = make([dynamic]string, osc_allocator())
	}
	copied := strings.clone(s, osc_allocator())
	append(&serial_kept, copied)
	return copied
}

@(private)
serial_happening :: proc(kind: platform.Serial_Kind) -> Happening {
	switch kind {
	case .Open:
		return .Serial_Open
	case .Line:
		return .Serial_Line
	case .Close:
		return .Serial_Close
	}
	return .Serial_Line
}

// Turns what happened on the ports and what `feed_serial` gave since the last frame into the frame's happenings. A port that has ended is
// let go of once its last happening is taken. Called by `step`.
@(private)
serial_step :: proc() {
	serial_forget_frame()
	if len(serial_entries) == 0 && len(serial_fed) == 0 {
		return
	}
	allocator := osc_allocator()
	target := midi_target()
	log :: proc(target: ^Win, kind: platform.Serial_Kind, label, text, from: string) {
		if target == nil {
			return
		}
		append(&the.log, Happened{kind = serial_happening(kind), window = target.id, tcp = Tcp_Message{label = serial_keep(label), text = serial_keep(text), from = serial_keep(from)}})
	}
	finished := make([dynamic]string, context.temp_allocator)
	for label, &entry in serial_entries {
		if entry.endpoint == nil {
			if entry.closing {
				append(&finished, label)
				log(target, .Close, label, "the port was closed here", entry.port)
			}
			continue
		}
		// whether it was over is read before what it did is taken, so nothing it did last is lost
		over := !platform.serial_alive(entry.endpoint)
		taken := make([dynamic]platform.Serial_Happened, context.temp_allocator)
		platform.serial_take(entry.endpoint, &taken, context.temp_allocator)
		for h in taken {
			log(target, h.kind, label, h.text, entry.port)
		}
		if over {
			append(&finished, label)
		}
	}
	for label in finished {
		serial_release_entry(serial_entries[label])
		serial_forget_label(label)
	}
	for f in serial_fed {
		log(target, f.kind, f.message.label, f.message.text, f.message.from)
		delete(f.message.label, allocator)
		delete(f.message.text, allocator)
		delete(f.message.from, allocator)
	}
	clear(&serial_fed)
}

// Closes every port and lets go of everything that was kept. Called by `shutdown`.
@(private)
serial_stop :: proc() {
	allocator := osc_allocator()
	for label, entry in serial_entries {
		serial_release_entry(entry)
		delete(label, allocator)
	}
	delete(serial_entries)
	serial_entries = nil
	for f in serial_fed {
		delete(f.message.label, allocator)
		delete(f.message.text, allocator)
		delete(f.message.from, allocator)
	}
	delete(serial_fed)
	serial_fed = nil
	serial_forget_frame()
	delete(serial_kept)
	serial_kept = nil
	serial_clear_sent()
	delete(serial_sent)
	delete(serial_asked)
	serial_sent, serial_asked = nil, nil
}
