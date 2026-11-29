// SPDX-License-Identifier: 0BSD
//
// The letters of a text as shapes: each contour of each glyph as a list of corners, in the window's own coordinates, so a sketch can
// fill them with a gradient or a picture (`polygon`), move their corners one by one, or hold them as a shape for collision. The
// text is laid out as `typeset` does for the window (its lines, its size, its alignment and its leading) and the outlines are
// the font file's own (`truetype.odin`, which the PDF writer reads too), so what is read is what a PDF would draw: no kerning
// or shaping, and a font whose outlines are in a `CFF` table (many `.otf` files) is not read.
package gfx

import "core:mem"

// How many straight pieces a curve of a letter is cut into, for a text of this size in pixels: more for a bigger one, so a large
// letter stays round and a small one is not made of hundreds of corners.
curve_pieces :: proc(font_size: f32) -> int {
	return clamp(int(font_size / 10) + 3, 4, 20)
}

// The contours of the letters of `content` set with the style `st`, its first line's top at (x, y), the lines broken where the text
// breaks them and, when `wrap` is above 0, where a line would be wider than that. Each contour is a list of corners without the first
// repeated at the end. `missing` says a letter had no glyph in the font (a space has none and is not missing). Nothing, and not
// missing, for a style whose font cannot be read.
text_outlines :: proc(st: Style, content: string, x, y, wrap: f32, allocator := context.allocator) -> (contours: [][][2]f64, missing: bool) {
	if !fonts_start() || int(st.font) >= len(fonts.faces) {
		return nil, false
	}
	font, ok := ttf_open(fonts.faces[st.font].data, fonts.faces[st.font].index)
	if !ok {
		return nil, false
	}
	made := make([dynamic][][2]f64, allocator)
	lines := text_lines(Command{style = st}, content, wrap)
	ascent, line_height := font_vertical(st)
	scale := st.font_size / f32(font.units)
	pieces := curve_pieces(st.font_size)
	outline := make([dynamic]Outline_Segment, context.temp_allocator)
	for line, row in lines {
		line_width := f32(ttf_text_width(font, line)) * scale
		left := x
		switch st.align {
		case .Left:
		case .Center: left -= line_width / 2
		case .Right: left -= line_width
		}
		baseline := y + ascent + f32(row) * line_height
		pen := f32(0)
		for r in line {
			glyph := ttf_glyph(font, r)
			if glyph == 0 && r != ' ' {
				missing = true
			} else {
				clear(&outline)
				ttf_outline(font, glyph, &outline)
				flatten_glyph(&made, outline[:], left + pen * scale, baseline, scale, pieces, allocator)
			}
			pen += f32(ttf_advance(font, glyph))
		}
	}
	return made[:], missing
}

// A glyph's contours cut into straight pieces, its origin at (x, baseline), scaled down from font units, y down.
@(private = "file")
flatten_glyph :: proc(into: ^[dynamic][][2]f64, outline: []Outline_Segment, x, baseline, scale: f32, pieces: int, allocator := context.allocator) {
	contour := make([dynamic][2]f64, context.temp_allocator)
	spot :: proc(x, baseline, scale, sx, sy: f32) -> [2]f64 {
		return {f64(x + sx * scale), f64(baseline - sy * scale)}
	}
	finish :: proc(into: ^[dynamic][][2]f64, contour: ^[dynamic][2]f64, allocator: mem.Allocator) {
		// the last corner is the first again when a contour was closed by drawing back to its start: it is the same corner
		if len(contour) > 1 && contour[0] == contour[len(contour) - 1] {
			resize(contour, len(contour) - 1)
		}
		if len(contour) >= 3 {
			kept := make([][2]f64, len(contour), allocator)
			copy(kept, contour[:])
			append(into, kept)
		}
		clear(contour)
	}
	cur_x, cur_y: f32 // in font units
	for s in outline {
		switch s.op {
		case .Move:
			finish(into, &contour, allocator)
			append(&contour, spot(x, baseline, scale, s.x, s.y))
			cur_x, cur_y = s.x, s.y
		case .Line:
			append(&contour, spot(x, baseline, scale, s.x, s.y))
			cur_x, cur_y = s.x, s.y
		case .Quad:
			for i in 1 ..= pieces {
				t := f32(i) / f32(pieces)
				u := 1 - t
				px := u * u * cur_x + 2 * u * t * s.cx + t * t * s.x
				py := u * u * cur_y + 2 * u * t * s.cy + t * t * s.y
				append(&contour, spot(x, baseline, scale, px, py))
			}
			cur_x, cur_y = s.x, s.y
		case .Close:
			finish(into, &contour, allocator)
		}
	}
	finish(into, &contour, allocator)
}
