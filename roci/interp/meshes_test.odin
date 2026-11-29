// SPDX-License-Identifier: 0BSD
package interp

import "core:testing"

import "../"
import "../gfx"

TRIANGLE_SKETCH :: "tris = [ { 0, 0, 0 } { 10, 0, 0 } { 0, 10, 0 } ]\n"

@(test)
test_a_mesh_is_drawn_flat_shaded_in_the_fill_under_the_transform :: proc(t: ^testing.T) {
	p := run_text(t, TRIANGLE_SKETCH + "draw [\n  fill red\n  move 5 6 7\n  mesh tris\n]\n", 2)
	defer finish(p)
	items := roci.scene_items(first_window())
	if !testing.expect_value(t, len(items), 1) {return}
	testing.expect_value(t, items[0].shape, gfx.Shape3.Model)
	testing.expect_value(t, items[0].colour, [4]f32{1, 0, 0, 1})
	testing.expect_value(t, items[0].model[0][3], 5)
	testing.expect_value(t, items[0].model[2][3], 7)
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_a_wireframe_is_tubes_and_balls_as_wide_as_the_thickness :: proc(t: ^testing.T) {
	p := run_text(t, TRIANGLE_SKETCH + "draw [\n  fill lime\n  thickness 2\n  mesh tris as wireframe\n]\n", 2)
	defer finish(p)
	cylinders, spheres := 0, 0
	for item in roci.scene_items(first_window()) {
		#partial switch item.shape {
		case .Cylinder:
			cylinders += 1
			testing.expect_value(t, item.colour, [4]f32{0, 1, 0, 1})
			width := item.model[0][0] * item.model[0][0] + item.model[1][0] * item.model[1][0] + item.model[2][0] * item.model[2][0]
			testing.expect(t, abs(width - 4) < 1e-3, "two across")
		case .Sphere:
			spheres += 1
		}
	}
	testing.expect_value(t, cylinders, 3)
	testing.expect_value(t, spheres, 3)
}

@(test)
test_a_mesh_drawn_every_frame_from_the_same_list_is_made_once :: proc(t: ^testing.T) {
	p := run_text(t, TRIANGLE_SKETCH + "draw [\n  fill red\n  mesh tris\n]\n", 3)
	defer finish(p)
	id := roci.scene_items(first_window())[0].model_id
	for _ in 0 ..< 3 {
		roci.step()
	}
	testing.expect_value(t, gfx.model_version(id), 1)
}

@(test)
test_a_mesh_that_changes_takes_the_place_of_the_one_before_it :: proc(t: ^testing.T) {
	p := run_text(t, "draw [\n  fill red\n  wide = 10 + frame\n  mesh [ { 0, 0, 0 } { wide, 0, 0 } { 0, 10, 0 } ]\n]\n", 2)
	defer finish(p)
	id := roci.scene_items(first_window())[0].model_id
	before := gfx.model_version(id)
	roci.step()
	roci.step()
	items := roci.scene_items(first_window())
	testing.expect_value(t, len(items), 1)
	testing.expect_value(t, items[0].model_id, id) // the same call, the same place
	testing.expect_value(t, gfx.model_version(id), before + 2)
}

@(test)
test_one_call_that_draws_several_meshes_in_a_loop_makes_each_its_own :: proc(t: ^testing.T) {
	p := run_text(t, "draw [\n  fill red\n  for i from 1 to 3 [\n    mesh [ { 0, 0, 0 } { i * 10, 0, 0 } { 0, 10, 0 } ]\n  ]\n]\n", 2)
	defer finish(p)
	items := roci.scene_items(first_window())
	if !testing.expect_value(t, len(items), 3) {return}
	testing.expect(t, items[0].model_id != items[1].model_id && items[1].model_id != items[2].model_id, "three meshes")
	versions := gfx.model_version(items[0].model_id)
	roci.step()
	roci.step()
	testing.expect_value(t, gfx.model_version(items[0].model_id), versions) // they are not sent again while they stay the same
}

@(test)
test_a_list_that_is_no_triangle_or_a_mesh_with_no_fill_draws_nothing :: proc(t: ^testing.T) {
	p := run_text(t, "draw [\n  fill red\n  mesh [ { 0, 0, 0 } { 1, 0, 0 } ]\n  mesh []\n  no fill\n  mesh [ { 0, 0, 0 } { 1, 0, 0 } { 0, 1, 0 } ]\n]\n", 2)
	defer finish(p)
	testing.expect_value(t, len(roci.scene_items(first_window())), 0)
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_corners_of_two_numbers_are_read_with_a_z_of_0 :: proc(t: ^testing.T) {
	// a vector of two numbers has no z, which reads as 0
	p := run_text(t, "draw [\n  fill red\n  mesh [ { 0, 0 } { 1, 0 } { 0, 1 } ]\n]\n", 2)
	defer finish(p)
	testing.expect_value(t, len(roci.scene_items(first_window())), 1)
}

@(test)
test_a_mesh_takes_a_color_for_each_corner_which_multiplies_the_fill :: proc(t: ^testing.T) {
	p := run_text(t, TRIANGLE_SKETCH + "draw [\n  fill white\n  mesh tris colors [ red lime blue ]\n]\n", 2)
	defer finish(p)
	items := roci.scene_items(first_window())
	if !testing.expect_value(t, len(items), 1) {return}
	data := gfx.model_data(items[0].model_id)
	if !testing.expect(t, data != nil) {return}
	testing.expect_value(t, data.vertices[0].colour, [4]u8{255, 0, 0, 255})
	testing.expect_value(t, data.vertices[1].colour, [4]u8{0, 255, 0, 255})
	testing.expect_value(t, data.vertices[2].colour, [4]u8{0, 0, 255, 255})
	testing.expect_value(t, items[0].colour, [4]f32{1, 1, 1, 1}) // the fill is what they multiply
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_a_mesh_takes_faces_by_number_and_a_place_on_the_picture_for_each_corner :: proc(t: ^testing.T) {
	text := `quad = [ { 0, 0, 0 } { 10, 0, 0 } { 10, 10, 0 } { 0, 10, 0 } ]
board = picture from [ red lime blue yellow ] size 2 2
draw [
  fill board
  mesh quad faces [ 1 2 3 1 3 4 ] pins [ { 0, 0 } { 1, 0 } { 1, 1 } { 0, 1 } ]
]
`
	p := run_text(t, text, 2)
	defer finish(p)
	items := roci.scene_items(first_window())
	if !testing.expect_value(t, len(items), 1) {return}
	data := gfx.model_data(items[0].model_id)
	if !testing.expect(t, data != nil) {return}
	testing.expect_value(t, len(data.indices), 6) // two triangles from four places
	testing.expect_value(t, data.vertices[2].uv, [2]f32{1, 1})
	testing.expect_value(t, data.vertices[4].uv, [2]f32{1, 1}) // the third place again
	testing.expect_value(t, data.vertices[5].uv, [2]f32{0, 1})
	testing.expect(t, data.parts[0].textures[.Colour] != 0, "the picture of the fill paints it")
	testing.expect_value(t, items[0].colour, [4]f32{1, 1, 1, 1}) // the picture is the color
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_a_mesh_with_no_picture_has_none_and_a_wireframe_ignores_what_a_corner_has :: proc(t: ^testing.T) {
	p := run_text(t, TRIANGLE_SKETCH + "draw [\n  fill red\n  mesh tris colors [ blue blue blue ]\n]\n", 2)
	defer finish(p)
	items := roci.scene_items(first_window())
	data := gfx.model_data(items[0].model_id)
	testing.expect_value(t, data.parts[0].textures[.Colour], gfx.Image_Id(0))
	// as a wireframe only its edges are drawn, in the fill
	wire := run_text(t, TRIANGLE_SKETCH + "draw [\n  fill lime\n  mesh tris as wireframe colors [ blue blue blue ]\n]\n", 2)
	defer finish(wire)
	for item in roci.scene_items(first_window()) {
		testing.expect_value(t, item.colour, [4]f32{0, 1, 0, 1})
	}
}

@(test)
test_the_mesh_corners_example_draws_a_pinned_square_and_a_cube_of_eight_colors_from_corners_used_by_number :: proc(t: ^testing.T) {
	p := run_text(t, example_text("mesh_corners"), 2)
	defer finish(p)
	items := roci.scene_items(first_window())
	if !testing.expect_value(t, len(items), 2) {return}
	square := gfx.model_data(items[0].model_id)
	cube := gfx.model_data(items[1].model_id)
	testing.expect_value(t, len(square.indices), 6) // two triangles from four places
	testing.expect(t, square.parts[0].textures[.Colour] != 0, "the board paints the square")
	testing.expect_value(t, len(cube.indices), 36) // twelve triangles from eight places
	testing.expect_value(t, cube.parts[0].textures[.Colour], gfx.Image_Id(0))
	reds := 0
	for vertex in cube.vertices {
		if vertex.colour == {255, 0, 0, 255} {
			reds += 1
		}
	}
	testing.expect(t, reds > 0, "the first corner is red wherever a triangle uses it")
	testing.expect_value(t, len(p.errors), 0)
}
