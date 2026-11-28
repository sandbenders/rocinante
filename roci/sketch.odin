// SPDX-License-Identifier: 0BSD
//
// The state of a running sketch (the public API sits on top of platform, gfx and maths). A sketch is one program with some windows. The
// verbs in this package act on the *current window*: the default window while
// the program sets itself up, and the window whose `draw` block is running while a
// frame is drawn. Style and transform state live on each window's command list
// and reset at the start of every frame.
//
// Everything runs on the thread that started the sketch, which is where SDL wants
// its video calls. The state is thread-local, so tests that run
// in parallel threads each have their own sketch. A sketch can also run
// headless, with no SDL and no window, drawing nothing to the screen but
// recording everything: that is how the tests, the golden scenes and the
// benchmark step it.
package roci

import "base:runtime"
import "core:fmt"
import "core:strings"
import "core:time"
import "gfx"
import "maths"
import "physics"
import "platform"
import "toml"
import "ui"

// The size a sketch gets when it never calls `window`.
DEFAULT_WIDTH :: 800
DEFAULT_HEIGHT :: 600

// A window, by the number the program was given when it made it. 0 is no window.
Window :: distinct int

// What a window needs, besides the operating system's window.
Win :: struct {
	id:           Window,
	handle:       ^platform.Window, // nil when headless
	list:         gfx.Command_List,
	batcher:      gfx.Batcher,
	draw:         proc(),           // runs every frame, when set; otherwise the list drawn at set-up is shown as it is
	ui_draw:      proc(),           // runs after `draw`, when set, and makes the window's widgets
	access:       ^Access,          // the screen-reader bridge of this window's interface (access.odin)
	in_draw:      bool,             // the window's `draw` is running, so a widget's `at` is in canvas coordinates
	held:         bool,             // the last finished frame stays on the screen under what is drawn now (`hold_frames`)
	marks:        gfx.Hold_Marks,   // how much of that frame there is
	on_receive:   proc(value: Value),
	inbox:        [dynamic]Value,   // messages sent to this window, delivered on the next frame
	saves:        [dynamic]string,  // picture files asked for this frame, written once it is drawn (save.odin)
	rec:          ^Recording,       // the movie being recorded of this window, if any (record.odin)
	width:        int,              // logical size, as sketches see it
	height:       int,
	title:        string,
	explicit:     bool,             // made by a `window` call, as opposed to the default window
	alive:        bool,
	mouse:        [2]f64,           // where the mouse is in this window, and where it was a frame ago
	previous:     [2]f64,
	buttons:      bit_set[platform.Mouse_Button], // the mouse buttons held down that went down in this window
	fullscreen:   bool,
	fixed:        bool,             // its size cannot be changed by dragging its edges
	borderless:   bool,             // no title bar or frame
	topmost:      bool,
	hidden:       bool,
	unfocusable:  bool,
	grabbed:      bool,             // the mouse is kept inside it
	modal:        bool,
	alpha:        f64,              // how solid the whole window is, 0 to 255
	parent:       Window,
	smallest:     [2]int,           // size limits; 0 for none
	largest:      [2]int,
	ratio:        f64,              // the shape it keeps when resized; 0 for any
	fps:          f64,              // the most frames a second the sketch draws while it is open; 0 for no limit
	position:     [2]int,           // where it was asked to be (a headless window has no screen)
	cursor:       Cursor,           // the mouse cursor while the mouse is over it
	fingers:      [dynamic]Finger,  // the fingers down that went down in this window, in that order
	ui_renderer:  ^gfx.Renderer,    // the renderer drawing this window's interface now, for the textures of its pictures
	tap_since:    f64,              // when a third finger went down, for a three-finger tap
	tap_armed:    bool,             // three fingers are down and have not moved far: a tap if they all lift soon
	text_input:   bool,             // the system has been asked for typed text for this window
	text_area:    ui.Rect,          // where the input method's window was put
	ui:           ^ui.State,        // its widgets, made by the first one (ui_window.odin)
	ui_theme:     Ui_Theme,         // the colors its widgets are asked for (`ui theme`); the system's to start with
	ui_accent:    [3]u8,            // the color `ui accent` chose for its widgets, when `ui_has_accent`
	ui_has_accent: bool,
	ui_text_size: f32,              // the size `ui size` chose for their text, 0 for the one they start with
	ui_font:      string,           // the font `ui font` chose for their text, "" for the built-in one (owned)
	mouse_read:   bool,             // the sketch read the mouse in the last frame it ran, so the camera is left to it
	acquired:     gfx.Acquired,     // its next frame's texture, acquired while the loop waited for the screen
	begun:        bool,             // its next frame was begun early, by MIDI blocks that ran while the loop waited
}

Sketch :: struct {
	started:      bool,
	headless:     bool,
	no_spaces:    bool,    // fullscreen on a Mac fills the screen at once, without a Space (`fullscreen_spaces`)
	failed:       bool,    // the graphics could not be started; the sketch runs headless
	error:        string,
	render_reported: bool, // a drawing failure has been said once
	app:          platform.App,
	renderer:     gfx.Renderer,
	windows:      [dynamic]^Win,
	closed:       [dynamic]^Win, // closed windows, freed with the sketch
	next_id:      int,
	next_finger:  int,     // the number the last finger to go down was given
	default_size: [2]int,  // the size of a window made with none given; 0 for DEFAULT_WIDTH by DEFAULT_HEIGHT
	current:      ^Win,    // the window verbs draw into
	default:      ^Win,    // the window made when a verb needed one and there was none
	newest:       ^Win,    // the window the last `window` call made: verbs outside any block act on it
	focused:      ^Win,    // the window the mouse and keys are in
	quit:         bool,
	frame:        int,
	clock:        f64,     // seconds since the sketch began
	previous:     f64,
	delta:        f64,
	started_at:   time.Tick,
	stepped:      bool,    // the clock is driven by `step`, not by the wall
	rng:          maths.Rng,
	noise:        maths.Noise,
	seed:         u64,
	seed_chosen:  bool,    // by `seed`, or by the start-up when the program did not choose
	keys:         [512]bool, // by SDL scancode
	wheel:        [2]f64,   // scrolled during the last frame
	log:          [dynamic]Happened, // what happened in the frame in progress
	last_key:     string,
	hook:         proc(w: Window), // run for each window in each frame
	early_hook:   proc(w: Window, happenings: []Happened), // runs MIDI blocks while the loop waits for the screen
	end_hook:     proc(),          // run once when every window has finished its frame (a scene change waits for it)
	physics:      physics.World,   // its bodies (physics.odin), made by the first one
	physics_before, physics_after: proc(), // what a program that keeps its shapes as records does around each step
	save_problems: [dynamic]Save_Problem, // files that could not be written, for the language to say (save.odin)
	record_results: [dynamic]Record_Result, // recordings that ended, for the language to say (record.odin)
	overlay_title: string, // what the error overlay says, or "" for none
	overlay_lines: [dynamic]string,
	reuse:        [dynamic]^Win, // windows of the last run a restart gives to the first `window` calls
	shot_app:     platform.App, // the graphics a headless sketch starts for its first picture
	shot_renderer: gfx.Renderer,
	ui_file:      string,           // where the widgets' values are remembered, "" for nowhere (ui_persist.odin)
	ui_doc:       toml.Document,    // what that file said, with the tables of windows that are not open
	ui_dirty:     bool,             // a value changed that the file does not have yet
	ui_changed:   time.Tick,        // when it last did
	memory_file:    string,        // where `remember` keeps its values, "" for nowhere (memory.odin)
	memory_doc:     toml.Document, // what is remembered, in the table named ""
	memory_writes:  bool,          // this run may write the file
	memory_dirty:   bool,          // something changed that the file does not have yet
	memory_changed: time.Tick,     // when it last did
	memory_warned:  bool,          // the file being large has been said
	vault_file:     string,        // where the sealed vault is kept, "" for nowhere (vault.odin)
	vault_key:      [32]byte,      // what it is sealed with
	vault_has_key:  bool,
	vault_doc:      toml.Document, // what it holds, in the table named ""
	vault_writes:   bool,          // this run may write the file
	vault_dirty:    bool,
	vault_changed:  time.Tick,
	vault_random:   proc(dst: []byte), // where a nonce comes from; nil is the system's random numbers (tests set their own)
	shot_ready:   bool,
	pictures_wanted: bool, // a headless run that will take pictures: canvases may be drawn as they fill, which starts the graphics
	cursor_shown: Cursor, // what the one cursor of the program is now
	canvases:     [dynamic]Image, // every canvas made, for drawing their rounds before the windows
	derived:      map[u64]Derived_Picture, // the pictures `crop`, `resize`, `filter`, `mask` and `picture` made, by what made them (pixels.odin)
	allocator:    runtime.Allocator, // the allocator the sketch started with, for the C functions (abi_context)
	derived_budget: int, // bytes the made pictures may hold before the longest unused go; 0 for the usual (tests lower it)
	derived_most:  int,  // how many made pictures there may be before the longest unused go; 0 for the usual
	derived_bytes: int,  // what the made pictures that are kept hold now, as `Derived_Picture.bytes` counts it
	canvas_reads: map[Image]Canvas_Read,   // the last read-back of each canvas that was asked about
	mask_last:    map[u64]Mask_Made,      // the newest mask made on the graphics card of each picture and stencil, by the two (pixels.odin)
	masks_replaced: [dynamic]Mask_Made,   // masks a newer one of the same two replaced, let go once unused for two frames
	into:         Image,   // the canvas the verbs draw onto now, or 0 for the window (canvases.odin)
}

@(thread_local)
the: Sketch

// ---- starting and stopping ----

// Starts a sketch with no windows and no graphics: verbs record, nothing is shown.
// Used by tests, by the golden scenes and by the benchmark; `step` runs a frame. `pictures` is for a run that
// will take pictures (`roci run --frames`, the golden scenes, the site): only then may a canvas drawn into every
// frame be drawn as it fills, which starts the graphics. A test never asks, so it never starts SDL.
start_headless :: proc(seed: u64 = 0, pictures := false) {
	shutdown()
	the.started, the.headless, the.stepped = true, true, true
	the.pictures_wanted = pictures
	the.allocator = context.allocator
	set_seed(seed)
}

// Starts the graphics, once. The first verb that needs a window calls this, so a
// sketch of one line works with nothing set up. When the
// graphics cannot start, the sketch carries on headless and `last_error` says why:
// a sketch never crashes.
start :: proc() -> bool {
	if the.started {
		return !the.failed
	}
	the.started = true
	the.allocator = context.allocator
	the.started_at = time.tick_now()
	if !the.seed_chosen {
		set_seed(u64(time.to_unix_nanoseconds(time.now())))
	}
	platform.set_background_watch(background_flush)
	platform.set_foreground_watch(foreground_resume)
	if !platform.init(&the.app, mac_spaces = !the.no_spaces) {
		the.failed, the.headless = true, true
		the.error = strings.clone(the.app.error)
		fmt.eprintfln("rocinante: could not start the graphics: %s", the.app.error)
		delete(the.app.error)
		the.app.error = ""
		return false
	}
	gfx.renderer_init(&the.renderer, the.app.device)
	return true
}

// What went wrong when the sketch could not start its graphics, or "".
last_error :: proc() -> string {
	return the.error
}

// Closes every window and gives everything back. The sketch can be started again.
shutdown :: proc() {
	ui_flush()
	ui_forget_file()
	memory_flush()
	memory_forget_file()
	vault_flush()
	vault_forget_file()
	finish_recordings()
	print_record_results()
	midi_shutdown() // first: its report reads the speakers
	pads_shutdown()
	actions_clear()
	osc_stop()
	udp_stop()
	tcp_stop()
	serial_stop()
	firmata_stop()
	platform.motion_stop()
	websocket_stop()
	sounds_stop()
	webcam_stop()
	movies_stop()
	stats_stop()
	rate = {}
	for w in the.windows {
		destroy_win(w)
	}
	delete(the.windows)
	for w in the.closed {
		destroy_win(w)
	}
	delete(the.closed)
	if the.started && !the.headless {
		gfx.renderer_destroy(&the.renderer)
		platform.shutdown(&the.app)
	}
	if the.shot_ready {
		gfx.renderer_destroy(&the.shot_renderer)
		platform.shutdown(&the.shot_app)
	}
	delete(the.log)
	for problem in the.save_problems {
		delete(problem.path)
		delete(problem.why)
	}
	delete(the.save_problems)
	for result in the.record_results {
		delete(result.path)
		delete(result.why)
	}
	delete(the.record_results)
	set_overlay("", nil)
	delete(the.overlay_lines)
	delete(the.reuse)
	delete(the.error)
	delete(the.canvases)
	delete(the.derived)
	the.derived_bytes = 0
	for _, read in the.canvas_reads {
		delete(read.pixels)
	}
	delete(the.canvas_reads)
	delete(the.mask_last)
	delete(the.masks_replaced)
	gfx.images_stop()
	clipboard_stop()
	screens_stop()
	fetch_stop()
	gfx.models_stop()
	svgs_stop()
	abi_stop()
	physics_stop()
	gfx.shaders_stop()
	gfx.shape_edges_stop()
	gfx.effect_vertex_stop()
	gfx.fill_vertex_stop()
	the = {}
}

@(private)
destroy_win :: proc(w: ^Win) {
	// a texture acquired and not drawn yet has to be given back by submitting it, undrawn
	gfx.release_acquired(&w.acquired)
	access_detach(w)
	ui.destroy(w.ui)
	gfx.destroy(&w.list)
	gfx.batcher_destroy(&w.batcher)
	delete(w.inbox)
	for path in w.saves {
		delete(path)
	}
	delete(w.saves)
	delete(w.title)
	delete(w.ui_font)
	delete(w.fingers)
	if w.handle != nil {
		platform.destroy_window(&the.app, w.handle)
	}
	free(w)
}

// ---- windows ----

// Makes a window of the given logical size, on screen unless headless.
@(private)
make_win :: proc(width, height: int, position: Maybe([2]int), title: string, flags := Window_Flags{}) -> ^Win {
	w := new(Win)
	w.alpha = 255
	w.hidden = flags.hidden
	the.next_id += 1
	w.id = Window(the.next_id)
	default := default_window_size()
	w.width, w.height = width if width > 0 else default.x, height if height > 0 else default.y
	w.title = strings.clone(title)
	w.alive = true
	if p, has := position.?; has {
		w.position = p
	}
	if !the.headless {
		handle, ok := platform.create_window(&the.app, {title = title, width = w.width, height = w.height, position = position, resizable = true, hidden = flags.hidden})
		if !ok {
			the.error = strings.clone(the.app.error)
			fmt.eprintfln("rocinante: could not open a window: %s", the.app.error)
			delete(the.app.error)
			the.app.error = ""
			the.failed, the.headless = true, true
		}
		w.handle = handle
		stats_new_window(handle)
	}
	gfx.begin_frame(&w.list)
	append(&the.windows, w)
	return w
}

// The window verbs act on: the one whose block is running, else the one the last
// `window` call made (so `title` after `window` names that window, in reading
// order), else the default window, made now if there is none (a program of one
// line needs nothing else).
@(private)
current_win :: proc() -> ^Win {
	if the.current != nil {
		return the.current
	}
	if the.newest != nil {
		return the.newest
	}
	if the.default == nil && len(the.windows) > 0 {
		the.default = the.windows[0] // the default window closed; the first one left takes over
	}
	if the.default == nil {
		start()
		the.default = make_win(0, 0, nil, "rocinante")
	}
	return the.default
}

// The window the verbs would act on, when there is one: unlike `current_win` it makes none, for the verbs that only need to know
// about a window if it exists (a canvas made before the sketch's `window` line takes its sharpness from one only when there is one).
@(private)
existing_win :: proc() -> ^Win {
	if the.current != nil {
		return the.current
	}
	if the.newest != nil {
		return the.newest
	}
	if the.default != nil {
		return the.default
	}
	return the.windows[0] if len(the.windows) > 0 else nil
}

@(private)
win_for :: proc(id: Window) -> ^Win {
	for w in the.windows {
		if w.id == id {
			return w
		}
	}
	return nil
}

@(private)
win_for_platform :: proc(id: platform.Window_Id) -> ^Win {
	for w in the.windows {
		// A headless window has no operating-system window, and takes its own number
		// as the id of the events sent to it.
		if (w.handle != nil && w.handle.id == id) || (w.handle == nil && platform.Window_Id(w.id) == id) {
			return w
		}
	}
	return nil
}

// The list the drawing verbs record into.
@(private)
current_list :: proc() -> ^gfx.Command_List {
	if list := into_list(); list != nil {
		return list
	}
	return &current_win().list
}

// ---- the clock ----

// Seconds since the sketch began.
time_now :: proc() -> f64 {
	return the.clock
}

// How many frames have been drawn.
frame_count :: proc() -> int {
	return the.frame
}

// Frames per second, from the time the last frame took.
frame_rate :: proc() -> f64 {
	return 1 / the.delta if the.delta > 0 else 0
}

@(private)
set_seed :: proc(seed: u64) {
	the.seed, the.seed_chosen = seed, true
	the.rng = maths.rng_make(seed)
	the.noise = maths.noise_make(seed)
}

// The size of a window made without one: 800 by 600, unless a tool chose another
// for this sketch (the documentation draws its examples at 400 by 300).
set_default_window_size :: proc(width, height: int) {
	the.default_size = {width, height}
}

@(private)
default_window_size :: proc() -> [2]int {
	if the.default_size.x > 0 && the.default_size.y > 0 {
		return the.default_size
	}
	return {DEFAULT_WIDTH, DEFAULT_HEIGHT}
}
