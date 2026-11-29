// SPDX-License-Identifier: 0BSD
//
// The widget verbs of a `ui` block: `label`, `button`, `toggle` and `slider`. Each one adds a
// widget to the window the block runs for and gives back what the person did with it; the
// widgets that hold a value keep it in the window's interface (roci/ui_window.odin), so it is
// still there after a reload.
package interp

import "../"
import "../lang"
import "../maths"
import "../ui"
import "core:fmt"
import "core:strings"

WIDGET_EXAMPLE :: "ui [ a = slider \"width\" 10 200  b = slider \"depth\" 10 200 ]"

@(private)
widget_verb :: proc(it: ^Interp, e: ^lang.IR, call: lang.IR_Call, code: Verb_Code) -> Value {
	text_at := 1 if code == .Image_Button else 0
	text := as_text(eval(it, call.args[text_at])) if len(call.args) > text_at else ""
	roci.ui_salt(site_count(it, e))
	place_widget(it, e, call, text)
	window := roci.current_window()
	before := len(roci.ui_problems(window))
	defer if len(roci.ui_problems(window)) > before {
		fail(it, .Widget_Twice, e.span, text, "", "", WIDGET_EXAMPLE)
	}
	#partial switch code {
	case .Label:
		roci.ui_label(text)
		return nil
	case .Button:
		return roci.ui_button(text)
	case .Toggle:
		return roci.ui_toggle_value(text, as_bool(option_or_nil(it, call.options, "start")))
	case .Slider:
		low, high := as_number(eval(it, call.args[1])), as_number(eval(it, call.args[2]))
		start := low
		if given := option_or_nil(it, call.options, "start"); given != nil {
			start = as_number(given)
		}
		return roci.ui_slider_value(text, low, high, start)
	case .Number:
		low, high := as_number(eval(it, call.args[1])), as_number(eval(it, call.args[2]))
		start := low
		if given := option_or_nil(it, call.options, "start"); given != nil {
			start = as_number(given)
		}
		return roci.ui_number_value(text, low, high, start)
	case .Textbox:
		lines := 1
		if given := option_or_nil(it, call.options, "lines"); given != nil {
			lines = max(int(as_number(given)), 1)
		}
		return strings.clone(roci.ui_textbox_value(text, as_text(option_or_nil(it, call.options, "start")), lines), it.alloc)
	case .Dropdown, .Choice, .List:
		list := as_list(eval(it, call.args[1]))
		items := make([]string, len(list.items) if list != nil else 0, context.temp_allocator)
		for &item, i in items {
			item = as_text(list.items[i])
		}
		start := 0
		wanted := as_text(option_or_nil(it, call.options, "start"))
		for item, i in items {
			if item == wanted && wanted != "" {
				start = i
				break
			}
		}
		how := roci.Ui_Pick.Dropdown
		if code == .Choice {
			how = .Choice
		} else if code == .List {
			how = .List
		}
		index := roci.ui_pick_value(text, items, start, how)
		return strings.clone(items[index], it.alloc) if index < len(items) else ""
	case .Colorpicker:
		start := maths.Colour{255, 255, 255, 255}
		if given, ok := option_or_nil(it, call.options, "start").(maths.Colour); ok {
			start = given
		}
		return maths.Colour(roci.ui_colorpicker_value(text, start))
	case .Knob:
		low, high := as_number(eval(it, call.args[1])), as_number(eval(it, call.args[2]))
		start := low
		if given := option_or_nil(it, call.options, "start"); given != nil {
			start = as_number(given)
		}
		return roci.ui_knob_value(text, low, high, start)
	case .Widget:
		return own_widget_record(it, e, call, text)
	case .Range:
		low, high := as_number(eval(it, call.args[1])), as_number(eval(it, call.args[2]))
		start, given := option_pair(it, call.options, "start")
		if !given {
			start = {low, high}
		}
		return vec2(roci.ui_range_value(text, low, high, start.x, start.y))
	case .Xypad:
		start, given := option_pair(it, call.options, "start")
		if !given {
			start = {0.5, 0.5}
		}
		return vec2(roci.ui_xypad_value(text, start))
	case .Image_Button:
		picture := as_image(eval(it, call.args[0]))
		size, given := option_pair(it, call.options, "size")
		if !given {
			// its own size, down to 64 pixels on the longer side
			own := roci.image_size(picture)
			longest := max(own.x, own.y)
			scale := min(1.0, 64.0 / longest) if longest > 0 else 1.0
			size = {max(own.x * scale, 16), max(own.y * scale, 16)}
		}
		return roci.ui_image_button(text, picture, size)
	case .Progress:
		roci.ui_progress(as_number(eval(it, call.args[0])))
	case .Separator:
		roci.ui_separator()
	case .Controls:
		roci.ui_controls()
	case .Item:
		return roci.ui_item(text)
	case .Tip:
		roci.ui_tip(text)
	}
	return nil
}

// Tells the interface where the widget about to be made goes (`at`) and how wide it is (`width`). A
// widget placed with `at` sits in a window of its own, named by its text and the place of its call in
// the sketch, so two labels that say the same keep apart.
@(private)
place_widget :: proc(it: ^Interp, e: ^lang.IR, call: lang.IR_Call, text: string) {
	at, has_at := option_pair(it, call.options, "at")
	width := as_number(option_or_nil(it, call.options, "width"))
	if !has_at && width <= 0 {
		return
	}
	name := fmt.tprintf("%s@%d", text, e.span.start)
	roci.ui_place(name, has_at, at, width)
}

// How many times this call of the sketch has made a widget since the frame began: 0 the first time
// and more in a loop, so widgets of a loop that say the same keep apart.
@(private)
site_count :: proc(it: ^Interp, e: ^lang.IR) -> int {
	n := it.widget_sites[e.span.start]
	it.widget_sites[e.span.start] = n + 1
	return n
}

TABS_EXAMPLE :: "ui [ tabs [ tab \"one\" [ label \"first\" ] tab \"two\" [ label \"second\" ] ] ]"

// `panel`, `row`, `column`, `tabs`, `tab` and `menu`: each opens a group in the window's interface,
// runs its block when the group is open and closes it again, whatever the block did.
@(private)
container_verb :: proc(it: ^Interp, e: ^lang.IR, call: lang.IR_Call, code: Verb_Code) -> Value {
	text := as_text(eval(it, call.args[0])) if len(call.args) > 1 else ""
	roci.ui_salt(site_count(it, e))
	place_widget(it, e, call, text)
	kind: ui.Container
	#partial switch code {
	case .Panel:  kind = .Panel
	case .Row:    kind = .Row
	case .Column: kind = .Column
	case .Tabs:   kind = .Tabs
	case .Tab:    kind = .Tab
	case .Menu:   kind = .Menu
	}
	opened := roci.ui_begin(kind, text)
	if opened.misplaced {
		fail(it, .Tab_Outside_Tabs, e.span, "", "", "", TABS_EXAMPLE)
	}
	if opened.open && len(call.args) > 0 {
		if block, ok := call.args[len(call.args) - 1].kind.(lang.IR_Block_Value); ok {
			if flow := exec_block(it, block.block); flow != .Normal {
				it.pending = flow
			}
		}
	}
	roci.ui_end(kind, opened)
	return nil
}

// `widget "Volume" at 20 20 size 200 30 as slider from 0 to 100 start 40`: a widget of the sketch's own, as a record of what the person is
// doing to it (the checker's `widget_type`). The area is `size` (0 by 0 gives a pixel, which is no area at all), the role is `as`.
@(private)
own_widget_record :: proc(it: ^Interp, e: ^lang.IR, call: lang.IR_Call, text: string) -> Value {
	size, _ := option_pair(it, call.options, "size")
	role := roci.Ui_Widget_Role.Button
	switch as_text(option_or_nil(it, call.options, "as")) {
	case "toggle": role = .Toggle
	case "slider": role = .Slider
	}
	low, high := 0.0, 100.0
	if given := option_or_nil(it, call.options, "from"); given != nil {
		low = as_number(given)
	}
	if given := option_or_nil(it, call.options, "to"); given != nil {
		high = as_number(given)
	}
	start := low if role == .Slider else 0.0
	if given := option_or_nil(it, call.options, "start"); given != nil {
		start = as_number(given)
	}
	got := roci.ui_widget_value(text, size.x, size.y, role, low, high, start)
	shape := lang.shape_of(it.types, e.type)
	if shape < 0 {
		return nil
	}
	r := new_record(it, shape)
	set :: proc(it: ^Interp, r: ^Record, shape: int, name: string, v: Value) {
		if at := field_index(it, shape, name); at >= 0 {
			r.fields[at] = v
		}
	}
	set(it, r, shape, "hovered", got.hovered)
	set(it, r, shape, "held", got.held)
	set(it, r, shape, "focused", got.focused)
	set(it, r, shape, "pressed", got.pressed)
	set(it, r, shape, "changed", got.changed)
	set(it, r, shape, "on", got.on)
	set(it, r, shape, "across", got.across)
	set(it, r, shape, "down", got.down)
	set(it, r, shape, "value", got.value)
	return r
}
