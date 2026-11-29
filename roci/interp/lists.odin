// SPDX-License-Identifier: 0BSD
//
// The verbs only the language has: `add remove count item print copy`, the list
// verbs `keep skip collect combine find sort` (whose blocks hold one expression,
// with `it` and `result`), and `send`.
package interp

import "../"
import "../lang"
import "../maths"
import "core:fmt"
import "core:slice"
import "core:strings"
import "core:unicode/utf8"

// The one expression inside the `[ ]` of a list verb.
@(private)
block_expr :: proc(ir: ^lang.IR) -> ^lang.IR {
	if ir == nil {
		return nil
	}
	if block, ok := ir.kind.(lang.IR_Block_Value); ok && len(block.block.stmts) == 1 {
		if stmt, is_expr := block.block.stmts[0].kind.(lang.IR_Expr_Stmt); is_expr {
			return stmt.expr
		}
	}
	return nil
}

// What the block gives for one item (and, for `combine`, the running value).
@(private)
run_item :: proc(it: ^Interp, expr: ^lang.IR, item: Value, running: Value = nil, has_running := false) -> Value {
	append(&it.items, item)
	if has_running {
		append(&it.results, running)
	}
	value := eval(it, expr)
	if has_running {
		pop(&it.results)
	}
	pop(&it.items)
	return value
}

// Is it the very same list or record, not only equal to it?
@(private)
same :: proc(a, b: Value) -> bool {
	#partial switch x in a {
	case ^List:
		y, ok := b.(^List)
		return ok && x == y
	case ^Record:
		y, ok := b.(^Record)
		return ok && x == y
	case ^Table:
		y, ok := b.(^Table)
		return ok && x == y
	}
	return false
}

@(private)
call_language :: proc(it: ^Interp, e: ^lang.IR, call: lang.IR_Call) -> Value {
	code := verb_code(call.verb)
	#partial switch code {
	case .Touching, .Contact, .Hits, .Inside, .Cast:
		return collision_verb(it, e, call, code)
	case .Numbers:
		return numbers_list(it, e, call)
	case .Lines:
		return lines_of(it, as_text(eval(it, call.args[0])))
	case .Files:
		return files_in(it, as_text(option_or_nil(it, call.options, "in")))
	case .Fetch, .Fetch_Picture, .Post:
		fetch_verb(it, call, code)
	case .Ask_File, .Ask_Folder, .Ask_Save:
		ask_verb(it, call, code)
	case .Read:
		return read_text(it, as_text(eval(it, call.args[0])), e.span)
	case .Open:
		open_verb(it, as_text(eval(it, call.args[0])), e.span)
	case .Copy_To_Clipboard:
		roci.set_clipboard(as_text(eval(it, call.args[0])))
	case .Save:
		in_sketch := false
		if place, found := option_value(it, call.options, "in"); found {
			in_sketch = as_text(place) == "sketch"
		}
		if call.shape == 1 {
			value := eval(it, call.args[0])
			if picture, is_picture := value.(roci.Image); is_picture {
				save_image_file(it, e, roci.movie_frame(picture), as_text(eval(it, call.args[1])), in_sketch)
			} else {
				save_data(it, e, value, as_text(eval(it, call.args[1])), in_sketch)
			}
		} else {
			save_picture(it, e, as_text(eval(it, call.args[0])), in_sketch)
		}
	case .Record:
		if call.shape == 1 {
			record_sound_start(it, e, as_sound(eval(it, call.args[0])), as_text(eval(it, call.args[1])))
		} else {
			record_start(it, e, as_text(eval(it, call.args[0])))
		}
	case .No_Record:
		if call.shape == 1 {
			roci.no_record_sound(as_sound(eval(it, call.args[0])))
		} else {
			roci.no_record()
		}
	case .Effect:
		if call.shape == 1 {
			sound_effect_verb(it, e, call)
		} else {
			effect_verb(it, e, call)
		}
	case .No_Effect:
		roci.no_sound_effect(as_sound(eval(it, call.args[0])), as_text(eval(it, call.args[1])))
	case .Osc_Send:
		osc_send_verb(it, e, call)
	case .Udp_Send:
		udp_send_verb(it, e, call)
	case .Tcp_Connect, .Tcp_Listen, .Tcp_Send, .Tcp_Close:
		tcp_verb(it, e, call, code)
	case .Serial_Open, .Serial_Send, .Serial_Close:
		serial_verb(it, e, call, code)
	case .Serial_Ports:
		return serial_ports_verb(it)
	case .Firmata_Connect, .Firmata_Close:
		firmata_verb(it, e, call, code)
	case .Pin:
		return pin_verb(it, e, call)
	case .Websocket_Connect, .Websocket_Send, .Websocket_Close:
		websocket_verb(it, e, call, code)
	case .Rumble:
		seconds, pad := 0.5, 1.0
		if v, ok := option_value(it, call.options, "for"); ok {
			seconds = as_number(v)
		}
		if v, ok := option_value(it, call.options, "player"); ok {
			pad = as_number(v)
		}
		roci.rumble(as_number(eval(it, call.args[0])), seconds, int(pad))
	case .Midi_Note, .Midi_Release, .Midi_Set, .Midi_Bend, .Midi_Program, .Midi_To, .Midi_Clock, .Midi_Stop:
		midi_out_verb(it, e, call, code)
	case .Midi_Outputs:
		return midi_outputs_verb(it)
	case .Webcam_Pick:
		webcam_pick_verb(it, call)
	case .Webcam_Cameras:
		return webcam_cameras_verb(it)
	case .Shade:
		shade_verb(it, e, call)
	case .Outline:
		return outline_verb(it, call)
	case .Ray:
		return ray_verb(it, e, call)
	case .Triangles:
		return triangles_verb(it, e, call)
	case .Svg:
		svg_verb(it, e, call)
	case .Mesh:
		mesh_verb(it, e, call)
	case .Polygon:
		polygon_verb(it, call)
	case .Clip_Polygon:
		roci.clip_polygons(polygon_contours(it, call))
	case .Pixel, .Pixels, .Picture, .Crop, .Resize, .Flip, .Filter, .Mask:
		return picture_verb(it, e, call, code)
	case .Label, .Button, .Toggle, .Slider, .Number, .Textbox, .Dropdown, .Choice, .Progress, .Separator, .Controls, .Tip, .List, .Colorpicker, .Knob, .Widget, .Range, .Xypad, .Image_Button:
		return widget_verb(it, e, call, code)
	case .Forget_Ui:
		roci.ui_forget()
	case .Remember, .Recall, .Forget:
		return memory_verb(it, e, call, code)
	case .Go, .Visit, .Return:
		scene_verb(it, e, call, code)
	case .Ui_Hide:
		roci.ui_hide()
	case .Ui_Show:
		roci.ui_show()
	case .Ui_Key:
		name := as_text(eval(it, call.args[0]))
		if !roci.ui_key(name) {
			fail(it, .Key_Unknown, e.span, name, "", "", "ui key \"f1\"")
		}
	case .Ui_Theme:
		// the word was checked against its list when the sketch was read
		switch as_text(eval(it, call.args[0])) {
		case "dark":   roci.ui_theme(.Dark)
		case "light":  roci.ui_theme(.Light)
		case "system": roci.ui_theme(.System)
		}
	case .Simulate:
		body_verb(it, e, call, false)
	case .Fixed:
		body_verb(it, e, call, true)
	case .No_Simulate:
		body_release(it, call)
	case .Gravity:
		roci.physics_gravity(as_pair(eval(it, call.args[0])))
	case .Kick:
		body_kick(it, call)
	case .Link:
		body_link(it, e, call)
	case .No_Link:
		body_unlink(it, call)
	case .Ui_Accent:
		roci.ui_accent(as_colour(eval(it, call.args[0])))
	case .Ui_Size:
		roci.ui_text_size(as_number(eval(it, call.args[0])))
	case .Ui_Font:
		name := as_text(eval(it, call.args[0]))
		if !ensure_font(it, name, e.span) || !roci.ui_font(name) {
			fail(it, .Font_Missing, e.span, name, "", "", "ui font \"Inter\"")
		}
	case .Panel, .Row, .Column, .Tabs, .Tab, .Menu:
		return container_verb(it, e, call, code)
	case .Add:
		item := eval(it, call.args[0])
		list := as_list(option_or_nil(it, call.options, "to"))
		if list != nil {
			append(&list.items, promote(it, item) if list.long && it.alloc != it.long else item)
			list.stamp = next_write(it)
		}
	case .Remove:
		item := eval(it, call.args[0])
		from := option_or_nil(it, call.options, "from")
		if t := as_table(from); t != nil {
			table_remove(it, t, as_text(item))
			return nil
		}
		list := as_list(from)
		if list != nil {
			// The very item first, then one that is equal to it.
			for x, i in list.items {
				if same(x, item) {
					ordered_remove(&list.items, i)
					list.stamp = next_write(it)
					return nil
				}
			}
			for x, i in list.items {
				if equal(x, item) {
					ordered_remove(&list.items, i)
					list.stamp = next_write(it)
					return nil
				}
			}
		}
	case .Load:
		if is_data_load(call) {
			return load_data(it, as_text(eval(it, call.args[0])), e.type, e.span, as_text(option_or_nil(it, call.options, "sheet")))
		}
		if e.type == lang.T_SOUND {
			buffer: Maybe(f64)
			if v, ok := option_value(it, call.options, "buffer"); ok {
				buffer = as_number(v)
			}
			return load_sound(it, as_text(eval(it, call.args[0])), e.span, buffer)
		}
		return load_picture(it, as_text(eval(it, call.args[0])), e.span)
	case .Count:
		v := eval(it, call.args[0])
		if l := as_list(v); l != nil {
			return f64(len(l.items))
		}
		if t := as_table(v); t != nil {
			return f64(len(t.keys))
		}
		if s, ok := v.(string); ok {
			return f64(utf8.rune_count_in_string(s))
		}
		return 0.0
	case .Item:
		if call.shape == 1 {
			return widget_verb(it, e, call, code)
		}
		return item_of(it, e, call)
	case .Print:
		// On the console the line is written and forgotten (as text, or as a line of JSON
		// for a tool); kept only for tests and headless runs that read it back, since a
		// sketch printing every frame would fill memory.
		if it.print_json || it.echo {
			// Worked out first and written after, so that nothing the write itself does to the
			// frame's memory can reach the text.
			line := format(it, eval(it, call.args[0]), context.temp_allocator)
			if it.print_json {
				line = print_json_line(line)
			}
			fmt.println(line)
		} else {
			// format hands a text back as it is, and a text made in the frame lives in the frame's memory,
			// so the line is copied into the program's own before it is kept
			append(&it.printed, strings.clone(format(it, eval(it, call.args[0]), it.program_memory), it.program_memory))
		}
	case .Copy:
		return deep_copy(it, eval(it, call.args[0]))
	case .Keep, .Skip:
		list := as_list(eval(it, call.args[0]))
		expr := block_expr(call.args[1])
		out := new_list(it)
		if list != nil {
			for item in list.items {
				passes := as_bool(run_item(it, expr, item))
				if passes == (code == .Keep) {
					append(&out.items, item)
				}
			}
		}
		return out
	case .Find:
		list := as_list(eval(it, call.args[0]))
		expr := block_expr(call.args[1])
		if list != nil {
			for item in list.items {
				if as_bool(run_item(it, expr, item)) {
					return item
				}
			}
		}
		return nil
	case .Collect:
		list := as_list(eval(it, call.args[0]))
		expr := block_expr(call.args[1])
		out := new_list(it)
		if list != nil {
			for item in list.items {
				append(&out.items, run_item(it, expr, item))
			}
		}
		return out
	case .Combine:
		list := as_list(eval(it, call.args[0]))
		result, _ := option_value(it, call.options, "from", 0)
		expr := block_expr(option_ir(call.options, "from", 1))
		if list != nil {
			for item in list.items {
				result = run_item(it, expr, item, result, true)
			}
		}
		return result
	case .Sort:
		return sort_list(it, call)
	case .Shuffle:
		// A new list, mixed by the sketch's own random numbers (so a seed repeats it).
		out := new_list(it)
		if list := as_list(eval(it, call.args[0])); list != nil {
			append(&out.items, ..list.items[:])
			for i := len(out.items) - 1; i > 0; i -= 1 {
				j := min(int(roci.random(f64(i + 1))), i)
				out.items[i], out.items[j] = out.items[j], out.items[i]
			}
		}
		return out
	case .Reverse:
		out := new_list(it)
		if list := as_list(eval(it, call.args[0])); list != nil {
			for i := len(list.items) - 1; i >= 0; i -= 1 {
				append(&out.items, list.items[i])
			}
		}
		return out
	case .Join:
		return joined(it, as_list(eval(it, call.args[0])), as_list(eval(it, call.args[1])))
	case .Items:
		out := new_list(it)
		first := as_number(eval(it, call.args[0]))
		last := as_number(option_or_nil(it, call.options, "to"))
		if list := as_list(option_or_nil(it, call.options, "of")); list != nil {
			from, to := item_range(first, last, len(list.items))
			for i in from ..< to {
				append(&out.items, list.items[i])
			}
		}
		return out
	case .Send:
		send_message(it, eval(it, call.args[0]), eval(it, call.args[1]))
	case .Set:
		target := eval(it, call.args[0])
		if call.shape == 2 {
			set_movie(it, target, call.options)
		} else if call.shape == 1 {
			set_sound(it, target, call.options)
		} else {
			set_window(it, target, call.options)
		}
	case .Bind:
		action := as_text(eval(it, call.args[0]))
		input, _ := option_value(it, call.options, "to")
		written := as_text(input)
		if roci.bind(action, written) == .Unknown_Input {
			near := roci.nearest_inputs(written)
			words := strings.join(near, ", ", context.temp_allocator)
			fix := fmt.tprintf("bind %q to %q", action, near[0]) if len(near) > 0 else "bind \"jump\" to \"pad bottom\""
			fail(it, .Input_Unknown, e.span, written, fmt.tprintf("The nearest are %s.", words) if len(near) > 0 else "", "", fix)
		}
	case .Direction:
		return vec2(roci.action_direction(as_text(eval(it, call.args[0]))))
	case .Held:
		// A name `bind` made is an action. "mouse right" is a button held down in this window, anything else a key.
		name := as_text(eval(it, call.args[0]))
		if roci.action_known(name) {
			return roci.action_held(name)
		}
		if strings.has_prefix(name, "mouse ") {
			button, known := roci.mouse_button_by_name(name[len("mouse "):])
			return known && roci.mouse_down(button)
		}
		return roci.key_down(name)
	case .Tween:
		start_tween(it, call)
	case .Table:
		return new_table(it)
	case .Put:
		if call.shape == 1 {
			put_in_list(it, e, call)
			break
		}
		if t := as_table(eval(it, call.args[0])); t != nil {
			table_put(it, t, as_text(eval(it, call.args[1])), eval(it, call.args[2]))
		}
	case .Get:
		t := as_table(eval(it, call.args[0]))
		if v, found := table_get(t, as_text(eval(it, call.args[1]))); found {
			return v
		}
		return zero_value(it, e.type, 0)
	case .Keys:
		out := new_list(it)
		if t := as_table(eval(it, call.args[0])); t != nil {
			for name in t.keys {
				append(&out.items, name)
			}
		}
		return out
	}
	return nil
}

@(private)
option_or_nil :: proc(it: ^Interp, options: []lang.IR_Option, word: string) -> Value {
	v, _ := option_value(it, options, word)
	return v
}

// `item 2 of scores`, counting from 1. An item that is not there is an empty value
// and a runtime error that shows the line with a check in front.
@(private)
item_of :: proc(it: ^Interp, e: ^lang.IR, call: lang.IR_Call) -> Value {
	index := as_number(eval(it, call.args[0]))
	list_ir := option_ir(call.options, "of")
	list := as_list(eval(it, list_ir))
	at := int(maths.floor(index))
	if list != nil && at >= 1 && at <= len(list.items) {
		return list.items[at - 1]
	}
	if said_already(it, .Index_Out_Of_Range, e.span) {
		return zero_value(it, e.type, 0)
	}
	count := 0 if list == nil else len(list.items)
	has := "no items" if count == 0 else fmt.tprintf("%d item%s", count, "" if count == 1 else "s")
	name := lang.span_text(it.src, list_ir.span) if list_ir != nil else "the list"
	line := strings.trim_space(lang.line_text(it.src, lang.position_of(it.src, e.span.start).line))
	fail(it, .Index_Out_Of_Range, e.span, name, has, format_number(index), strings.concatenate({"if count ", name, " >= ", format_number(max(maths.floor(index), 1)), " [ ", line, " ]"}, context.temp_allocator))
	return zero_value(it, e.type, 0)
}

Sort_Entry :: struct {
	key:  Value,
	item: Value,
}

// A new list, in the order of what the block gives for each item (numbers, or
// text), keeping the order of items that tie.
@(private)
sort_list :: proc(it: ^Interp, call: lang.IR_Call) -> Value {
	list := as_list(eval(it, call.args[0]))
	expr := block_expr(option_ir(call.options, "by"))
	out := new_list(it)
	if list == nil {
		return out
	}
	entries := make([]Sort_Entry, len(list.items), context.temp_allocator)
	for item, i in list.items {
		entries[i] = Sort_Entry{key = run_item(it, expr, item), item = item}
	}
	slice.stable_sort_by(entries, proc(a, b: Sort_Entry) -> bool {
		if x, ok := a.key.(string); ok {
			y, _ := b.key.(string)
			return x < y
		}
		return as_number(a.key) < as_number(b.key)
	})
	for entry in entries {
		append(&out.items, entry.item)
	}
	return out
}

// A printed line as a line of JSON, which a tool tells from a message by its "event".
print_json_line :: proc(text: string) -> string {
	return fmt.tprintf(`{{"event":"print","text":"%s"}}`, lang.json_escape(text))
}

// `put scores 3 100`: the third item of a list gets a new value. An item that is not there is the
// error `item` gives, with a check in front of the line.
@(private)
put_in_list :: proc(it: ^Interp, e: ^lang.IR, call: lang.IR_Call) {
	list := as_list(eval(it, call.args[0]))
	index := as_number(eval(it, call.args[1]))
	value := eval(it, call.args[2])
	at := int(maths.floor(index))
	if list != nil && at >= 1 && at <= len(list.items) {
		list.items[at - 1] = value
		return
	}
	if said_already(it, .Index_Out_Of_Range, e.span) {
		return
	}
	count := 0 if list == nil else len(list.items)
	has := "no items" if count == 0 else fmt.tprintf("%d item%s", count, "" if count == 1 else "s")
	name := lang.span_text(it.src, call.args[0].span)
	line := strings.trim_space(lang.line_text(it.src, lang.position_of(it.src, e.span.start).line))
	fail(it, .Index_Out_Of_Range, e.span, name, has, format_number(index), strings.concatenate({"if count ", name, " >= ", format_number(max(maths.floor(index), 1)), " [ ", line, " ]"}, context.temp_allocator))
}

// A new list of the items of the first and then those of the second; a list that is not there is empty.
@(private)
joined :: proc(it: ^Interp, a, b: ^List) -> ^List {
	out := new_list(it)
	if a != nil {
		append(&out.items, ..a.items[:])
	}
	if b != nil {
		append(&out.items, ..b.items[:])
	}
	return out
}

// Where `items first to last of a list of n` starts and stops, as a range of places counted from 0: both ends
// are counted from 1 and included, one outside the list is the nearest end, and numbers that are not numbers
// or an end before the start give nothing.
@(private)
item_range :: proc(first, last: f64, n: int) -> (from, to: int) {
	if first != first || last != last || n == 0 {
		return 0, 0
	}
	lo := max(first, 1)
	hi := min(last, f64(n))
	if lo > hi {
		return 0, 0
	}
	return int(lo) - 1, int(hi)
}
