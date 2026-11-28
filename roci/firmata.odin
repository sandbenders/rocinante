// SPDX-License-Identifier: 0BSD
//
// Firmata, which makes an Arduino's pins a sketch's own: `firmata_connect` opens a board by a label over a serial port (`roci/firmata` is the
// protocol, `platform/serial.odin` the port), `firmata_pin_mode` and `firmata_pin_write` set and drive its pins, `firmata_pin_read` is what a
// pin reads now, and the board's news (it is ready, a pin changed, it is gone) is a happening in the frame (`Firmata_Open`, `Pin_Change`,
// `Firmata_Close`), so the language's `on firmata open`, `on pin` and `on firmata close` run for it. Nothing waits. An Arduino starts again
// whenever its port is opened and is deaf for a second or two, so the connection asks for the board's name now and then until it answers,
// then for its pins; what the sketch asks of pins before that (the usual order, a sketch sets its pins at the top) is kept and done in order
// the moment the board is ready. A headless sketch and a test open nothing: they give the board's bytes with `feed_firmata` and read the
// bytes the sketch wrote with `firmata_sent_bytes`, which is a whole conversation with a board made of byte strings.
package roci

import "core:fmt"
import "core:strconv"
import "core:strings"

import "firmata"
import "platform"

// The most boards a sketch has at once, and how long a board has to answer after its port opens before it is given up on.
FIRMATA_MAX_BOARDS :: 4
FIRMATA_ANSWER_SECONDS :: 15.0

// How often the board is asked for its name while it has not answered, and for its pins once it has.
FIRMATA_ASK_EVERY :: 0.5

// The speed StandardFirmata starts at.
FIRMATA_DEFAULT_BAUD :: 57600

// How many requests are kept for a board that has not answered yet.
FIRMATA_MAX_WAITING :: 512

Firmata_Result :: enum {
	Ok,
	Bad_Name, // a board needs a name
	Bad_Baud, // a speed is a whole number above 0
	No_Port, // no port was named and this computer has none
	Too_Many, // as many boards as a sketch may have are connected
	Unknown_Label, // no board has that name
	Bad_Pin, // a pin is a whole number from 0 to 127, or A0 and so on for an analog input
	Cannot, // the board says the pin cannot do that
	Not_Written, // a pin that is not an output, a PWM pin or a servo cannot be written to
}

// A pin as a sketch names it: its number, or for `A0` and the rest an analog channel.
Pin_Ref :: struct {
	number: int,
	analog: bool,
}

Firmata_Mode :: firmata.Pin_Mode

// What was asked of a pin before the board answered.
@(private)
Firmata_Request :: struct {
	pin:   Pin_Ref,
	write: bool, // false: set the mode
	mode:  firmata.Pin_Mode,
	value: f64,
}

@(private)
Firmata_Stage :: enum {
	Opening, // the port is not open yet (or has not said so)
	Asking_Name, // open: asking the board for its sketch until it answers
	Asking_Pins, // it answered: asking what its pins can do
	Ready,
	Over, // told to close or gone; let go of once its last happening is taken
}

@(private)
Firmata_Entry :: struct {
	endpoint: ^platform.Serial_Endpoint, // nil in a headless sketch
	port:     string,
	baud:     int,
	stage:    Firmata_Stage,
	parser:   firmata.Parser,
	board:    firmata.Board,
	out:      [dynamic]byte, // what is to go to the board
	waiting:  [dynamic]Firmata_Request,
	opened:   f64, // the clock when the port opened
	asked:    f64, // the clock when the board was last asked something
	reason:   string, // why it is over
}

@(private)
Firmata_Fed :: struct {
	label: string,
	data:  []byte,
}

@(private)
Firmata_Sent :: struct {
	label: string,
	data:  []byte,
}

@(thread_local) @(private) firmata_entries: map[string]^Firmata_Entry
@(thread_local) @(private) firmata_fed: [dynamic]Firmata_Fed
@(thread_local) @(private) firmata_sent: [dynamic]Firmata_Sent
@(thread_local) @(private) firmata_asked: [dynamic]Serial_Asked
// The text of the frame's happenings, kept until the next frame's replaces it (a test reads the log after `step`).
@(thread_local) @(private) firmata_kept: [dynamic]string

@(private)
firmata_pretend :: proc() -> bool {
	return the.headless || graphics_refused
}

@(private)
firmata_release :: proc(e: ^Firmata_Entry) {
	allocator := osc_allocator()
	platform.serial_close_port(e.endpoint)
	firmata.parser_destroy(&e.parser)
	firmata.board_destroy(&e.board, allocator)
	delete(e.out)
	delete(e.waiting)
	delete(e.port, allocator)
	delete(e.reason, allocator)
	free(e, allocator)
}

@(private)
firmata_forget_label :: proc(label: string) {
	for key, _ in firmata_entries {
		if key == label {
			delete_key(&firmata_entries, key) // the entry goes first: the key is looked up by what it says, which is not safe to read once let go of
			delete(key, osc_allocator())
			return
		}
	}
}

// Connects to a board under a label. `port` is a port's name, or "" for the first this computer lists; `baud` its speed (StandardFirmata's
// is 57600). The same label to the same port and speed again changes nothing; another port replaces the board. Nothing waits: `Firmata_Open`
// comes when the board has answered and told what its pins can do.
firmata_connect :: proc(label, port: string, baud: f64) -> Firmata_Result {
	if len(strings.trim_space(label)) == 0 || len(label) > 64 {
		return .Bad_Name
	}
	if baud < 1 || baud != f64(int(baud)) || baud > 4_000_000 {
		return .Bad_Baud
	}
	name := port
	if name == "" {
		ports := serial_port_names(context.temp_allocator)
		if len(ports) == 0 {
			return .No_Port
		}
		name = ports[0]
	}
	if old, found := firmata_entries[label]; found && old.port == name && old.baud == int(baud) && old.stage != .Over {
		return .Ok
	}
	if _, replacing := firmata_entries[label]; !replacing && len(firmata_entries) >= FIRMATA_MAX_BOARDS {
		return .Too_Many
	}
	allocator := osc_allocator()
	if firmata_entries == nil {
		firmata_entries = make(map[string]^Firmata_Entry, allocator)
	}
	if old, found := firmata_entries[label]; found {
		firmata_release(old)
		firmata_forget_label(label)
	}
	entry := new(Firmata_Entry, allocator)
	entry.port, entry.baud = strings.clone(name, allocator), int(baud)
	firmata.board_init(&entry.board)
	if firmata_pretend() {
		if firmata_asked == nil {
			firmata_asked = make([dynamic]Serial_Asked, allocator)
		}
		append(&firmata_asked, Serial_Asked{label = strings.clone(label, allocator), port = strings.clone(name, allocator), baud = int(baud)})
		entry.stage, entry.opened, entry.asked = .Asking_Name, the.clock, -FIRMATA_ASK_EVERY // a pretended port is open at once
	} else {
		entry.endpoint = platform.serial_open_port(name, int(baud), true, allocator)
	}
	firmata_entries[strings.clone(label, allocator)] = entry
	return .Ok
}

// Ends the connection to a board; `Firmata_Close` says so once.
firmata_close :: proc(label: string) -> Firmata_Result {
	entry, found := firmata_entries[label]
	if !found {
		return .Unknown_Label
	}
	if entry.stage != .Over {
		entry.stage = .Over
		delete(entry.reason, osc_allocator())
		entry.reason = strings.clone("the board was closed here", osc_allocator())
		if entry.endpoint != nil {
			platform.serial_close_port(entry.endpoint)
			entry.endpoint = nil
		}
	}
	return .Ok
}

// Whether a board is connected and has answered, so its pins are usable.
firmata_is_ready :: proc(label: string) -> bool {
	entry, found := firmata_entries[label]
	return found && entry.stage == .Ready
}

// A pin from what a sketch wrote: a whole number from 0 to 127, or text such as "A0" for an analog input, or "13".
pin_from_number :: proc(n: f64) -> (pin: Pin_Ref, ok: bool) {
	if n < 0 || n >= firmata.MAX_PINS || n != f64(int(n)) {
		return {}, false
	}
	return Pin_Ref{number = int(n)}, true
}

pin_from_text :: proc(text: string) -> (pin: Pin_Ref, ok: bool) {
	t := strings.trim_space(text)
	analog := len(t) > 1 && (t[0] == 'A' || t[0] == 'a')
	digits := t[1:] if analog else t
	n, parsed := strconv.parse_int(digits)
	if !parsed || n < 0 || n >= firmata.MAX_PINS || len(digits) == 0 {
		return {}, false
	}
	if analog && n >= 16 {
		return {}, false
	}
	return Pin_Ref{number = n, analog = analog}, true
}

// The board's pin a reference means, or -1 when it names an analog channel the board does not have (known once it has answered).
@(private)
firmata_pin_index :: proc(e: ^Firmata_Entry, ref: Pin_Ref) -> int {
	if ref.analog {
		return firmata.board_pin_of_channel(&e.board, ref.number)
	}
	return ref.number
}

// Writes what is waiting to go to the board (or, with no port, keeps it for tests).
@(private)
firmata_flush :: proc(label: string, e: ^Firmata_Entry) {
	if len(e.out) == 0 {
		return
	}
	if e.endpoint != nil {
		platform.serial_send_bytes(e.endpoint, e.out[:])
	} else {
		allocator := osc_allocator()
		if firmata_sent == nil {
			firmata_sent = make([dynamic]Firmata_Sent, allocator)
		}
		copied := make([]byte, len(e.out), allocator)
		copy(copied, e.out[:])
		append(&firmata_sent, Firmata_Sent{label = strings.clone(label, allocator), data = copied})
	}
	clear(&e.out)
}

// Sets what a pin does: input, output, pullup, analog, pwm or servo. Before the board has answered it is kept and done then.
firmata_pin_mode :: proc(label: string, pin: Pin_Ref, mode: firmata.Pin_Mode) -> Firmata_Result {
	entry, found := firmata_entries[label]
	if !found || entry.stage == .Over {
		return .Unknown_Label
	}
	if entry.stage != .Ready {
		if len(entry.waiting) < FIRMATA_MAX_WAITING {
			append(&entry.waiting, Firmata_Request{pin = pin, mode = mode})
		}
		return .Ok
	}
	index := firmata_pin_index(entry, pin)
	if index < 0 {
		return .Bad_Pin
	}
	if !firmata.board_set_mode(&entry.board, index, mode, &entry.out) {
		return .Cannot
	}
	firmata_flush(label, entry)
	return .Ok
}

// Drives a pin: high or low for an output (50 and over is high), 0 to 100 for a PWM pin, degrees for a servo.
firmata_pin_write :: proc(label: string, pin: Pin_Ref, value: f64) -> Firmata_Result {
	entry, found := firmata_entries[label]
	if !found || entry.stage == .Over {
		return .Unknown_Label
	}
	if entry.stage != .Ready {
		if len(entry.waiting) < FIRMATA_MAX_WAITING {
			append(&entry.waiting, Firmata_Request{pin = pin, write = true, value = value})
		}
		return .Ok
	}
	index := firmata_pin_index(entry, pin)
	if index < 0 {
		return .Bad_Pin
	}
	if !firmata.board_write(&entry.board, index, value, &entry.out) {
		return .Not_Written
	}
	firmata_flush(label, entry)
	return .Ok
}

// What a pin reads now: 0 or 100 for a digital input, 0 to 100 for an analog one, what was written for an output; 0 for a board that has not
// answered, a pin it does not have or one with no mode set.
firmata_pin_read :: proc(label: string, pin: Pin_Ref) -> f64 {
	entry, found := firmata_entries[label]
	if !found || entry.stage != .Ready {
		return 0
	}
	index := firmata_pin_index(entry, pin)
	return firmata.board_reading(&entry.board, index) if index >= 0 else 0
}

// Gives a headless sketch the bytes a board would send, in the next frame: for tests.
feed_firmata :: proc(label: string, data: []byte) {
	allocator := osc_allocator()
	if firmata_fed == nil {
		firmata_fed = make([dynamic]Firmata_Fed, allocator)
	}
	copied := make([]byte, len(data), allocator)
	copy(copied, data)
	append(&firmata_fed, Firmata_Fed{label = strings.clone(label, allocator), data = copied})
}

// What a headless sketch has written to boards since the last clear, oldest first, one run of bytes for each time it wrote.
firmata_sent_bytes :: proc() -> []Firmata_Sent {
	return firmata_sent[:]
}

firmata_asked_for :: proc() -> []Serial_Asked {
	return firmata_asked[:]
}

firmata_clear_sent :: proc() {
	allocator := osc_allocator()
	for m in firmata_sent {
		delete(m.label, allocator)
		delete(m.data, allocator)
	}
	clear(&firmata_sent)
	for a in firmata_asked {
		delete(a.label, allocator)
		delete(a.port, allocator)
	}
	clear(&firmata_asked)
}

@(private)
firmata_forget_frame :: proc() {
	allocator := osc_allocator()
	for s in firmata_kept {
		delete(s, allocator)
	}
	clear(&firmata_kept)
}

@(private)
firmata_keep :: proc(s: string) -> string {
	if s == "" {
		return ""
	}
	if firmata_kept == nil {
		firmata_kept = make([dynamic]string, osc_allocator())
	}
	copied := strings.clone(s, osc_allocator())
	append(&firmata_kept, copied)
	return copied
}

// The board has answered: sets up the pins the sketch asked for, in the order it asked, and says it is ready.
@(private)
firmata_became_ready :: proc(label: string, e: ^Firmata_Entry) {
	e.stage = .Ready
	for r in e.waiting {
		index := firmata_pin_index(e, r.pin)
		if index < 0 {
			continue
		}
		if r.write {
			firmata.board_write(&e.board, index, r.value, &e.out)
		} else {
			firmata.board_set_mode(&e.board, index, r.mode, &e.out)
		}
	}
	clear(&e.waiting)
	firmata_flush(label, e)
}

// Takes in what the board sent, and gives the pins that changed.
@(private)
firmata_take_in :: proc(label: string, e: ^Firmata_Entry, data: []byte, changed: ^[dynamic]int) {
	messages := make([dynamic]firmata.Message, context.temp_allocator)
	firmata.parse(&e.parser, data, &messages, context.temp_allocator)
	for m in messages {
		firmata.board_apply(&e.board, m, changed, osc_allocator())
	}
}

@(private)
firmata_pin_name :: proc(e: ^Firmata_Entry, pin: int) -> string {
	if channel := e.board.pins[pin].channel; channel != firmata.NO_CHANNEL && e.board.pins[pin].mode == .Analog {
		return strings.concatenate({"A", fmt_int(int(channel))}, context.temp_allocator)
	}
	return fmt_int(pin)
}

@(private)
fmt_int :: proc(n: int) -> string {
	return fmt.tprint(n)
}

// Turns what boards did since the last frame (and what `feed_firmata` gave) into the frame's happenings, asks the boards that are waking
// what they need to be asked, and lets go of the boards that ended once their last happening is taken. Called by `step`.
@(private)
firmata_step :: proc() {
	firmata_forget_frame()
	if len(firmata_entries) == 0 && len(firmata_fed) == 0 {
		return
	}
	allocator := osc_allocator()
	target := midi_target()
	log :: proc(target: ^Win, kind: Happening, label, text, from: string, pin: int) {
		if target == nil {
			return
		}
		append(&the.log, Happened{kind = kind, window = target.id, tcp = Tcp_Message{label = firmata_keep(label), text = firmata_keep(text), from = firmata_keep(from), client = pin}})
	}
	finished := make([dynamic]string, context.temp_allocator)
	for label, e in firmata_entries {
		changed := make([dynamic]int, context.temp_allocator)
		if e.endpoint != nil {
			taken := make([dynamic]platform.Serial_Happened, context.temp_allocator)
			platform.serial_take(e.endpoint, &taken, context.temp_allocator)
			for h in taken {
				switch h.kind {
				case .Open:
					e.stage, e.opened, e.asked = .Asking_Name, the.clock, -FIRMATA_ASK_EVERY
				case .Line:
					firmata_take_in(label, e, transmute([]byte)h.text, &changed)
				case .Close:
					if e.stage != .Over {
						e.stage = .Over
						delete(e.reason, allocator)
						e.reason = strings.clone(h.text, allocator)
					}
				}
			}
		}
		for f in firmata_fed {
			if f.label == label {
				firmata_take_in(label, e, f.data, &changed)
			}
		}
		// the board is asked for what it has not said: its name (again and again, it may be starting), then its pins
		if e.stage == .Asking_Name || e.stage == .Asking_Pins {
			if e.board.have_firmware && e.stage == .Asking_Name {
				e.stage, e.asked = .Asking_Pins, -FIRMATA_ASK_EVERY
			}
			if the.clock - e.asked >= FIRMATA_ASK_EVERY {
				e.asked = the.clock
				if e.stage == .Asking_Name {
					firmata.encode_query_firmware(&e.out)
				} else {
					firmata.encode_query_capabilities(&e.out)
					firmata.encode_query_analog_mapping(&e.out)
				}
			}
			if firmata.board_ready(&e.board) {
				firmata_became_ready(label, e)
				log(target, .Firmata_Open, label, "", e.port, 0)
			} else if the.clock - e.opened > FIRMATA_ANSWER_SECONDS {
				if e.endpoint != nil {
					platform.serial_close_port(e.endpoint)
					e.endpoint = nil
				}
				e.stage = .Over
				delete(e.reason, allocator)
				e.reason = strings.clone("the board did not answer: it needs StandardFirmata loaded, at this speed", allocator)
			}
		}
		if e.stage == .Ready || e.stage == .Asking_Name || e.stage == .Asking_Pins {
			firmata_flush(label, e)
		}
		for pin in changed {
			if e.stage == .Ready {
				log(target, .Pin_Change, label, fmt_number(firmata.board_reading(&e.board, pin)), firmata_pin_name(e, pin), pin)
			}
		}
		if e.stage == .Over {
			log(target, .Firmata_Close, label, e.reason, e.port, 0)
			append(&finished, label)
		}
	}
	for label in finished {
		firmata_release(firmata_entries[label])
		firmata_forget_label(label)
	}
	for f in firmata_fed {
		delete(f.label, allocator)
		delete(f.data, allocator)
	}
	clear(&firmata_fed)
}

@(private)
fmt_number :: proc(v: f64) -> string {
	return fmt.tprintf("%.1f", v)
}

// Ends every board and lets go of everything that was kept. Called by `shutdown`.
@(private)
firmata_stop :: proc() {
	allocator := osc_allocator()
	for label, e in firmata_entries {
		firmata_release(e)
		delete(label, allocator)
	}
	delete(firmata_entries)
	firmata_entries = nil
	for f in firmata_fed {
		delete(f.label, allocator)
		delete(f.data, allocator)
	}
	delete(firmata_fed)
	firmata_fed = nil
	firmata_forget_frame()
	delete(firmata_kept)
	firmata_kept = nil
	firmata_clear_sent()
	delete(firmata_sent)
	delete(firmata_asked)
	firmata_sent, firmata_asked = nil, nil
}
