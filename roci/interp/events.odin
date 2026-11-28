// SPDX-License-Identifier: 0BSD
//
// The blocks that wait for something: `on` events, `on w receive`, `every`, and the
// messages `send` puts in a window's inbox. Running the top-level statements only
// registers them; the app loop's frame hook runs them in the middle of each
// window's frame, after the frame begins and before its `draw` block, so what they
// draw lands in that frame, in the order it ran.
package interp

import "../"
import oscp "../osc"
import "../lang"
import "../maths"
import "core:mem/virtual"
import "core:strings"

Handler_Kind :: enum u8 {
	Event,   // `on key "a"`, `on mouse down`
	Receive, // `on w receive msg`
	Every,   // `every 2 seconds`
}

Handler :: struct {
	kind:    Handler_Kind,
	window:  roci.Window,
	any:     bool, // an event with no window named: it runs in whichever window it happened in
	event:   string,
	args:    []^lang.IR,
	body:    ^lang.IR_Block,
	message: ^lang.Symbol,
	every:   f64,   // the interval, in seconds or frames
	frames:  bool,
	next:    f64,   // when it runs next: a time, or a frame number
	scene:   int,   // the scene whose block it is, from 1, or 0 for one outside every scene
}

// A message on its way to a window.
Message :: struct {
	to:    roci.Window,
	value: Value,
}

// Notes an `on` or `every` statement so the frame hook can run it.
register_on :: proc(it: ^Interp, k: ^lang.IR_On) {
	h := Handler{body = &k.body, event = k.event, args = k.args, scene = it.registering}
	if k.event == "" {
		h.kind, h.message = .Receive, k.message
	} else if k.message != nil {
		h.message = k.message // `on enter goal balls`: the symbol `visitor` is bound to what came in
	}
	if k.window != nil {
		if w, ok := eval(it, k.window).(roci.Window); ok {
			h.window = w
		}
	} else {
		h.any = true
	}
	if strings.has_prefix(k.event, "mouse") || strings.has_prefix(k.event, "touch") {
		roci.note_mouse_read(h.window if !h.any else 0)
	}
	if strings.has_prefix(k.event, "midi") {
		roci.start_midi()
	}
	if k.event == "udp" {
		udp_register(it, k)
	}
	if k.event == "osc" {
		if problem := roci.start_osc(); problem != .None {
			say_osc_problem(it, problem, roci.DEFAULT_OSC_PORT, k.body.span)
		}
	}
	append(&it.handlers, h)
}

register_every :: proc(it: ^Interp, k: ^lang.IR_Every) {
	n := maths.floor(as_number(eval(it, k.count)))
	if n < 1 {
		return
	}
	frames := k.unit == "frame" || k.unit == "frames"
	h := Handler{kind = .Every, body = &k.body, window = roci.current_window(), every = n, frames = frames, scene = it.registering}
	h.next = n + (f64(roci.frame_count()) if frames else roci.time_now())
	append(&it.handlers, h)
}

// The name `on` uses for something that happened.
@(private)
event_name :: proc(kind: roci.Happening) -> string {
	switch kind {
	case .Key_Down:   return "key"
	case .Mouse_Down: return "mouse down"
	case .Mouse_Up:   return "mouse up"
	case .Touch_Down: return "touch down"
	case .Touch_Up:   return "touch up"
	case .Resize:     return "resize"
	case .Move:       return "move"
	case .Focus:      return "focus"
	case .Restart:    return ""
	case .Midi_Down:  return "midi down"
	case .Midi_Up:    return "midi up"
	case .Midi_Control: return "midi control"
	case .Osc:        return "osc"
	case .Udp:        return "udp"
	case .Tcp_Open:   return "tcp open"
	case .Tcp_Line:   return "tcp"
	case .Tcp_Close:  return "tcp close"
	case .Ws_Open:    return "websocket open"
	case .Ws_Message: return "websocket"
	case .Ws_Close:   return "websocket close"
	case .Serial_Open: return "serial open"
	case .Serial_Line: return "serial"
	case .Serial_Close: return "serial close"
	case .Firmata_Open: return "firmata open"
	case .Pin_Change: return "pin"
	case .Firmata_Close: return "firmata close"
	case .Midi_Bend:  return "midi bend"
	case .Midi_Program: return "midi program"
	case .Midi_Pressure: return "midi pressure"
	case .Midi_Start: return "midi start"
	case .Midi_Stop:  return "midi stop"
	case .Action_Press: return "press"
	case .Action_Release: return "release"
	case .Sensor_Enter: return "zone enter"
	case .Sensor_Leave: return "zone leave"
	}
	return ""
}

// Runs the `on` blocks of window `w` for what happened, in order.
@(private)
run_event_handlers :: proc(p: ^Interp, w: roci.Window, happenings: []roci.Happened) {
	for happening in happenings {
		if happening.window != w {
			continue
		}
		for &h in p.handlers {
			if !takes_part(p, h.scene) {
				continue
			}
			if h.kind != .Event || h.event != event_name(happening.kind) || (!h.any && h.window != w) {
				continue
			}
			if h.message != nil {
				if visitor := zone_visitor(p, h, happening); visitor != nil {
					run_block(p, h.body, h.message, visitor)
				}
				continue
			}
			if len(h.args) > 0 && !event_arg_matches(p, h, happening) {
				continue
			}
			p.finger = happening.finger
			p.midi = happening.midi
			p.osc = happening.osc
			p.packet = happening.udp
			p.received = happening.tcp
			if happening.osc.dropped != "" {
				fail(p, .Osc_Unsupported, h.body.span, osc_dropped_words(happening.osc.dropped), "", "", "on osc [ print osc.args ]")
			}
			run_block(p, h.body)
			p.finger = {}
			p.midi = {}
			p.osc = {}
			p.packet = {}
			p.received = {}
		}
	}
}

// Put into the app loop's wait for the screen: the `on midi` blocks of MIDI read meanwhile run at
// once, before the frame they belong to is built.
early_hook :: proc(w: roci.Window, happenings: []roci.Happened) {
	if p := current; p != nil {
		run_event_handlers(p, w, happenings)
	}
}

// Put into each window's frame by the app loop.
frame_hook :: proc(w: roci.Window) {
	p := current
	if p == nil {
		return
	}
	if roci.frame_count() != p.hook_frame {
		// What was sent last frame arrives now; what arrived last frame is gone.
		p.hook_frame = roci.frame_count()
		old := p.msg_now
		virtual.arena_free_all(&p.msg_arenas[old])
		clear(&p.inbox[old])
		p.msg_now = 1 - old
		free_retired()
		for happening in roci.happened() {
			if happening.kind == .Restart {
				restart(p)
				frame_hook(w)
				return
			}
		}
		if next := poll(p); next != p {
			frame_hook(w)
			return
		}
		run_asks(p)
		run_fetches(p)
		say_save_problems(p)
		say_record_results(p)
		maybe_collect(p)
		step_tweens(p)
		if p.reported < len(p.errors) {
			update_overlay(p)
			report_new_errors(p)
		}
	}
	for &h in p.handlers {
		if h.kind == .Receive && h.window == w && takes_part(p, h.scene) {
			for m in p.inbox[p.msg_now] {
				if m.to == w {
					run_block(p, h.body, h.message, m.value)
				}
			}
		}
	}
	run_event_handlers(p, w, roci.happened())
	for &h in p.handlers {
		if h.kind != .Every || h.window != w || !takes_part(p, h.scene) {
			continue
		}
		now := f64(roci.frame_count()) if h.frames else roci.time_now()
		if now < h.next {
			continue
		}
		h.next = now + h.every if now >= h.next + h.every else h.next + h.every
		run_block(p, h.body)
	}
}

// `on key "space"`: the argument names the key. `on udp 9000`: it is the port the datagram came to.
@(private)
event_arg_matches :: proc(p: ^Interp, h: Handler, happening: roci.Happened) -> bool {
	saved_alloc, saved_frame := p.alloc, p.frame
	p.alloc = context.temp_allocator
	frame := Frame{}
	p.frame = &frame
	if happening.kind == .Udp {
		port := as_number(eval(p, h.args[0]))
		p.alloc, p.frame = saved_alloc, saved_frame
		return int(port) == happening.udp.to
	}
	want := as_text(eval(p, h.args[0]))
	p.alloc, p.frame = saved_alloc, saved_frame
	#partial switch happening.kind {
	case .Tcp_Open, .Tcp_Line, .Tcp_Close, .Ws_Open, .Ws_Message, .Ws_Close, .Serial_Open, .Serial_Line, .Serial_Close, .Firmata_Open, .Firmata_Close:
		return want == happening.tcp.label
	case .Pin_Change:
		if want != happening.tcp.label {
			return false
		}
		if len(h.args) > 1 {
			return pin_event_matches(p, h.args[1], happening)
		}
		return true
	}
	if happening.kind == .Osc {
		return oscp.match(want, happening.osc.address)
	}
	return want == happening.name
}

// `on enter goal balls`: the record that came in, or nil when this is not for the zone or not for something the handler names. The
// zone and the shapes are worked out as the event arrives, so a zone that is another record by then still means the one it names now.
@(private)
zone_visitor :: proc(p: ^Interp, h: Handler, happening: roci.Happened) -> ^Record {
	if len(h.args) != 2 {
		return nil
	}
	saved_alloc, saved_frame := p.alloc, p.frame
	p.alloc = context.temp_allocator
	frame := Frame{}
	p.frame = &frame
	zone, things := eval(p, h.args[0]), eval(p, h.args[1])
	p.alloc, p.frame = saved_alloc, saved_frame
	zone_record := as_record(zone)
	if zone_record == nil {
		return nil
	}
	zone_at, visitor_at := link_of(p, zone_record), -1
	if zone_at < 0 || p.bodies[zone_at].link.body != happening.bodies[0] {
		return nil
	}
	for l, i in p.bodies {
		if l.link.body == happening.bodies[1] {
			visitor_at = i
			break
		}
	}
	if visitor_at < 0 {
		return nil
	}
	visitor := p.bodies[visitor_at].record
	if list := as_list(things); list != nil {
		for item in list.items {
			if as_record(item) == visitor {
				return visitor
			}
		}
		return nil
	}
	return visitor if as_record(things) == visitor else nil
}

// `send w value`: a copy of the value is put in the window's inbox, to arrive next frame.
send_message :: proc(it: ^Interp, to: Value, value: Value) {
	w, ok := to.(roci.Window)
	if !ok {
		return
	}
	next := 1 - it.msg_now
	saved := it.alloc
	it.alloc = virtual.arena_allocator(&it.msg_arenas[next])
	copied := deep_copy(it, value)
	it.alloc = saved
	append(&it.inbox[next], Message{w, copied})
}
