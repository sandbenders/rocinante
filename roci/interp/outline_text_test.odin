// SPDX-License-Identifier: 0BSD
package interp

import "core:testing"

import "../"

@(test)
test_outline_of_a_text_is_a_list_of_contours_one_for_each_outside_and_hole :: proc(t: ^testing.T) {
	p := run_text(t, `o = outline "o" at 10 20 size 100
print (count o)
print (count (item 1 of o) > 8)
i = outline "i" size 100
print (count i)
none = outline "" size 100
print (count none)
spaces = outline "   " size 100
print (count spaces)
`)
	defer finish(p)
	testing.expect_value(t, printed(p), "2\ntrue\n2\n0\n0")
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_the_letters_are_set_at_the_point_in_the_size_and_alignment_asked_for :: proc(t: ^testing.T) {
	p := run_text(t, `learn left_of letters [
  low = 99999
  for each part in letters [
    for each corner in part [ low = min low corner.x ]
  ]
  give low
]
learn top_of letters [
  low = 99999
  for each part in letters [
    for each corner in part [ low = min low corner.y ]
  ]
  give low
]
learn wide letters [
  low = 99999
  high = -99999
  for each part in letters [
    for each corner in part [
      low = min low corner.x
      high = max high corner.x
    ]
  ]
  give high - low
]
plain = outline "H" at 50 20 size 100
print ((left_of plain) >= 50)
print ((top_of plain) >= 20)
big = outline "H" at 50 20 size 200
print ((wide big) > (wide plain) * 1.8)
middle = outline "H" at 50 20 size 100 align center
print ((left_of middle) < 50)
two = outline "H\\nH" at 0 0 size 100
print ((top_of two) < 60)
wrapped = outline "HH HH" at 0 0 size 100 width 120
single = outline "HH HH" at 0 0 size 100
print ((count wrapped) is (count single))
print ((top_of wrapped) < 60)
`)
	defer finish(p)
	testing.expect_value(t, printed(p), "true\ntrue\ntrue\ntrue\ntrue\ntrue\ntrue")
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_the_letters_of_a_font_the_sketch_does_not_have_are_said_and_a_picture_outline_is_unchanged :: proc(t: ^testing.T) {
	p := run_text(t, `o = outline "o" size 50 font "No Such Font"
print (count o > 0)
`)
	defer finish(p)
	testing.expect(t, len(p.errors) > 0, "a font that is not there is said")
	// an outline of a picture is still a list of corners
	q := run_text(t, `photo = picture from [ white white white white ] size 2 2
corners = outline photo size 20 20
print (count corners > 2)
`)
	defer finish(q)
	testing.expect_value(t, printed(q), "true")
}

@(test)
test_the_letters_example_fills_a_word_and_a_wobbling_word_and_lights_the_letters_the_ball_touches :: proc(t: ^testing.T) {
	p := run_text(t, example_text("letters"), 2)
	defer finish(p)
	testing.expect_value(t, len(p.errors), 0)
	// the shapes of the two words are drawn: one command for each polygon, and the ball
	first := len(roci.commands_snapshot(first_window()))
	testing.expect(t, first >= 3, "two words and the ball")
}
