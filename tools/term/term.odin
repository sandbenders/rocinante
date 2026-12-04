// SPDX-License-Identifier: 0BSD
//
// Coloured terminal output for the build script and `roci` (output is for people). Colour is on only when the stream is a terminal, the
// terminal can show it and NO_COLOR is not set (Odin's core:terminal decides
// the last two); piped output, files and pipelines stay plain text, and the
// words are the same either way, so nothing depends on colour to be understood.
package term

import "core:fmt"
import "core:os"
import "core:strings"
import "core:terminal"
import "core:terminal/ansi"

Style :: enum {
	Bold,
	Dim,
	Red,
	Green,
	Yellow,
	Blue,
	Cyan,
	Bold_Red,
	Bold_Green,
	Bold_Cyan,
}

// Set once by `setup`, before any other thread starts, and only read after.
out_colour: bool
err_colour: bool

// Decides colour for standard output and standard error separately, since one
// can be piped while the other is a terminal.
setup :: proc() {
	out_colour = colour_for(os.stdout)
	err_colour = colour_for(os.stderr)
}

colour_for :: proc(f: ^os.File) -> bool {
	return terminal.color_enabled && terminal.is_terminal(f)
}

code :: proc(style: Style) -> string {
	switch style {
	case .Bold: return "1"
	case .Dim: return "2"
	case .Red: return ansi.FG_RED
	case .Green: return ansi.FG_GREEN
	case .Yellow: return ansi.FG_YELLOW
	case .Blue: return ansi.FG_BLUE
	case .Cyan: return ansi.FG_CYAN
	case .Bold_Red: return "1;" + ansi.FG_RED
	case .Bold_Green: return "1;" + ansi.FG_GREEN
	case .Bold_Cyan: return "1;" + ansi.FG_CYAN
	}
	return ansi.RESET
}

// Wraps text in the style's escape codes when `on`, and returns it untouched
// otherwise. The result lives in the temp allocator.
paint :: proc(text: string, style: Style, on: bool) -> string {
	if !on || text == "" {
		return text
	}
	return fmt.tprintf(ansi.CSI + "%s" + ansi.SGR + "%s" + ansi.CSI + ansi.RESET + ansi.SGR, code(style), text)
}

// `paint` for text going to standard output and standard error.
out :: proc(text: string, style: Style) -> string {
	return paint(text, style, out_colour)
}

err :: proc(text: string, style: Style) -> string {
	return paint(text, style, err_colour)
}

// `report` for what goes to standard error.
err_report :: proc(text: string, failed: bool) -> string {
	return report(text, failed, err_colour)
}

// Pads to a width before painting, because escape codes would count as
// characters. Text longer than the width is not cut. The width counts characters,
// not bytes, so a name with accents lines up.
pad :: proc(text: string, width: int) -> string {
	n := strings.rune_count(text)
	if n >= width {
		return text
	}
	return fmt.tprintf("%s%*s", text, width - n, "")
}

// Emoji marks for results. They follow the colour switch: a terminal that shows
// colour shows them, and piped output and logs stay plain text.
Icon :: enum {
	Ok,
	Cannot,
	Missing,
}

// The icon and a space, or nothing when `on` is false.
icon :: proc(i: Icon, on: bool) -> string {
	if !on {
		return ""
	}
	switch i {
	case .Ok: return "✅ "
	case .Cannot: return "🚫 "
	case .Missing: return "❌ "
	}
	return ""
}

out_icon :: proc(i: Icon) -> string {
	return icon(i, out_colour)
}

err_icon :: proc(i: Icon) -> string {
	return icon(i, err_colour)
}

// The part of an error message one of its lines is, so `message` here and the
// documentation site paint a message the same way.
Message_Part :: enum {
	Plain,
	Title,     // `── I don't know the word "x" ───── sketch.roci:1:1`
	Warning,   // a title that starts `── Warning:`
	Hint,      // a title that starts `── Hint:`
	Carets,    // `  │   ^^^^`, under the source line
	Example,   // a line indented four spaces: a line that would work
	Labelled,  // `Did you mean:  circle ...`: a label, then a line that would work
}

// What one line of a message is; for a labelled line, `label_end` is just after its colon.
message_part :: proc(line: string) -> (part: Message_Part, label_end: int) {
	trimmed := strings.trim_left_space(line)
	switch {
	case strings.has_prefix(line, "── Warning:"):
		return .Warning, 0
	case strings.has_prefix(line, "── Hint:"):
		return .Hint, 0
	case strings.has_prefix(line, "── "):
		return .Title, 0
	case is_caret_line(line):
		return .Carets, 0
	case strings.has_prefix(line, "    ") && trimmed != "":
		return .Example, 0
	case strings.contains(line, ":  ") && !strings.contains(line, "│"):
		return .Labelled, strings.index(line, ":  ") + 1
	}
	return .Plain, 0
}

// Paints an error message as `roci` writes it (a title line of dashes, the source
// line with its carets, an explanation and an example) so the parts can be told
// apart: the title in bold red (yellow for a warning, cyan for a hint), the carets
// in red, the label of the example in green and the example itself in green. The
// words are the same with or without colour, which is how pipes and the pipelines
// see them.
message :: proc(text: string, on: bool) -> string {
	if !on {
		return text
	}
	b := strings.builder_make(context.temp_allocator)
	for line, i in strings.split_lines(text, context.temp_allocator) {
		if i > 0 {
			strings.write_string(&b, "\n")
		}
		part, label_end := message_part(line)
		switch part {
		case .Title:    strings.write_string(&b, paint(line, .Bold_Red, true))
		case .Warning:  strings.write_string(&b, paint(line, .Yellow, true))
		case .Hint:     strings.write_string(&b, paint(line, .Cyan, true))
		case .Carets:   strings.write_string(&b, paint(line, .Red, true))
		case .Example:  strings.write_string(&b, paint(line, .Green, true))
		case .Labelled:
			strings.write_string(&b, paint(line[:label_end], .Bold_Green, true))
			strings.write_string(&b, paint(line[label_end:], .Green, true))
		case .Plain:    strings.write_string(&b, line)
		}
	}
	return strings.to_string(b)
}


// Paints what a command wrote to standard error, the way `doctor` paints its list: one line says what went wrong or what is asked (bold
// red after a failure, yellow for a note, with the mark in front), a line that is a command to type is cyan, and the rest stays in the
// terminal's own colour, so a usage text or a long explanation is never a block of red. Text that holds escape codes was painted by
// whoever wrote it (a sketch's error message, a line with its own mark) and is left as it is; with `on` false the text is untouched.
report :: proc(text: string, failed: bool, on: bool) -> string {
	if !on || text == "" || strings.contains(text, "\x1b") {
		return text
	}
	b := strings.builder_make(context.temp_allocator)
	headline_done := false
	lines := strings.split_lines(text, context.temp_allocator)
	for line, i in lines {
		if i > 0 {
			strings.write_string(&b, "\n")
		}
		switch {
		case strings.trim_space(line) == "":
		case !headline_done:
			headline_done = true
			if failed {
				strings.write_string(&b, icon(.Cannot, true))
				strings.write_string(&b, paint(line, .Bold_Red, true))
			} else {
				strings.write_string(&b, paint(line, .Yellow, true))
				continue
			}
			continue
		case strings.has_prefix(strings.trim_left_space(line), "roci "):
			strings.write_string(&b, usage_line(line))
			continue
		}
		strings.write_string(&b, line)
	}
	return strings.to_string(b)
}

// A line of a usage text that starts with a command to type (`  roci check [file]     read a sketch`): the command in cyan, up to the
// run of spaces before its explanation, which stays in the terminal's colour; a line with no such gap is a command all through.
// Always painted: callers choose `usage` or `report` for the stream, which say when colour is on.
@(private)
usage_line :: proc(line: string) -> string {
	start := len(line) - len(strings.trim_left_space(line))
	gap := strings.index(line[start:], "  ")
	if gap < 0 {
		return paint(line, .Cyan, true)
	}
	return strings.concatenate({line[:start], paint(line[start:start + gap], .Cyan, true), line[start + gap:]}, context.temp_allocator)
}

// A usage text for standard output: the commands to type in cyan, the rest as written.
usage :: proc(text: string, on: bool) -> string {
	if !on || text == "" {
		return text
	}
	b := strings.builder_make(context.temp_allocator)
	for line, i in strings.split_lines(text, context.temp_allocator) {
		if i > 0 {
			strings.write_string(&b, "\n")
		}
		if strings.has_prefix(strings.trim_left_space(line), "roci ") {
			strings.write_string(&b, usage_line(line))
		} else {
			strings.write_string(&b, line)
		}
	}
	return strings.to_string(b)
}

out_usage :: proc(text: string) -> string {
	return usage(text, out_colour)
}

// The line under the source line that points at it: `  │   ^^^^`.
@(private)
is_caret_line :: proc(line: string) -> bool {
	bar := strings.index(line, "│")
	return bar >= 0 && strings.has_prefix(strings.trim_left_space(line[bar + len("│"):]), "^")
}

// Whether standard output is a terminal, even when colour is off: a line meant for people at a screen is written only then.
out_is_terminal :: proc() -> bool {
	return terminal.is_terminal(os.stdout)
}

// Whether standard input is a terminal, so a question has someone to ask.
in_terminal :: proc() -> bool {
	return terminal.is_terminal(os.stdin)
}
