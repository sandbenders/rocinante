// SPDX-License-Identifier: 0BSD
package gfx

import "core:fmt"
import "core:testing"

@(private = "file")
drawing_of :: proc(body: string, width := 10, height := 10) -> Svg_Drawing {
	text := tprint_svg(body, width, height)
	d, _ := svg_read(transmute([]u8)text)
	return d
}

@(private = "file")
tprint_svg :: proc(body: string, width, height: int) -> string {
	return fmt.tprintf(`<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d">%s</svg>`, width, height, width, height, body)
}

@(test)
test_a_rectangle_pushed_back_is_two_faces_and_four_walls :: proc(t: ^testing.T) {
	d := drawing_of(`<rect width="10" height="10" fill="#ff0000"/>`)
	defer svg_destroy(&d)
	data, ok := svg_solid_data(&d, {100, 200}, {10, 10}, 4)
	defer model_data_destroy(&data)
	testing.expect(t, ok)
	testing.expect_value(t, len(data.indices), 36) // two triangles for each face, two for each of four walls
	testing.expect_value(t, data.low, [3]f32{100, 200, -2})
	testing.expect_value(t, data.high, [3]f32{110, 210, 2})
	testing.expect_value(t, len(data.parts), 1)
	for vertex in data.vertices {
		testing.expect_value(t, vertex.colour, [4]u8{255, 0, 0, 255}) // the shape's own color
	}
	// the faces look straight out, front and back, and the four walls look away from the middle
	front, back, left, right, top, bottom := 0, 0, 0, 0, 0, 0
	for vertex in data.vertices {
		switch vertex.normal {
		case {0, 0, 1}:  front += 1
		case {0, 0, -1}: back += 1
		case {-1, 0, 0}: left += 1
		case {1, 0, 0}:  right += 1
		case {0, -1, 0}: top += 1
		case {0, 1, 0}:  bottom += 1
		case: testing.expectf(t, false, "a normal that points nowhere in particular: %v", vertex.normal)
		}
	}
	testing.expect(t, front == 4 && back == 4 && left == 4 && right == 4 && top == 4 && bottom == 4, "four corners for each face")
}

@(test)
test_a_hole_in_a_shape_is_a_hole_in_the_solid_with_its_wall_facing_into_it :: proc(t: ^testing.T) {
	// a square with a square hole, the hole wound the other way as an even-odd path may be
	d := drawing_of(`<path fill-rule="evenodd" fill="#00ff00" d="M0 0 H20 V20 H0 Z M5 5 H15 V15 H5 Z"/>`, 20, 20)
	defer svg_destroy(&d)
	data, ok := svg_solid_data(&d, {0, 0}, {20, 20}, 2)
	defer model_data_destroy(&data)
	testing.expect(t, ok)
	// the outside walls look out and the hole's look in, towards its middle at 10, 10
	for vertex in data.vertices {
		if vertex.normal.z != 0 {
			continue
		}
		on_outside := vertex.position.x == 0 || vertex.position.x == 20 || vertex.position.y == 0 || vertex.position.y == 20
		toward := [2]f32{10 - vertex.position.x, 10 - vertex.position.y}
		facing_in := toward.x * vertex.normal.x + toward.y * vertex.normal.y > 0
		testing.expectf(t, facing_in != on_outside, "a wall at %v faces %v", vertex.position, vertex.normal)
	}
	// the faces are the ring: eight triangles, in front and behind, and eight walls of two triangles
	testing.expect_value(t, len(data.indices), (8 * 2 + 8 * 2) * 3)
}

@(test)
test_a_shape_drawn_later_is_a_little_nearer_and_what_cannot_be_filled_is_left_out :: proc(t: ^testing.T) {
	d := drawing_of(`<rect width="10" height="10" fill="#ff0000"/><rect x="2" y="2" width="6" height="6" fill="#0000ff"/><rect width="4" height="4" fill="none" stroke="#000"/><rect width="3" height="3" fill="#00ff00" fill-opacity="0"/>`)
	defer svg_destroy(&d)
	data, ok := svg_solid_data(&d, {0, 0}, {10, 10}, 10)
	defer model_data_destroy(&data)
	testing.expect(t, ok)
	// two shapes: the stroke only and the invisible fill are not solid
	testing.expect_value(t, len(data.indices), 2 * 36)
	front_of :: proc(data: ^Model_Data, colour: [4]u8) -> f32 {
		best := f32(-1e9)
		for v in data.vertices {
			if v.colour == colour && v.normal.z == 1 {
				best = max(best, v.position.z)
			}
		}
		return best
	}
	red, blue := front_of(&data, {255, 0, 0, 255}), front_of(&data, {0, 0, 255, 255})
	testing.expect(t, red >= 5 && red < 5.5, "the first is at the front of the depth, or a little past it")
	testing.expect(t, blue > red, "the second is nearer")
	testing.expect(t, blue - 5 <= 10 * 0.25, "and never past a quarter of the depth, however many shapes")
}

@(test)
test_the_solid_is_stretched_to_the_size_and_placed_at_the_point_and_nothing_else_makes_one :: proc(t: ^testing.T) {
	d := drawing_of(`<rect width="10" height="10" fill="#ff0000"/>`)
	defer svg_destroy(&d)
	data, _ := svg_solid_data(&d, {-5, 7}, {30, 20}, 6)
	defer model_data_destroy(&data)
	testing.expect_value(t, data.low, [3]f32{-5, 7, -3})
	testing.expect_value(t, data.high, [3]f32{25, 27, 3})
	// no depth, no size, nothing to fill, or no drawing: no solid
	for depth in ([]f64{0, -1}) {
		_, made := svg_solid_data(&d, {0, 0}, {10, 10}, depth)
		testing.expectf(t, !made, "a depth of %v makes a solid", depth)
	}
	_, flat := svg_solid_data(&d, {0, 0}, {0, 10}, 4)
	testing.expect(t, !flat, "a width of 0")
	_, missing := svg_solid_data(nil, {0, 0}, {10, 10}, 4)
	testing.expect(t, !missing)
	strokes := drawing_of(`<rect width="4" height="4" fill="none" stroke="#000"/>`)
	defer svg_destroy(&strokes)
	_, hollow := svg_solid_data(&strokes, {0, 0}, {10, 10}, 4)
	testing.expect(t, !hollow, "a drawing of outlines only has nothing to push back")
}

@(test)
test_a_solid_is_kept_under_its_key_and_made_again_when_anything_about_it_changes :: proc(t: ^testing.T) {
	defer models_stop()
	d := drawing_of(`<rect width="10" height="10" fill="#ff0000"/>`)
	defer svg_destroy(&d)
	first := svg_solid_keep("svg:test", &d, {0, 0}, {10, 10}, 4)
	again := svg_solid_keep("svg:test", &d, {0, 0}, {10, 10}, 4)
	testing.expect(t, first != 0)
	testing.expect_value(t, first, again)
	base := svg_solid_hash(&d, {0, 0}, {10, 10}, 4)
	testing.expect(t, base != svg_solid_hash(&d, {1, 0}, {10, 10}, 4), "placed elsewhere")
	testing.expect(t, base != svg_solid_hash(&d, {0, 0}, {20, 10}, 4), "stretched")
	testing.expect(t, base != svg_solid_hash(&d, {0, 0}, {10, 10}, 5), "deeper")
	other := drawing_of(`<rect width="10" height="10" fill="#00ff00"/>`)
	defer svg_destroy(&other)
	testing.expect(t, base != svg_solid_hash(&other, {0, 0}, {10, 10}, 4), "another color")
	changed := svg_solid_keep("svg:test", &other, {0, 0}, {10, 10}, 4)
	testing.expect(t, changed != 0)
	testing.expect_value(t, svg_solid_keep("svg:none", &d, {0, 0}, {10, 10}, 0), Model_Id(0))
}
