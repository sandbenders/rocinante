package gfx

import "core:testing"
import "../maths"

@(private = "file")
two_colours :: proc() -> Gradient {
	g, _ := gradient_make([]maths.Colour{{255, 0, 0, 255}, {0, 0, 255, 255}})
	return g
}

@(test)
test_a_gradient_picture_has_the_first_color_at_the_bottom_and_the_last_at_the_top :: proc(t: ^testing.T) {
	defer images_stop()
	g := two_colours()
	id, ok := solid_gradient_picture(g)
	testing.expect(t, ok)
	data := image_data(id)
	testing.expect(t, data != nil)
	testing.expect_value(t, data.width, SOLID_GRADIENT_ROWS) // square: see the note on `SOLID_GRADIENT_ROWS`
	testing.expect_value(t, data.height, SOLID_GRADIENT_ROWS)
	// row 0 is the top of the solid: the last color; the last row is its bottom: the first
	testing.expect_value(t, [4]u8{data.pixels[0], data.pixels[1], data.pixels[2], data.pixels[3]}, [4]u8{0, 0, 255, 255})
	last := (SOLID_GRADIENT_ROWS - 1) * SOLID_GRADIENT_ROWS * 4
	testing.expect_value(t, [4]u8{data.pixels[last], data.pixels[last + 1], data.pixels[last + 2], data.pixels[last + 3]}, [4]u8{255, 0, 0, 255})
	// the columns of a row are the same, and the middle is a mix
	middle := (SOLID_GRADIENT_ROWS / 2) * SOLID_GRADIENT_ROWS * 4
	testing.expect_value(t, data.pixels[middle], data.pixels[middle + 4])
	testing.expect_value(t, data.pixels[middle], data.pixels[middle + (SOLID_GRADIENT_ROWS - 1) * 4])
	testing.expect(t, data.pixels[middle] > 60 && data.pixels[middle] < 200, "red is partly there half way")
}

@(test)
test_a_gradient_is_made_a_picture_once_and_the_empty_one_is_none :: proc(t: ^testing.T) {
	defer images_stop()
	g := two_colours()
	first, _ := solid_gradient_picture(g)
	second, _ := solid_gradient_picture(g)
	testing.expect_value(t, first, second)
	testing.expect_value(t, solid_gradient_pictures_kept(), 1)
	other, _ := gradient_make([]maths.Colour{{0, 255, 0, 255}, {255, 255, 255, 255}})
	third, _ := solid_gradient_picture(other)
	testing.expect(t, third != first)
	testing.expect_value(t, solid_gradient_pictures_kept(), 2)
	_, made := solid_gradient_picture(Gradient{})
	testing.expect(t, !made, "a gradient of no colors makes nothing")
}

@(test)
test_the_gradient_pictures_are_made_again_when_the_store_of_pictures_was_emptied :: proc(t: ^testing.T) {
	g := two_colours()
	before, _ := solid_gradient_picture(g)
	images_stop()
	defer images_stop()
	testing.expect(t, image_data(before) == nil, "the old number names nothing")
	after, made := solid_gradient_picture(g)
	testing.expect(t, made && image_data(after) != nil)
	testing.expect_value(t, solid_gradient_pictures_kept(), 1)
}

@(test)
test_gradients_that_are_not_used_any_more_are_let_go_when_many_are_kept :: proc(t: ^testing.T) {
	defer images_stop()
	for i in 0 ..< SOLID_GRADIENTS_KEPT {
		g, _ := gradient_make([]maths.Colour{{f32(i), 0, 0, 255}, {0, 0, f32(i), 255}})
		_, made := solid_gradient_picture(g)
		testing.expect(t, made)
	}
	testing.expect_value(t, solid_gradient_pictures_kept(), SOLID_GRADIENTS_KEPT)
	// a long time passes: the next new gradient finds the old ones stale and lets them go
	for _ in 0 ..< SOLID_GRADIENT_STALE_FRAMES + 2 {
		images_tick()
	}
	fresh, _ := gradient_make([]maths.Colour{{9, 9, 9, 255}, {200, 200, 9, 255}})
	_, made := solid_gradient_picture(fresh)
	testing.expect(t, made)
	testing.expect_value(t, solid_gradient_pictures_kept(), 1)
	// while ones that are in use stay
	for i in 0 ..< SOLID_GRADIENTS_KEPT {
		g, _ := gradient_make([]maths.Colour{{f32(100 + i), 0, 0, 255}, {0, 0, f32(i), 255}})
		_, _ = solid_gradient_picture(g)
	}
	testing.expect(t, solid_gradient_pictures_kept() > 1, "recent ones are not let go")
}

@(test)
test_the_side_faces_of_a_box_have_the_picture_upright :: proc(t: ^testing.T) {
	meshes := build_shape_meshes()
	defer shape_meshes_destroy(&meshes)
	range := meshes.ranges[.Box]
	for i in range.first_index ..< range.first_index + range.index_count {
		vertex := meshes.mesh.vertices[meshes.mesh.indices[i]]
		if vertex.normal.y != 0 {
			continue
		}
		// the solid's y grows down the screen, so the top of a side is the top of the picture: v follows the height as the sphere's does
		testing.expect_value(t, vertex.uv.y, vertex.position.y + 0.5)
		// and a face has the whole width of the picture across it, from outside left to right
		across := vertex.position.x * vertex.normal.z - vertex.position.z * vertex.normal.x
		testing.expect_value(t, vertex.uv.x, 0.5 + across)
	}
}
