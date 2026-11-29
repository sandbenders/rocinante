// SPDX-License-Identifier: 0BSD
package gfx

import "core:testing"

@(private = "file")
bounds :: proc(contours: [][][2]f64) -> (low, high: [2]f64) {
	low, high = {1e9, 1e9}, {-1e9, -1e9}
	for contour in contours {
		for p in contour {
			low = {min(low.x, p.x), min(low.y, p.y)}
			high = {max(high.x, p.x), max(high.y, p.y)}
		}
	}
	return
}

@(private = "file")
free_all_contours :: proc(contours: [][][2]f64) {
	for contour in contours {
		delete(contour)
	}
	delete(contours)
}

@(test)
test_a_letter_with_a_hole_has_a_contour_for_the_hole_and_one_with_a_dot_has_two_pieces :: proc(t: ^testing.T) {
	list := fresh()
	defer destroy(&list)
	set_font_size(&list, 100)
	o, _ := text_outlines(list.style, "o", 0, 0, 0)
	defer free_all_contours(o)
	testing.expect_value(t, len(o), 2) // the outside and the hole
	i, _ := text_outlines(list.style, "i", 0, 0, 0)
	defer free_all_contours(i)
	testing.expect_value(t, len(i), 2) // the stem and the dot
	space, missing := text_outlines(list.style, " ", 0, 0, 0)
	defer free_all_contours(space)
	testing.expect_value(t, len(space), 0)
	testing.expect(t, !missing, "a space has no glyph and is not a missing letter")
	// every contour has corners enough to be a shape, and none is the first repeated
	for contour in o {
		testing.expect(t, len(contour) >= 3)
		testing.expect(t, contour[0] != contour[len(contour) - 1])
	}
}

@(test)
test_the_letters_are_where_the_text_would_be_set_by_its_point_its_alignment_and_its_lines :: proc(t: ^testing.T) {
	list := fresh()
	defer destroy(&list)
	set_font_size(&list, 100)
	left, _ := text_outlines(list.style, "H", 50, 20, 0)
	defer free_all_contours(left)
	low, high := bounds(left)
	testing.expect(t, low.x >= 50 && high.x > low.x, "to the right of the point")
	testing.expect(t, low.y >= 20 && high.y <= 20 + 125, "from the top of the line down")
	// centered the same letter is half its width to the left
	set_align(&list, .Center)
	middle, _ := text_outlines(list.style, "H", 50, 20, 0)
	defer free_all_contours(middle)
	mlow, mhigh := bounds(middle)
	testing.expect(t, mlow.x < 50 && mhigh.x > 50, "the point is in the middle of it")
	set_align(&list, .Right)
	right, _ := text_outlines(list.style, "H", 50, 20, 0)
	defer free_all_contours(right)
	_, rhigh := bounds(right)
	testing.expect(t, rhigh.x <= 50 + 1, "it ends at the point")
	// a second line is lower, and a longer text is wider
	set_align(&list, .Left)
	two, _ := text_outlines(list.style, "H\nH", 50, 20, 0)
	defer free_all_contours(two)
	_, thigh := bounds(two)
	testing.expect(t, thigh.y > high.y + 50, "the second H is a line lower")
	wide, _ := text_outlines(list.style, "HH", 50, 20, 0)
	defer free_all_contours(wide)
	_, whigh := bounds(wide)
	testing.expect(t, whigh.x > high.x + 30, "the second letter is beside the first")
}

@(test)
test_a_bigger_letter_is_cut_into_more_pieces_and_a_letter_the_font_lacks_is_said :: proc(t: ^testing.T) {
	testing.expect(t, curve_pieces(10) < curve_pieces(100))
	testing.expect_value(t, curve_pieces(1), 4)
	testing.expect_value(t, curve_pieces(10000), 20)
	list := fresh()
	defer destroy(&list)
	set_font_size(&list, 20)
	small, _ := text_outlines(list.style, "o", 0, 0, 0)
	defer free_all_contours(small)
	set_font_size(&list, 200)
	large, _ := text_outlines(list.style, "o", 0, 0, 0)
	defer free_all_contours(large)
	testing.expect(t, len(large[0]) > len(small[0]), "more corners on a big letter")
	// a character Inter has no glyph for
	none, missing := text_outlines(list.style, "\U0001F600", 0, 0, 0)
	defer free_all_contours(none)
	testing.expect(t, missing)
	// a style whose font does not exist reads nothing
	broken := list.style
	broken.font = 60000
	nothing, gone := text_outlines(broken, "o", 0, 0, 0)
	testing.expect(t, nothing == nil && !gone)
}
