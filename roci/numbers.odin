// SPDX-License-Identifier: 0BSD
//
// The numbers in a line of text a device sent: an Arduino that prints `Serial.println(analogRead(A0))` sends "512", and one that prints
// several readings sends "512 17 1023" or "512,17,1023". `received.number` is the first and `received.numbers` all of them.
package roci

import "core:strconv"
import "core:strings"

// The numbers in a text, in order: it is cut at spaces, tabs, commas and semicolons, and each piece that is a number (a minus sign, digits and
// a point, or an exponent) is one; the pieces that are not, such as a name or a unit, are skipped. Made with the allocator given.
parse_numbers :: proc(text: string, allocator := context.allocator) -> []f64 {
	out := make([dynamic]f64, allocator)
	rest := text
	for len(rest) > 0 {
		cut := strings.index_any(rest, " \t,;\r\n")
		piece := rest if cut < 0 else rest[:cut]
		rest = "" if cut < 0 else rest[cut + 1:]
		if len(piece) == 0 {
			continue
		}
		if !is_plain_number(piece) {
			continue
		}
		if value, ok := strconv.parse_f64(piece); ok && value == value && value - value == 0 { // no "nan" or "inf"
			append(&out, value)
		}
	}
	return out[:]
}

// Whether a piece is written with only a sign, digits, a point and an exponent. Odin's own reader also takes `0x10` and `1_000`, which
// are text from a device, not numbers, and the same rule has to hold wherever the number is read.
@(private = "file")
is_plain_number :: proc(piece: string) -> bool {
	for c in transmute([]u8)piece {
		switch c {
		case '0' ..= '9', '+', '-', '.', 'e', 'E':
		case:
			return false
		}
	}
	return true
}
