// SPDX-License-Identifier: 0BSD
//
// The verb registry: one
// table that says, for every verb the core offers, its name, the shapes its
// arguments can take, the connecting words after them, whether it gives a value
// and a one-line description. The checker's "did you mean", the reserved-word
// list, the docs reference, language-server completion and the
// C header are all made from this table, so none of them can drift from the
// core. The verbs themselves are in package roci; a test there checks that every
// entry here has a procedure.
package registry

// What an argument or a result is. The checker works with these, never with
// Odin types (users never see types).
Kind :: enum u8 {
	None, // gives nothing: the verb is a statement
	Number,
	Text,
	Colour,
	Paint, // what a shape's fill takes: a colour, a grey, a gradient or a picture
	Vector,
	List,
	Block, // a [ ] block of statements
	Window,
	Image, // a loaded picture: `photo = load "cat.png"`
	Sound, // a loaded sound: `rain = load "rain.wav"`
	Name, // a plain word such as `center` after `as`
	Gradient, // made by `gradient`, or written as a list of colours where a colour goes
	Any,
	Boolean, // true or false: what a comparison gives
	Expr_Block, // a [ ] that holds one expression, run for each item of a list
	Table, // names (text) with a value each: `counts = table`
	Record, // fields with a value each: `{ pos: p, radius: 5 }`, `finger`
}

Param :: struct {
	name: string,
	kind: Kind,
}

// A connecting word and what follows it: `at` takes two numbers, `fill` a colour.
// Most are optional; `random from 1 to 3` needs both of its words.
Option :: struct {
	word:     string,
	kinds:    []Kind,
	required: bool,
}

// One way to call a verb: the required arguments in order, then the connecting
// words that may follow, and what the call gives back (.None for a statement).
// A verb with several shapes is a verb group; the result can differ
// by shape, as `mix` gives a colour from colours and a number from numbers.
Shape :: struct {
	params:  []Param,
	options: []Option,
	gives:   Kind,
}

Verb :: struct {
	name:   string, // lowercase; several words for the multi-word verbs ("no fill")
	shapes: []Shape,
	doc:    string,
}

// The connecting words. This list is closed: a verb's options must
// come from it, and a taught verb adds its own only through `with`.
CONNECTING_WORDS := [?]string{
	"align", "alpha", "angle", "around", "as", "at", "attack", "axis", "baud", "bend", "blend", "bordered", "buffer", "by", "channel", "collide", "colors", "cursor",
	"damping", "decay", "depth", "emissive", "faces", "falloff", "fill", "focusable", "focused", "font", "for", "fov", "fps", "from", "fullscreen", "grab", "header",
	"height", "in", "largest", "leading", "length", "limit", "lines", "loop", "maximized", "metallic", "minimized", "modal", "motor", "note", "of",
	"over", "pan", "parent", "pins", "pitch", "player", "port", "preset", "radius", "ratio", "release", "resizable", "roughness", "round", "sheet", "size",
	"smallest", "speed", "start", "stiffness", "stops", "stroke", "style", "sustain", "thickness", "tint", "title", "to", "topmost", "torque", "tube",
	"velocity", "vibrato", "visible", "volume", "width",
}

// Words the language itself uses, which no verb or name may take.
KEYWORDS := [?]string{
	"and", "check", "draw", "each", "else", "every", "expect", "for", "give", "hidden", "if", "is", "it", "learn",
	"not", "on", "or", "receive", "repeat", "result", "stop", "ui", "use", "while", "with",
}

// Built-in values: names that stand for a value and take no arguments.
VALUES := [?]string{
	"accelerometer", "anywhere", "chosen", "clipboard", "false", "finger", "fps", "frame", "gamepad", "gamepads", "gyroscope", "height", "joysticks", "key", "language", "mic", "midi", "mouse", "osc", "packet", "pi", "platform", "pmouse", "pressed", "received", "reply", "safe", "scene", "screens", "speakers", "tau", "time", "touches", "true", "turtle", "webcam", "wheel", "width",
}

// What each built-in value is, for the checker. `size` is
// the number of components of a vector and 0 for everything else.
Value_Def :: struct {
	name: string,
	kind: Kind,
	size: int,
	doc:  string, // one line for the reference and the manual
}

VALUE_DEFS := [?]Value_Def{
	{"accelerometer", .Vector, 3, "Which way gravity pulls on a phone or a tablet, and how hard it is shaken, as three numbers in the units of gravity and the screen's own axes: x to the right, y down, z into the screen. Lying flat and face up it is { 0, 0, 1 }, held upright in front of you it is { 0, 1, 0 }, and tilted to the right x is positive, so a ball that moves by `accelerometer.x` and `accelerometer.y` rolls the way the phone is tilted. It follows the screen when it turns to landscape. A computer has no accelerometer and reads { 0, 0, 0 }, as does a phone's headless run."},
	{"anywhere", .Vector, 2, "A random point in the window, different each time it is read."},
	{"gyroscope", .Vector, 3, "How fast a phone or a tablet is turning, as three numbers in degrees a second about the screen's own axes: x to the right, y down, z into the screen, a turn that looks clockwise to you being positive about z (as `turn` counts). It follows the screen when it turns to landscape. A computer has no gyroscope and reads { 0, 0, 0 }."},
	{"reply", .Record, 0, "The answer a `fetch` block runs for: `reply.status` (the number the server answered with, 0 when nothing came), `reply.ok` (true for a status from 200 to 299), `reply.text` (what came, as text), `reply.problem` (why nothing came, empty otherwise) and `reply.picture` (what came as a picture, when the fetch said `as picture`). Outside a `fetch` block it is an answer with a status of 0."},
	{"chosen", .Text, 0, "The path the player chose, inside the block of an `ask file`, `ask folder` or `ask save`: the whole path, with the folders it is in. It is empty text anywhere else."},
	{"clipboard", .Text, 0, "The text on the computer's clipboard, empty when there is none or when it holds something that is not text: `pasted = clipboard`. `copy to clipboard` puts text there."},
	{"false", .Boolean, 0, "The value of a condition that does not hold."},
	{"finger", .Record, 0, "The finger an `on touch down` or `on touch up` block runs for: a record with `id`, `pos`, `start` and `pressure`."},
	{"fps", .Number, 0, "How many frames a second the sketch is drawing. A window can hold it lower: `window size 400 300 fps 30` draws at most 30 a second however fast the screen refreshes, and `w.fps` is the limit a window asked for."},
	{"frame", .Number, 0, "How many frames the sketch has drawn, counting from 0."},
	{"gamepad", .Record, 0, "The first gamepad that is plugged in, or one at rest when there is none: a record with `connected`, `name`, the face buttons `bottom`, `right`, `left` and `top` (true while held, named by where they are, since the same place says A on one pad and a cross on another), the sticks `leftstick` and `rightstick` and the d-pad `dpad` (vectors, each of x and y from -1 to 1, up negative like the screen's y), `lefttrigger` and `righttrigger` (0 to 1), `leftstickpress`, `rightstickpress`, `leftshoulder`, `rightshoulder`, `start`, `back` and `home` (true while held) and `extra`, a list of the other buttons. A pad with a motion sensor (the DualShock 4, the DualSense, a Switch Pro pad) has `motion` true, `accelerometer` (which way gravity pulls on it, in the units of gravity, as for a phone: { 0, 0, 1 } lying flat with its face up, a positive x tilted to the right) and `gyroscope` (how fast it turns, in degrees a second); a pad with none reads `motion` false and { 0, 0, 0 }."},
	{"gamepads", .List, 0, "Every gamepad that is plugged in, the first one first, each a record like `gamepad`; a pad plugged in or out while the sketch runs is added or taken away at once."},
	{"height", .Number, 0, "The height of the window the code runs in, in pixels."},
	{"joysticks", .List, 0, "Every joystick that is plugged in and is not a gamepad (a flight stick, a wheel, an arcade panel), each a record with `name`, `axes` (a list of numbers from -1 to 1) and `buttons` (a list of true and false, with four more after the real ones for each hat: up, right, down, left)."},
	{"key", .Text, 0, "The name of the key pressed last."},
	{"mic", .Sound, 0, "The computer's microphone, as a sound to listen to: `level mic` is how loud it hears and `bands mic` its pitches. The first time a sketch with a window reads it, the microphone opens (the system may ask first); it is not played through the speakers."},
	{"midi", .Record, 0, "What an `on midi` block runs for: `midi.note` (60 is middle C) and `midi.velocity` (0 to 100) for a key, `midi.control` and `midi.value` (0 to 100) for a knob or fader, `midi.bend` (-100 to 100) for the pitch wheel, `midi.program` (0 to 127) for an instrument chosen, `midi.pressure` (0 to 100, with `midi.note` the key, or 0 for the whole keyboard) for aftertouch, and `midi.channel` (1 to 16) for all of them. A field that does not belong to the message reads 0."},
	{"osc", .Record, 0, "The message an `on osc` block runs for: `osc.address` (such as \"/fader/1\"), `osc.value` (the first number it carries, with true as 1 and false as 0, 0 when there is none), `osc.text` (the first text it carries), `osc.args` (everything it carries, in order, a blob of bytes being a list of numbers) and `osc.from` (the computer that sent it)."},
	{"packet", .Record, 0, "The datagram an `on udp` block runs for: `packet.text` (what it carries read as text), `packet.bytes` (a list of numbers from 0 to 255), `packet.from` (who sent it, such as \"192.168.0.7\") and `packet.port` (the port it was sent from). It means something only inside `on udp`."},
	{"received", .Record, 0, "What an `on tcp`, `on websocket`, `on serial`, `on firmata` or `on pin` block runs for: `received.text` (the line of text or the message that arrived, or for a `close` why the connection ended), `received.from` (who is at the other end, such as \"192.168.0.7\", or for a serial port its name) `received.client` (which client of a server it was, counting from 1; 1 for the connection a `tcp connect` made), and `received.number` and `received.numbers` (the numbers in the line: an Arduino that prints `Serial.println(analogRead(A0))` sends \"512\", and one that prints several readings \"512 17 1023\" or \"512,17,1023\"; `number` is the first, 0 when there is none, and `numbers` all of them, cut at spaces, commas, semicolons and tabs, anything that is not a number left out). It means something only inside `on tcp`, `on websocket`, `on serial`, `on firmata`, `on pin` and their `open` and `close` forms. For `on pin`, `text` is the reading, `from` the pin's name and `client` its number."},
	{"mouse", .Vector, 2, "Where the mouse is in the window: `mouse.x` and `mouse.y`."},
	{"pressed", .Boolean, 0, "Whether a mouse button is held down in this window."},
	{"pi", .Number, 0, "Half a turn in radians, 3.14159…, for sketches that work in radians."},
	{"language", .Text, 0, "The language the player prefers, as a code the system gives: \"en\", \"pt-BR\", \"ja\", and an empty text when it does not say (a headless run does not). A sketch picks its words by it: `if language is \"pt-BR\" [ ... ]`."},
	{"platform", .Text, 0, "The system the sketch is running on, as lowercase text: \"macos\", \"windows\", \"linux\", \"freebsd\", \"openbsd\", \"ios\" or \"android\". It is the system the sketch runs on, not the one it was written on: `if platform is \"ios\" [ ... ]`."},
	{"pmouse", .Vector, 2, "Where the mouse was a frame ago."},
	{"safe", .Record, 0, "How far in from each side of the window the screen is free of what a phone keeps for itself (the clock and camera at the top, the home bar at the bottom, the rounded corners): a record with `top`, `bottom`, `left` and `right`, in the window's units, so a title put at `safe.top` is never under the notch. Every field is 0 on a computer and in a headless run, and the numbers change when the phone turns."},
	{"scene", .Record, 0, "The scene the sketch is in: `scene.name`, its name as text (empty in a sketch with no scenes), `scene.time`, the seconds since it began, and `scene.frame`, the frames since. A scene that is visited over stops counting until it comes back."},
	{"screens", .List, 0, "Every screen that is plugged in, the main one first, each a record with `name`, `pos` (where its top left corner is on the desktop all the screens share, negative for a screen left of or above the main one), `width` and `height` (in the units a window is sized in, so a window of that size covers the screen), `density` (device pixels for one of those units: 2 on a Retina screen, so its real pixels are `width * density`), `refresh` (frames a second, 0 when the system does not say) and `main` (true for the main screen). A screen plugged in or out shows at the next frame. A headless run has one screen of 1920 by 1080."},
	{"speakers", .Sound, 0, "The whole mix, as a sound: `effect speakers \"reverb\" by { mix: 20 }` puts an effect on everything that plays, after each sound's own, and `level speakers` is how loud everything is."},
	{"tau", .Number, 0, "A whole turn in radians, 6.28318…"},
	{"time", .Number, 0, "Seconds since the sketch started."},
	{"touches", .List, 0, "The fingers down in the window now, in the order they went down, each a record like `finger`."},
	{"true", .Boolean, 0, "The value of a condition that holds."},
	{"turtle", .Record, 0, "The turtle of the window the code runs in: a record with `pos` (where it is), `angle` (degrees clockwise from up) and `down` (true while its pen is down). A sketch that says `turtle space` reads it in space: `pos` has three numbers, and `forward`, `up` and `right` are the three ways the turtle faces, each a vector of three."},
	{"webcam", .Image, 0, "What the computer's camera sees now, as a picture: it goes wherever a picture goes, `image webcam at 0 0`, `fill webcam`, `flip webcam`. The first time a sketch with a window reads it, the camera opens (the system may ask first). Until the first frame comes, and when there is no camera, it is a dark picture 640 by 480. It is the same picture all through a frame, and a picture kept from an earlier frame stays as it was: `snapshot = webcam`. `webcam.width` and `webcam.height` are the size the camera gives."},
	{"wheel", .Vector, 2, "How far the mouse wheel turned since the last frame: `wheel.y` up, `wheel.x` to the right."},
	{"width", .Number, 0, "The width of the window the code runs in, in pixels."},
}

// A property of a window value (`main_window.width`): what it is and whether a
// sketch may change it with `set` (`set main_window width 400`).
Property_Def :: struct {
	name:    string,
	kind:    Kind,
	size:    int, // the number of components of a vector, else 0
	settable: bool,
}

// What can be read from a window value, in the order they are listed in messages
// and the manual, and which of them can also be assigned. Reading asks the window
// (or the system); `set` does what the connecting word of the same name does
// when the window is made, so `resizable false` and `set w resizable false` agree.
WINDOW_PROPERTIES := [?]Property_Def{
	{"width", .Number, 0, true},      // its width in pixels
	{"height", .Number, 0, true},     // its height in pixels
	{"title", .Text, 0, true},        // the title in its bar
	{"at", .Vector, 2, true},         // where it is on the screen
	{"mouse", .Vector, 2, false},     // where the mouse is in it
	{"fullscreen", .Boolean, 0, true},
	{"resizable", .Boolean, 0, true}, // whether its edges can be dragged to resize it
	{"bordered", .Boolean, 0, true},  // whether it has a title bar and frame
	{"topmost", .Boolean, 0, true},   // whether it stays above other windows
	{"visible", .Boolean, 0, true},   // whether it is shown
	{"alpha", .Number, 0, true},      // how solid the whole window is, 0 (gone) to 100 (solid)
	{"smallest", .Vector, 2, true},   // the smallest size it can be dragged to; 0 0 for no limit
	{"largest", .Vector, 2, true},    // the largest size
	{"ratio", .Number, 0, true},      // the shape (width over height) it keeps when resized; 0 for any
	{"fps", .Number, 0, true},        // the most frames a second the sketch draws while it is open; 0 for no limit
	{"focusable", .Boolean, 0, true}, // whether it can take the keyboard
	{"grab", .Boolean, 0, true},      // whether the mouse is kept inside it
	{"modal", .Boolean, 0, true},     // whether it blocks its parent until closed
	{"parent", .Window, 0, true},     // the window it belongs to
	{"focused", .Boolean, 0, true},   // whether it has the keyboard; setting it true brings it to the front
	{"maximized", .Boolean, 0, true}, // setting it true maximizes it and false restores it
	{"minimized", .Boolean, 0, true},
	{"cursor", .Text, 0, true},       // the mouse cursor over it: arrow or none
	{"hovered", .Boolean, 0, false},  // whether the mouse is over it
	{"covered", .Boolean, 0, false},  // whether other windows hide it
}

// What can be read from a sound, and which of it `set` changes: the settings of `play` and `at`.
SOUND_PROPERTIES := [?]Property_Def{
	{"playing", .Boolean, 0, false}, // whether it is playing now
	{"at", .Number, 0, true},        // seconds from its start
	{"length", .Number, 0, false},   // how long it is, in seconds
	{"volume", .Number, 0, true},    // 0 to 100
	{"pan", .Number, 0, true},       // -100 left to 100 right
	{"speed", .Number, 0, true},     // 1 as recorded
	{"loop", .Boolean, 0, true},     // whether it starts again at its end
	{"pitch", .Number, 0, true},     // hertz: an instrument's, or middle C at the speed of a sound from a file
	{"note", .Number, 0, true},      // the same as a note number, 60 for middle C
}

// The file names `load` reads as sounds, by what they end with (in any case); every other name is a picture.
SOUND_EXTENSIONS := [?]string{".wav", ".flac", ".mp3", ".ogg", ".aiff", ".aif", ".aifc", ".opus", ".m4a", ".aac"}

// What a property gives, in words: "a number", "a vector of 2 numbers".
property_words :: proc(def: Property_Def) -> string {
	switch def.kind {
	case .Number:  return "a number"
	case .Text:    return "text"
	case .Boolean: return "true or false"
	case .Vector:  return "a vector of 2 numbers" if def.size == 2 else "a vector"
	case .Window:  return "a window"
	case .Image:   return "a picture"
	case .Sound:   return "a sound"
	case .None, .List, .Block, .Name, .Gradient, .Any, .Expr_Block, .Colour, .Paint, .Table, .Record: return "a value"
	}
	return "a value"
}

// `width`, `height`, `size` and `fps` are values and connecting words together, so they
// stay free to use as parameter names, and are read as values where a value is due.
FREE_AS_PARAMETERS := [?]string{"fps", "height", "size", "width"}

// Words only the settings of a window use, which stay free as names for anything
// else (a `ratio`, a `parent`, `visible`): the parser takes one for a connecting
// word only where a window call is due one.
WINDOW_FREE_WORDS := [?]string{
	"bordered", "cursor", "focusable", "focused", "grab", "largest", "maximized", "minimized", "modal", "parent", "ratio",
	"resizable", "smallest", "topmost", "visible",
}

// Words only the settings of a sound use (`play rain volume 40`, `set rain pan -50 speed 1.5`),
// which stay free as names in the same way: `speed` is a name many sketches have.
SOUND_FREE_WORDS := [?]string{"attack", "bend", "buffer", "channel", "decay", "note", "pan", "pitch", "port", "preset", "release", "speed", "sustain", "velocity", "vibrato", "volume"}

// An `on` event and what follows its name: `on key "space" [ ... ]`, `on mouse down [ ... ]`.
// `on w receive msg [ ... ]` is its own form, because a window comes first.
Event :: struct {
	name:   string, // lowercase; several words for `mouse down`
	params: []Kind,
	doc:    string,
}

EVENTS := []Event{
	{"key", {.Text}, "Runs when the named key goes down."},
	{"mouse down", {.Name}, "Runs when a mouse button goes down; name one to wait for it alone: `on mouse down right`."},
	{"mouse up", {.Name}, "Runs when a mouse button comes up; name one to wait for it alone: `on mouse up left`."},
	{"touch down", {}, "Runs when a finger touches the screen; `finger` is that finger: `finger.pos`, `finger.id`."},
	{"touch up", {}, "Runs when a finger leaves the screen; `finger` is that finger, where it was last."},
	{"midi down", {}, "Runs when a key of a MIDI keyboard goes down; `midi` is that key: `midi.note`, `midi.velocity`."},
	{"midi up", {}, "Runs when a key of a MIDI keyboard comes up; `midi.note` is the key."},
	{"midi control", {}, "Runs when a knob, fader or wheel of a MIDI controller moves; `midi.control` is which, `midi.value` where it is now, 0 to 100."},
	{"midi bend", {}, "Runs when the pitch wheel of a MIDI keyboard moves; `midi.bend` is where it is, -100 (all the way down) to 100 (all the way up), 0 in the middle."},
	{"midi program", {}, "Runs when an instrument is chosen on a MIDI keyboard; `midi.program` is its number, 0 to 127 (0 is a piano in General MIDI)."},
	{"midi pressure", {}, "Runs when a key of a MIDI keyboard is pressed harder once it is down (aftertouch); `midi.pressure` is how hard, 0 to 100, and `midi.note` the key, or 0 when it is the whole keyboard."},
	{"midi start", {}, "Runs when a MIDI sequencer or drum machine starts, or goes on after a stop."},
	{"midi stop", {}, "Runs when a MIDI sequencer or drum machine stops."},
	{"osc", {.Text}, "Runs when an OSC message arrives over the network, from a phone app, a music program or another sketch; `osc` is that message. Name an address to wait for it alone, and `*` and `?` stand for any text and any one character inside one part of it: `on osc \"/fader/*\"`. The first one starts listening on port 9000, or on the one `osc listen` chose."},
	{"udp", {.Number}, "Runs when a datagram arrives on a port, from another program or computer: `on udp 9000 [ print packet.text ]`. `packet` is that datagram. The sketch starts listening on the port when it starts, and one port can have several blocks."},
	{"tcp", {.Text}, "Runs for each line of text that arrives on a connection `tcp connect` or `tcp listen` made, named by its label: `on tcp \"chat\" [ print received.text ]`. `received` is that line, without its newline."},
	{"tcp open", {.Text}, "Runs when the connection of that label is made (`tcp connect`) or when a client comes in (`tcp listen`; `received.client` is its number): `on tcp open \"chat\" [ tcp send \"chat\" \"hello\" ]`."},
	{"tcp close", {.Text}, "Runs when a connection of that label ends, or could not be made; `received.text` says why: `on tcp close \"chat\" [ print received.text ]`."},
	{"websocket", {.Text}, "Runs for each message that arrives on a web socket `websocket connect` made, named by its label: `on websocket \"feed\" [ print received.text ]`. `received` is that message (a binary one comes as text too)."},
	{"websocket open", {.Text}, "Runs when the web socket of that label is open: `on websocket open \"feed\" [ websocket send \"feed\" \"hello\" ]`."},
	{"websocket close", {.Text}, "Runs when a web socket of that label closes, or could not be opened; `received.text` says why: `on websocket close \"feed\" [ print received.text ]`."},
	{"serial", {.Text}, "Runs for each line of text that arrives on a serial port `serial open` made, named by its label: `on serial \"uno\" [ print received.text ]`. `received` is that line, with `received.from` the port. A board's `Serial.println` sends a line."},
	{"serial open", {.Text}, "Runs when the serial port of that label is open: `on serial open \"uno\" [ serial send \"uno\" \"hello\" ]`."},
	{"serial close", {.Text}, "Runs when a serial port of that label closes, or could not be opened, or the board is unplugged; `received.text` says why: `on serial close \"uno\" [ print received.text ]`."},
	{"firmata open", {.Text}, "Runs when the board of that label has answered and told what its pins can do, which is when its pins can be used: `on firmata open \"uno\" [ pin \"uno\" 13 as output ]`."},
	{"firmata close", {.Text}, "Runs when the board of that label is disconnected, never answered (`received.text` says so: it needs StandardFirmata loaded) or was unplugged: `on firmata close \"uno\" [ print received.text ]`."},
	{"pin", {.Text, .Any}, "Runs when a pin of a board reads something new: `on pin \"uno\" 2 [ print \"the button\" ]`, or any pin of the board with the number left out. `received.number` is the new reading, as `pin \"uno\" 2` says it, `received.client` is the pin's number and `received.from` its name (\"13\" or \"A0\"). An analog input that does not move runs nothing."},
	{"press", {.Text}, "Runs when an action that `bind` made goes down, once for each press, whichever input did it: `on press \"jump\" [ ... ]`."},
	{"release", {.Text}, "Runs when an action that `bind` made comes up, which is when every input bound to it is up: `on release \"fire\" [ ... ]`."},
	{"enter", {.Any, .Any}, "Runs when the scene it is written in begins, after the one before it has left: `scene \"play\" [ on enter [ restart ] ]`. Outside every scene it runs each time any scene begins. With a zone and what may enter it, it runs when one of those shapes comes into the zone, a shape of the physics with `sensor: true`: `on enter goal balls [ score = score + 1 ]`, where `visitor` is the shape that came in and `balls` is one shape or a list of them."},
	{"leave", {.Any, .Any}, "Runs when the scene it is written in ends, before the next one begins: a place to tidy up. It cannot change scene itself. With a zone and what may leave it, it runs when one of those shapes goes out of the zone: `on leave goal balls [ print visitor.pos ]`, where `visitor` is the shape that went out."},
	{"resize", {}, "Runs when the window changes size."},
	{"move", {}, "Runs when the window moves."},
	{"focus", {}, "Runs when the window gains or loses focus."},
}

// The events whose text may be left out, so a `[` straight after the name starts the block and does
// not begin a list used as the text: `on osc [ ... ]` runs for every message, `on osc "/fader/*" [ ... ]`
// for the ones sent to matching addresses.
EVENTS_WITH_OPTIONAL_TEXT := [?]string{"osc", "enter", "leave", "pin"}

// What `every 2 seconds [ ... ]` and `every 10 frames [ ... ]` count in. The
// singular is for 1. These are positional, like connecting words: only the word
// after the number of `every` is a unit, so they stay free as names.
EVERY_UNITS := [?]string{"frame", "frames", "second", "seconds"}
