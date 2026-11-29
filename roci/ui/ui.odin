// SPDX-License-Identifier: 0BSD
//
// The user interface of one window: a Dear ImGui context, the widgets rocinante offers
// as procedures, and a record of every widget a frame made (its role, label, value and
// place) for screen readers and tests. No sketch language here, and no window: a frame is
// built from the size, the density and the input events it is given, so everything but
// the drawing at the end runs headless. One window, one `State`; Dear ImGui keeps a
// current context of its own, so every procedure here makes its own current first.
package ui

import "core:os"
import "core:strings"
import "core:slice"

import imgui "../../vendor/imgui"
import sdl "vendor:sdl3"

import "core:sync"

import "../gfx"

Theme :: enum {
	Dark,
	Light,
}

Role :: enum {
	Label,
	Button,
	Toggle,
	Slider,
	Panel,
	Number,
	Textbox,
	Dropdown,
	Choice,
	Progress,
	Tab,
	Menu,
	Item,
	List,
	Colorpicker,
	Knob,
	Range,
	Xypad,
	Image_Button,
}

Rect :: struct {
	min, max: [2]f32, // logical pixels, from the window's top left
}

// What a widget was, for a screen reader or a test.
Record :: struct {
	role:     Role,
	label:    string, // owned by the state
	value:    f32,    // a slider's number, a toggle's 0 or 1
	text:     string, // a slider's number as shown, a text box's text, the item a dropdown shows; owned by the state
	tip:      string, // what `tip` says about it; owned by the state
	rect:     Rect,
	id:       u32,
	focused:  bool,
	hovered:  bool,
	active:   bool,   // held down
	changed:  bool,   // this frame
	// what a screen reader is told that Dear ImGui does not keep
	low:      f32,    // a slider's, number's or knob's range
	high:     f32,
	step:     f32,    // how far one increment moves it
	lines:    int,    // a text box's lines
	items:    []string, // a drop-down's, radio group's or list's items (owned); `value` is the chosen one's place
	focus_item: int,    // which of those items has keyboard focus, counting from 1; 0 when none (a range's handle, a pad's axis)
	second:   f32,      // a range's high end, a pad's place down
	open:     bool,     // a drop-down's list is open
	path:     []string, // the panels, tabs and menus it is inside, outermost first (owned)
}

State :: struct {
	inset: [2]f32, // how far the screen is covered at the left and the top (a notch, rounded corners), in logical pixels: the panel keeps clear of it
	ctx:            ^imgui.Context,
	theme:          Theme,
	size:           [2]f32,
	density:        f32,
	in_frame:       bool,
	drawn:          bool, // the last finished frame has something to draw
	problems:       [dynamic]string, // said once each, for the sketch's writer
	records:        [dynamic]Record, // the frame being built
	finished:       [dynamic]Record, // the last frame built
	seen:           map[u32]bool,    // identities used this frame
	kinds:          map[string]Kept_Kind, // what each kept value is, for ui.toml (keyed like the kept maps)
	names:          map[string]string,    // the item a drop-down, radio group or list had chosen, by its text
	loaded:         map[string]Stored,    // what ui.toml said, taken as a widget is first made
	kept_vec:       map[string][4]f32, // what the colour, range and pad widgets hold, by their text
	kept_text:      map[string][]u8, // the text boxes' text, by their text: a zero-ended buffer of TEXT_BYTES
	path:           [dynamic]string, // the panels, tabs and menus the widgets being made are inside
	salt:           int,             // which time this call in the sketch has been made this frame (a loop), 0 for the first
	in_row:         bool,            // widgets go side by side
	row_first:      bool,            // the next widget is the first of its row
	bar_depth:      int,             // tab bars open
	bar_count:      int,             // tab bars made this frame
	hidden:         bool,            // the widgets are made but not drawn, and take no input
	toggle_key:     sdl.Scancode,    // the key that hides and shows them
	focus_first:    bool,            // the first widget made next takes keyboard focus (after showing)
	fallbacks_added: bool,           // the system's fonts for other scripts have been added to the atlas
	target_scale:   f32,             // when above 0: device pixels to a logical pixel of the picture being made, whatever the density was
	kept:           map[string]f64,  // what the widgets that keep a value hold, by their text (a check box is 0 or 1)
	panel_open:     bool,
	panel_visible:  bool,
	panel_count:    int,
	// where the next widget goes and how wide it is, when the sketch said (`at`, `width`)
	has_at:         bool,
	next_at:        [2]f32,
	next_name:      string,          // what names the floating window of a widget placed with `at`
	next_width:     f32,
	next_clear:     bool,            // the floating window the next widget gets has no background: a widget the sketch draws itself shows the sketch's own look
	width:          f32,             // the width asked for the widget being made, 0 for its own
	queue_lock:     sync.Mutex,      // guards `queue`, which a screen reader's thread may add to
	queue:          [dynamic]Pending, // actions waiting for the next frame
	actions:        [dynamic]Pending, // the frame's actions, taken by the widgets they name
	// arrow keys pressed while a widget with a value has focus move the value, not the focus:
	// counted here as they come (x to the right, y up), and handed to the frame as it begins
	arrows_pending: [2]int,
	arrows:         [2]int,          // the frame's, read by the focused widget
	arrows_kept:    [4]bool,         // arrow keys whose press was kept from navigation, so their release is too
	claimed:        u32,             // the number box whose step was clicked, which holds the focus until something else has it
	pad_id:         u32,             // the pad that last had focus, and which of its axes the arrows last moved (1 across, 2 down)
	pad_axis:       int,
	floats:         [dynamic]bool,   // the floating windows open, innermost last: true for a lone widget's
	float_count:    int,             // floating windows made this frame for something with no text
	// the SDL_GPU renderer backend, made when something is first drawn
	device:         ^sdl.GPUDevice,
	format:         sdl.GPUTextureFormat,
	backend_ready:  bool,
	themed:         bool, // the colors have been set for `theme`
	accent:         [3]f32, // the color `ui accent` chose, 0 to 1 for red, green and blue; used while `has_accent`
	has_accent:     bool,
	text_size:      f32,    // the size `ui size` chose, in logical pixels; 0 for BASE_FONT_SIZE
	inter:          ^imgui.Font, // the built-in font
	current:        ^imgui.Font, // the font the widgets draw with now
	font_name:      string,      // the name `ui font` chose ("" for the built-in one), owned
	fonts_made:     map[string]^imgui.Font, // the fonts `ui font` has added, by name, so asking every frame adds none again
	fallbacks_in:   map[^imgui.Font]bool,   // the fonts the other scripts' fonts are merged into
}

BASE_FONT_SIZE :: 15

// Whether a text has anything outside ASCII, which Inter may not draw.
@(private)
beyond_ascii :: proc(text: string) -> bool {
	for b in transmute([]u8)text {
		if b >= 0x80 {
			return true
		}
	}
	return false
}

// Adds the system's fonts for other scripts (Chinese, Japanese, Korean, Arabic, Devanagari) to the
// font the interface draws with, once, the first time a text with anything but ASCII in it is typed
// or shown: they are big files, and most sketches never need them. Colour emoji fonts are left out,
// because Dear ImGui draws one colour only. The glyphs come from a font as they are first drawn. A font
// chosen later with `ui font` gets them too, as it is chosen.
@(private)
add_fallback_fonts :: proc(s: ^State) {
	s.fallbacks_added = true
	merge_fallbacks(s, s.current)
}

// Merges the other scripts' fonts into one font, once for each.
@(private)
merge_fallbacks :: proc(s: ^State, font: ^imgui.Font) {
	if font == nil || s.fallbacks_in[font] {
		return
	}
	if s.fallbacks_in == nil {
		s.fallbacks_in = make(map[^imgui.Font]bool)
	}
	s.fallbacks_in[font] = true
	use(s)
	atlas := imgui.get_io().fonts
	for file in gfx.FALLBACK_FONT_FILES {
		if strings.contains(file, "Emoji") || !os.exists(file) {
			continue
		}
		config := imgui.FontConfig {
			font_data_owned_by_atlas = true,
			extra_size_scale         = 1,
			glyph_max_advance_x      = 3.4028235e38,
			rasterizer_multiply      = 1,
			rasterizer_density       = 1,
			ellipsis_char            = 0xFFFF,
			merge_mode               = true,
			dst_font                 = font,
		}
		imgui.font_atlas_add_font_from_file_ttf(atlas, cstr(file), text_size_of(s), &config, nil)
	}
}

// Called with the text of every widget and everything typed.
@(private)
see_text :: proc(s: ^State, text: string) {
	if !s.fallbacks_added && beyond_ascii(text) {
		add_fallback_fonts(s)
	}
}

// A window's interface. `font` is a TrueType font that outlives the state (it is not copied).
create :: proc(font: []u8, theme := Theme.Dark) -> ^State {
	s := new(State)
	s.toggle_key = .GRAVE
	s.ctx = imgui.create_context()
	use(s)
	io := imgui.get_io()
	io.ini_filename = nil // no imgui.ini: remembered values are ui.toml's job
	io.config_flags |= imgui.ConfigFlags_NavEnableKeyboard
	// the renderer (if there is one) takes the font textures; without one, a frame still lays out
	io.backend_flags |= imgui.BackendFlags_RendererHasTextures
	config := imgui.FontConfig {
		font_data_owned_by_atlas = false,
		extra_size_scale         = 1,
		glyph_max_advance_x      = 3.4028235e38,
		rasterizer_multiply      = 1,
		rasterizer_density       = 1,
		ellipsis_char            = 0xFFFF,
	}
	copy(config.name[:], "Inter")
	s.inter = imgui.font_atlas_add_font_from_memory_ttf(io.fonts, raw_data(font), i32(len(font)), BASE_FONT_SIZE, &config)
	s.current = s.inter
	platform_io := imgui.get_platform_io()
	platform_io.platform_get_clipboard_text_fn = clipboard_get
	platform_io.platform_set_clipboard_text_fn = clipboard_set
	s.theme = theme
	apply_theme(s)
	return s
}

destroy :: proc(s: ^State) {
	if s == nil {
		return
	}
	use(s)
	if s.backend_ready {
		imgui.gpu3_shutdown()
	}
	imgui.destroy_context(s.ctx)
	for r in s.records {
		free_record(r)
	}
	delete(s.records)
	for r in s.finished {
		free_record(r)
	}
	delete(s.finished)
	for p in s.problems {
		delete(p)
	}
	delete(s.problems)
	delete(s.seen)
	for key in s.kept {
		delete(key)
	}
	delete(s.kept)
	for key in s.kept_vec {
		delete(key)
	}
	delete(s.kept_vec)
	clear_persistence(s)
	delete(s.kinds)
	delete(s.names)
	delete(s.loaded)
	for part in s.path {
		delete(part)
	}
	delete(s.path)
	delete(s.floats)
	free_actions(s)
	for key, buffer in s.kept_text {
		delete(key)
		delete(buffer)
	}
	delete(s.kept_text)
	delete(s.font_name)
	for name in s.fonts_made {
		delete(name)
	}
	delete(s.fonts_made)
	delete(s.fallbacks_in)
	free(s)
}

@(private)
free_record :: proc(r: Record) {
	delete(r.label)
	delete(r.text)
	delete(r.tip)
	for item in r.items {
		delete(item)
	}
	delete(r.items)
	for part in r.path {
		delete(part)
	}
	delete(r.path)
}

// Makes this window's context the one Dear ImGui's calls act on.
use :: proc(s: ^State) {
	imgui.set_current_context(s.ctx)
}

// The colors and shapes of rocinante's interface: Dear ImGui's own palettes with a rounder, quieter
// shape and one accent.
apply_theme :: proc(s: ^State) {
	use(s)
	style := imgui.get_style()
	if s.theme == .Dark {
		imgui.style_colors_dark(style)
	} else {
		imgui.style_colors_light(style)
	}
	style.window_rounding = 8
	style.frame_rounding = 6
	style.grab_rounding = 6
	style.popup_rounding = 6
	style.tab_rounding = 6
	style.window_border_size = 0
	style.frame_border_size = 0
	// the room around the text grows with the text, so a larger `ui size` is a larger widget and not just larger letters
	room := text_size_of(s) / BASE_FONT_SIZE
	style.window_padding = {12, 10} * room
	style.frame_padding = {10, 6} * room
	style.item_spacing = {10, 8} * room
	style.font_size_base = text_size_of(s)
	if s.has_accent {
		apply_accent(style, s.accent)
	}
	s.themed = true
}

// The size the widgets' text is drawn at now.
text_size_of :: proc(s: ^State) -> f32 {
	return s.text_size if s.text_size > 0 else BASE_FONT_SIZE
}

// The smallest and largest text size the widgets take.
MIN_TEXT_SIZE :: 8
MAX_TEXT_SIZE :: 96

// Gives what is pressed, set and ticked one color: the accent, a little lighter where the pointer is over
// it and a little darker where it is held, each keeping the transparency Dear ImGui gave it.
@(private)
apply_accent :: proc(style: ^imgui.Style, accent: [3]f32) {
	lighter := accent + (1 - accent) * 0.14
	darker := accent * 0.8
	paint :: proc(style: ^imgui.Style, slot: int, rgb: [3]f32) {
		style.colors[slot] = {rgb.x, rgb.y, rgb.z, style.colors[slot].w}
	}
	for slot in ([]int{imgui.Col_CheckMark, imgui.Col_SliderGrab, imgui.Col_Button, imgui.Col_Header, imgui.Col_FrameBgHovered, imgui.Col_ResizeGrip, imgui.Col_TextSelectedBg, imgui.Col_NavCursor, imgui.Col_Tab, imgui.Col_TabSelected, imgui.Col_TabSelectedOverline}) {
		paint(style, slot, accent)
	}
	for slot in ([]int{imgui.Col_ButtonHovered, imgui.Col_HeaderHovered, imgui.Col_ResizeGripHovered, imgui.Col_SeparatorHovered, imgui.Col_TabHovered}) {
		paint(style, slot, lighter)
	}
	for slot in ([]int{imgui.Col_ButtonActive, imgui.Col_HeaderActive, imgui.Col_SliderGrabActive, imgui.Col_FrameBgActive, imgui.Col_ResizeGripActive, imgui.Col_SeparatorActive}) {
		paint(style, slot, darker)
	}
}

// Chooses the accent color of the widgets (`ui accent`), red, green and blue each from 0 to 255. Asked every
// frame, so it changes nothing while it is the color already in use.
set_accent :: proc(s: ^State, rgb: [3]u8) {
	accent := [3]f32{f32(rgb.x), f32(rgb.y), f32(rgb.z)} / 255
	if s.has_accent && s.accent == accent {
		return
	}
	s.accent, s.has_accent = accent, true
	apply_theme(s)
}

// Chooses the size of the widgets' text in logical pixels (`ui size`), kept between MIN_TEXT_SIZE and
// MAX_TEXT_SIZE; 0 goes back to the size they start with. Asked every frame.
set_text_size :: proc(s: ^State, pixels: f32) {
	size := clamp(pixels, MIN_TEXT_SIZE, MAX_TEXT_SIZE) if pixels > 0 else 0
	if s.text_size == size {
		return
	}
	s.text_size = size
	apply_theme(s)
}

// Makes the widgets draw with a font (`ui font`): `data` is the font file, which must outlive the state, `name` what
// it is called, and `index` which font of a collection it is. An empty name, or no data, goes back to the
// built-in font. Asked every frame, so it does nothing while the font is already the one in use.
set_font :: proc(s: ^State, name: string, data: []u8 = nil, index := 0) {
	if name == s.font_name {
		return
	}
	use(s)
	io := imgui.get_io()
	font := s.inter
	if name != "" && len(data) > 0 {
		made, known := s.fonts_made[name]
		if !known {
			config := imgui.FontConfig {
				font_data_owned_by_atlas = false,
				extra_size_scale         = 1,
				glyph_max_advance_x      = 3.4028235e38,
				rasterizer_multiply      = 1,
				rasterizer_density       = 1,
				ellipsis_char            = 0xFFFF,
				font_no                  = u32(index),
			}
			copy(config.name[:len(config.name) - 1], name)
			made = imgui.font_atlas_add_font_from_memory_ttf(io.fonts, raw_data(data), i32(len(data)), text_size_of(s), &config)
			if s.fonts_made == nil {
				s.fonts_made = make(map[string]^imgui.Font)
			}
			s.fonts_made[strings.clone(name)] = made
		}
		if made != nil {
			font = made
		}
	}
	delete(s.font_name)
	s.font_name = strings.clone(name) if font != s.inter else ""
	s.current = font
	io.font_default = font
	if s.fallbacks_added {
		merge_fallbacks(s, font)
	}
}

// Says how far in from the window's left and top edges it is safe to draw widgets.
set_inset :: proc(s: ^State, inset: [2]f32) {
	s.inset = inset
}

set_theme :: proc(s: ^State, theme: Theme) {
	if s.theme != theme || !s.themed {
		s.theme = theme
		apply_theme(s)
	}
}

// Said by the sketch's writer's own problems (two widgets with one identity); each is kept once.
problem :: proc(s: ^State, message: string) {
	for p in s.problems {
		if p == message {
			return
		}
	}
	append(&s.problems, strings.clone(message))
}

// Starts a frame for a window `size` logical pixels across, drawn at `density` device pixels
// to a logical one, `dt` seconds after the last. Widgets called before this are not allowed;
// `ensure_frame` is how they get a frame.
begin_frame :: proc(s: ^State, size: [2]f32, density, dt: f32) {
	use(s)
	if s.in_frame {
		end_frame(s)
	}
	s.size = size
	s.density = density
	io := imgui.get_io()
	io.display_size = size
	io.display_framebuffer_scale = {density, density}
	io.delta_time = max(dt, 1.0 / 1000)
	imgui.new_frame()
	take_queue(s)
	s.arrows, s.arrows_pending = s.arrows_pending, {}
	s.in_frame = true
	s.panel_open = false
	s.panel_count = 0
	s.bar_count = 0
	s.in_row, s.row_first = false, false
	s.has_at, s.next_width, s.width = false, 0, 0
	s.float_count = 0
	clear(&s.floats)
	for part in s.path {
		delete(part)
	}
	clear(&s.path)
	clear(&s.seen)
	for r in s.records {
		free_record(r)
	}
	clear(&s.records)
}

// Finishes the frame: what it made is kept as `records` and its triangles are ready for `draw`.
end_frame :: proc(s: ^State) {
	if !s.in_frame {
		return
	}
	use(s)
	for len(s.floats) > 0 {
		imgui.end()
		pop(&s.floats)
	}
	if s.panel_open {
		panel_end(s)
	}
	imgui.render()
	s.in_frame = false
	data := imgui.get_draw_data()
	s.drawn = data != nil && data.valid && data.cmd_lists_count > 0 && len(s.records) > 0
	// the finished frame's records replace the last ones
	for r in s.finished {
		free_record(r)
	}
	clear(&s.finished)
	append(&s.finished, ..s.records[:])
	clear(&s.records)
}

// Forgets what the last frame drew: used when a window's frame ran and made no widgets.
skip :: proc(s: ^State) {
	if s.in_frame {
		end_frame(s)
	}
	s.drawn = false
	for r in s.finished {
		free_record(r)
	}
	clear(&s.finished)
}

// The widgets of the last finished frame, in the order they were made.
records :: proc(s: ^State) -> []Record {
	return s.finished[:]
}

// A number that changes when what the last finished frame draws changes: every corner, place
// in the font's picture and colour of its triangles, in order. 0 when it draws nothing. For
// tools that want to know whether a frame looks different without drawing it.
look_hash :: proc(s: ^State) -> u64 {
	if s == nil || !s.drawn || s.hidden {
		return 0
	}
	use(s)
	data := imgui.get_draw_data()
	if data == nil || !data.valid {
		return 0
	}
	h := u64(14695981039346656037)
	mix :: proc(h: ^u64, bytes: []u8) {
		for b in bytes {
			h^ = (h^ ~ u64(b)) * 1099511628211
		}
	}
	lists := ([^]^imgui.DrawList)(data.cmd_lists.data)[:data.cmd_lists.size]
	for list in lists {
		verts := ([^]imgui.DrawVert)(list.vtx_buffer.data)[:list.vtx_buffer.size]
		indices := ([^]imgui.DrawIdx)(list.idx_buffer.data)[:list.idx_buffer.size]
		mix(&h, slice.to_bytes(verts))
		mix(&h, slice.to_bytes(indices))
	}
	return h
}

// Whether a point of the window (logical pixels) is over a widget of the last frame, so a
// click there is the widget's and not the canvas's.
over_widget :: proc(s: ^State, x, y: f32) -> bool {
	if s == nil || s.hidden {
		return false
	}
	for r in s.finished {
		if x >= r.rect.min.x - 4 && x <= r.rect.max.x + 4 && y >= r.rect.min.y - 4 && y <= r.rect.max.y + 4 {
			return true
		}
	}
	return false
}
