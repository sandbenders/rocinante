// SPDX-License-Identifier: 0BSD
//
// The C functions for the 3D verbs do what the Odin verbs they stand for do.
package roci

import "core:c"
import "core:testing"

import "gfx"

abi_solids_sketch :: proc "c" () {
	abi_box(1, 2, 3, 4)
	abi_box_sized(0, 0, 0, 4, 5, 6)
	abi_box_v({1, 2, 3}, 7)
	abi_box_sized_v({0, 0, 0}, {8, 9, 10})
	abi_sphere(0, 0, 0, 5)
	abi_sphere_v({1, 1, 1}, 5)
	abi_plane(0, 0, 0, 20, 30)
	abi_plane_v({0, 0, 0}, {20, 30})
	abi_cone(0, 0, 0, 5, 10)
	abi_cone_v({0, 0, 0}, 5, 10)
	abi_cylinder(0, 0, 0, 5, 10)
	abi_cylinder_v({0, 0, 0}, 5, 10)
	abi_capsule(0, 0, 0, 5, 20)
	abi_capsule_v({0, 0, 0}, 5, 20)
	abi_torus(0, 0, 0, 5, 1)
	abi_torus_v({0, 0, 0}, 5, 1)
	abi_icosphere(0, 0, 0, 5)
	abi_icosphere_v({0, 0, 0}, 5)
	abi_grid(100, 4)
	abi_axes(50)
	abi_arrow(0, 0, 0, 10, 0, 0)
	abi_arrow_v({0, 0, 0}, {0, 10, 0})
}

@(test)
test_the_c_solids_draw_what_the_odin_ones_draw :: proc(t: ^testing.T) {
	begin()
	defer finish()
	w := window(200, 200)
	draw(proc() {abi_solids_sketch()})
	step()
	items := scene_items(w)
	testing.expect(t, len(items) >= 22, "every solid drew at least one item")
	testing.expect_value(t, items[0].model[0][0], 4) // a side makes a cube
	testing.expect_value(t, items[0].model[0][3], 1)
	testing.expect_value(t, items[1].model[2][2], 6)
	testing.expect_value(t, items[2].model[0][0], 7)
	testing.expect_value(t, items[3].model[1][1], 9)
}

@(test)
test_the_c_camera_lights_material_and_shadows_set_the_scene :: proc(t: ^testing.T) {
	begin()
	defer finish()
	w := window(200, 200)
	draw(proc() {
		abi_light_ambient({40, 40, 40, 255})
		abi_light_sun(1, -1, 0, {255, 255, 255, 255})
		abi_light_point(10, -20, 30, {255, 0, 0, 255}, 100)
		abi_light_spot(0, -100, 0, 0, 0, 0, 20, {0, 255, 0, 255}, 200)
		abi_material(1, 0.2, 0.5)
		abi_shadows()
		abi_sphere(0, 0, 0, 5)
		abi_camera(0, -100, 300)
		abi_look_at(0, 0, 0)
	})
	step()
	lights, lit, _, material := scene_state(w)
	testing.expect(t, lit, "a light was written")
	testing.expect_value(t, len(lights), 4)
	testing.expect_value(t, lights[2].falloff, 100)
	testing.expect_value(t, lights[3].angle, 20)
	testing.expect_value(t, material.metallic, 1)
	testing.expect_value(t, material.roughness, 0.2)
	testing.expect(t, shadows_of(w), "shadows are on")
}

@(test)
test_the_c_no_lights_flattens_and_ortho_and_perspective_switch_the_camera :: proc(t: ^testing.T) {
	begin()
	defer finish()
	w := window(200, 200)
	draw(proc() {
		abi_no_lights()
		abi_ortho()
		abi_box(0, 0, 0, 10)
		abi_perspective_fov(70)
		abi_camera_fov(0, -100, 300, 60)
		abi_camera_v({0, -50, 200})
		abi_look_at_v({0, 0, 0})
	})
	step()
	_, _, unlit, _ := scene_state(w)
	testing.expect(t, unlit, "flat")
	testing.expect_value(t, len(scene_items(w)), 1)
	testing.expect(t, win_for(w).list.scene.ortho == false, "perspective again")
}

@(test)
test_the_c_screen_and_world_points_round_trip :: proc(t: ^testing.T) {
	begin()
	defer finish()
	window(400, 300)
	draw(proc() {
		abi_camera(0, -300, 300)
		abi_look_at(0, 0, 0)
		pixel := abi_screen_point(0, 0, 0)
		pixel_again := abi_screen_point_v({0, 0, 0})
		on_floor := abi_world_point_v(pixel)
		on_floor_again := abi_world_point(pixel.x, pixel.y)
		abi_test_results = {pixel, pixel_again, {on_floor.x, on_floor.z}, {on_floor_again.x, on_floor_again.z}}
	})
	step()
	testing.expect(t, abi_test_results[0] == abi_test_results[1], "both forms agree")
	testing.expect(t, abs(abi_test_results[0].x - 200) < 1 && abs(abi_test_results[0].y - 150) < 1, "the origin is where the camera looks, the middle")
	testing.expect(t, abs(abi_test_results[2].x) < 1e-6 && abs(abi_test_results[2].y) < 1e-6, "back to the origin")
	testing.expect(t, abi_test_results[2] == abi_test_results[3], "both forms agree")
}

@(thread_local)
abi_test_results: [4]Abi_Vec2

@(test)
test_the_c_transforms_and_the_turtle_in_space_draw :: proc(t: ^testing.T) {
	begin()
	defer finish()
	w := window(200, 200)
	draw(proc() {
		abi_push()
		abi_move_xyz(10, 0, 0)
		abi_move_v3({0, 20, 0})
		abi_grow_xyz(2, 2, 2)
		abi_turn_about(90, "y")
		abi_turn_about(90, "sideways") // no axis: nothing turns
		abi_box(0, 0, 0, 5)
		abi_pop()
		abi_turtle_space()
		abi_forward(30)
		abi_up(90)
		abi_forward(30)
		abi_down(45)
		abi_roll(10)
		abi_back(5)
	})
	step()
	items := scene_items(w)
	testing.expect(t, len(items) >= 3, "the box and the turtle's tubes")
	testing.expect_value(t, items[0].model[0][3], 10)
	testing.expect_value(t, items[0].model[1][3], 20)
}

@(test)
test_the_c_turtle_is_read_flat_and_in_space :: proc(t: ^testing.T) {
	begin()
	defer finish()
	w := window(200, 100)
	draw(proc() {
		flat := abi_turtle_state()
		abi_test_flat = flat
		abi_right(90)
		abi_forward(10)
		abi_test_turned = abi_turtle_state()
		abi_turtle_space()
		abi_forward(30)
		abi_up(90)
		abi_pen_up()
		abi_test_space = abi_turtle_state()
	})
	step()
	_ = w
	flat, turned, space := abi_test_flat, abi_test_turned, abi_test_space
	testing.expect_value(t, flat.pos, Abi_Vec3{100, 50, 0})
	testing.expect_value(t, flat.forward, Abi_Vec3{0, -1, 0})
	testing.expect_value(t, flat.up, Abi_Vec3{0, 0, 1})
	testing.expect_value(t, flat.right, Abi_Vec3{1, 0, 0})
	testing.expect(t, flat.down == 1 && flat.in_space == 0 && flat.angle == 0)
	testing.expect_value(t, turned.angle, 90)
	testing.expect_value(t, turned.forward, Abi_Vec3{1, 0, 0})
	testing.expect_value(t, turned.pos, Abi_Vec3{110, 50, 0})
	testing.expect_value(t, space.pos, Abi_Vec3{0, -30, 0})
	testing.expect_value(t, space.forward, Abi_Vec3{0, 0, 1})
	testing.expect(t, space.in_space == 1 && space.down == 0, "in space, with the pen up")
}

@(thread_local)
abi_test_flat, abi_test_turned, abi_test_space: Abi_Turtle

@(test)
test_a_c_gradient_fill_paints_a_solid_from_the_bottom_to_the_top :: proc(t: ^testing.T) {
	begin()
	defer finish()
	w := window(200, 200)
	draw(proc() {
		colours := [2]Abi_Color{{1, 0, 0, 1}, {0, 0, 1, 1}}
		gradient := abi_gradient(raw_data(colours[:]), 2, 0, 0, 0, nil, 50, 50)
		abi_fill_gradient(gradient)
		abi_sphere(0, 0, 0, 20)
		abi_fill({0, 1, 0, 1})
		abi_sphere(50, 0, 0, 20)
	})
	step()
	items := scene_items(w)
	testing.expect_value(t, len(items), 2)
	testing.expect(t, items[0].texture != 0, "the gradient is a picture on the solid")
	testing.expect_value(t, items[1].texture, gfx.Image_Id(0))
}

@(test)
test_the_c_mesh_takes_a_color_for_each_corner_and_the_triangles_by_number :: proc(t: ^testing.T) {
	begin()
	defer finish()
	w := window(200, 200)
	draw(proc() {
		places := [4]Abi_Vec3{{0, 0, 0}, {10, 0, 0}, {10, 10, 0}, {0, 10, 0}}
		colours := [4]Abi_Color{{255, 0, 0, 255}, {0, 255, 0, 255}, {0, 0, 255, 255}, {255, 255, 0, 255}}
		pins := [4]Abi_Vec2{{0, 0}, {1, 0}, {1, 1}, {0, 1}}
		faces := [6]c.int{1, 2, 3, 1, 3, 4}
		abi_fill({255, 255, 255, 255})
		abi_mesh_with("quad", raw_data(places[:]), 4, raw_data(colours[:]), 4, raw_data(pins[:]), 4, raw_data(faces[:]), 6, 0)
		// nothing given: the same as abi_mesh
		abi_mesh_with("plain", raw_data(places[:]), 3, nil, 0, nil, 0, nil, 0, 0)
		abi_mesh_with("short", raw_data(places[:]), 2, nil, 0, nil, 0, nil, 0, 0) // no triangle
		abi_mesh_with("none", nil, 4, nil, 0, nil, 0, nil, 0, 0)
	})
	step()
	items := scene_items(w)
	testing.expect_value(t, len(items), 2)
	data := gfx.model_data(items[0].model_id)
	testing.expect(t, data != nil)
	testing.expect_value(t, len(data.indices), 6)
	testing.expect_value(t, data.vertices[0].colour, [4]u8{255, 0, 0, 255})
	testing.expect_value(t, data.vertices[4].colour, [4]u8{0, 0, 255, 255}) // the third place again, in the second triangle
	testing.expect_value(t, data.vertices[5].colour, [4]u8{255, 255, 0, 255})
	testing.expect_value(t, data.vertices[5].uv, [2]f32{0, 1})
	plain := gfx.model_data(items[1].model_id)
	testing.expect_value(t, plain.vertices[0].colour, [4]u8{255, 255, 255, 255})
}

@(test)
test_the_c_text_outline_copies_the_contours_and_says_how_many_there_are :: proc(t: ^testing.T) {
	begin()
	defer finish()
	window(300, 200)
	draw(proc() {
		font_size(100)
		// a first call with nothing to write to says what to make room for
		abi_test_contours = abi_text_outline("o", 10, 20, 0, nil, 0, nil, 0, &abi_test_total)
		points := make([]Abi_Vec2, abi_test_total, context.temp_allocator)
		lengths := make([]c.int, abi_test_contours, context.temp_allocator)
		again := abi_text_outline("o", 10, 20, 0, raw_data(points), abi_test_total, raw_data(lengths), abi_test_contours, nil)
		abi_test_again = again
		abi_test_first = lengths[0]
		abi_test_sum = 0
		for n in lengths {
			abi_test_sum += n
		}
		abi_test_inside = points[0].x >= 10 && points[0].y >= 20
		// too little room: what fits is written, and the counts are still all of them
		small: [4]Abi_Vec2
		few: [1]c.int
		abi_test_cut = abi_text_outline("o", 10, 20, 0, raw_data(small[:]), 4, raw_data(few[:]), 1, nil)
		abi_test_few = few[0]
		abi_test_nothing = abi_text_outline("", 10, 20, 0, nil, 0, nil, 0, &abi_test_empty_total)
	})
	step()
	testing.expect_value(t, abi_test_contours, 2) // the outside and the hole of an o
	testing.expect_value(t, abi_test_again, 2)
	testing.expect_value(t, abi_test_sum, abi_test_total) // every corner belongs to a contour
	testing.expect(t, abi_test_first > 8 && abi_test_total > 2 * 8, "an o is cut into many corners")
	testing.expect(t, abi_test_inside, "the first corner is right of and below the point given")
	testing.expect_value(t, abi_test_cut, 2)
	testing.expect_value(t, abi_test_few, abi_test_first)
	testing.expect_value(t, abi_test_nothing, 0)
	testing.expect_value(t, abi_test_empty_total, 0)
}

@(thread_local)
abi_test_contours, abi_test_total, abi_test_again, abi_test_first, abi_test_sum, abi_test_cut, abi_test_few, abi_test_nothing, abi_test_empty_total: c.int
@(thread_local)
abi_test_inside: bool

@(test)
test_the_c_mesh_is_kept_and_drawn_solid_or_as_a_wireframe :: proc(t: ^testing.T) {
	begin()
	defer finish()
	w := window(200, 200)
	draw(proc() {
		corners := [6]Abi_Vec3{{0, 0, 0}, {10, 0, 0}, {0, 10, 0}, {0, 0, 5}, {10, 0, 5}, {0, 10, 5}}
		abi_mesh("a", raw_data(corners[:]), 6, 0)
		abi_mesh("b", raw_data(corners[:]), 3, 1)
		abi_mesh("c", raw_data(corners[:]), 2, 0) // not a triangle
		abi_mesh("d", nil, 9, 0)
	})
	step()
	testing.expect(t, len(scene_items(w)) >= 2, "a solid mesh and a wireframe's edges")
}

@(test)
test_the_c_model_is_read_from_a_file_and_drawn :: proc(t: ^testing.T) {
	begin()
	defer finish()
	w := window(200, 200)
	testing.expect_value(t, abi_load_model(nil), 0)
	testing.expect_value(t, abi_load_model(""), 0)
	testing.expect_value(t, abi_load_model("tests/models/no-such-model.glb"), 0)
	model := abi_load_model("tests/models/ship.glb")
	testing.expect(t, model != 0, "the fixture is a model")
	testing.expect_value(t, abi_load_model("tests/models/ship.glb"), model) // unchanged: the same number
	abi_model_for_test = model
	draw(proc() {
		abi_model(abi_model_for_test, 0, 0, 0, 100)
		abi_model_v(abi_model_for_test, {50, 0, 0}, 100)
	})
	step()
	testing.expect(t, len(scene_items(w)) >= 2, "each draw added the model's parts")
}

@(thread_local)
abi_model_for_test: i32

@(thread_local)
abi_ray_result: Abi_Line3

@(test)
test_the_c_ray_starts_at_the_eye_and_looks_through_the_pixel :: proc(t: ^testing.T) {
	begin()
	defer finish()
	window(400, 300)
	draw(proc() {
		abi_camera(0, 0, 500)
		abi_look_at(0, 0, 0)
		abi_ray_result = abi_ray(200, 150)
		abi_ray_again = abi_ray_v({200, 150})
	})
	step()
	ray := abi_ray_result
	testing.expect(t, abs(ray.from.z - 500) < 1e-6 && abs(ray.from.x) < 1e-6, "from the eye")
	testing.expect(t, abs(ray.to.x) < 1e-3 && abs(ray.to.y) < 1e-3 && ray.to.z < 0, "through the middle of the window, away from the eye")
	testing.expect(t, abi_ray_again == ray, "both forms agree")
}

@(thread_local)
abi_ray_again: Abi_Line3

@(thread_local)
abi_triangle_model: i32

@(test)
test_the_c_triangles_are_counted_and_copied_as_far_as_they_fit :: proc(t: ^testing.T) {
	begin()
	defer finish()
	window(200, 200)
	model := abi_load_model("tests/models/ship.glb")
	if !testing.expect(t, model != 0, "the fixture is a model") {
		return
	}
	total := abi_triangles(model, 0, 0, 0, 100, nil, 0)
	testing.expect(t, total > 0 && total % 3 == 0, "three corners for each triangle")
	testing.expect_value(t, abi_triangles_v(model, {0, 0, 0}, 100, nil, 0), total)
	corners: [3]Abi_Vec3
	corners[2] = {-7, -7, -7}
	testing.expect_value(t, abi_triangles(model, 0, 0, 0, 100, raw_data(corners[:]), 2), total) // two fit
	testing.expect(t, corners[0] != corners[1], "the first two corners were written")
	testing.expect_value(t, corners[2], Abi_Vec3{-7, -7, -7}) // and no more
	testing.expect_value(t, abi_triangles(0, 0, 0, 0, 100, nil, 0), 0) // no model, no triangles
	// a model placed elsewhere has the same count and moved corners
	moved: [3]Abi_Vec3
	abi_triangles_v(model, {1000, 0, 0}, 100, raw_data(moved[:]), 3)
	testing.expect(t, moved[0].x > corners[0].x + 500, "moved along x")
}

@(test)
test_the_c_svg_is_read_kept_and_drawn :: proc(t: ^testing.T) {
	begin()
	defer finish()
	w := window(300, 300)
	testing.expect_value(t, abi_load_svg(nil), 0)
	testing.expect_value(t, abi_load_svg(""), 0)
	testing.expect_value(t, abi_load_svg("examples/vector/assets/images/no-such.svg"), 0)
	testing.expect_value(t, abi_svg_width(0), 0)
	testing.expect_value(t, abi_svg_lost(0), 0)
	svg := abi_load_svg("examples/vector/assets/images/badge.svg")
	if !testing.expect(t, svg != 0, "the badge is a drawing") {
		return
	}
	testing.expect_value(t, abi_load_svg("examples/vector/assets/images/badge.svg"), svg) // unchanged: the same number
	testing.expect(t, abi_svg_width(svg) > 0 && abi_svg_height(svg) > 0, "it has a size")
	abi_svg_for_test = svg
	draw(proc() {
		abi_svg(abi_svg_for_test, 0, 0)
		abi_svg_v(abi_svg_for_test, {10, 10})
		abi_svg_sized(abi_svg_for_test, 0, 0, 100, 50)
		abi_svg_sized_v(abi_svg_for_test, {0, 0}, {100, 50})
		abi_svg(99, 0, 0) // no such drawing: nothing
	})
	step()
	testing.expect(t, len(win_for(w).list.commands) >= 4, "each draw added the drawing's shapes")
}

@(test)
test_the_c_svg_is_pushed_back_into_a_solid_with_a_key_for_each_call :: proc(t: ^testing.T) {
	begin()
	defer finish()
	w := window(300, 300)
	svg := abi_load_svg("examples/vector/assets/images/badge.svg")
	if !testing.expect(t, svg != 0, "the badge is a drawing") {
		return
	}
	abi_svg_for_test = svg
	draw(proc() {
		abi_svg_solid("first", abi_svg_for_test, 0, 0, 0, 0, 20) // its own size
		abi_svg_solid("second", abi_svg_for_test, 50, 50, 100, 100, 5)
		abi_svg_solid("none", abi_svg_for_test, 0, 0, 0, 0, 0) // no depth
		abi_svg_solid("gone", 99, 0, 0, 0, 0, 20) // no such drawing
	})
	step()
	items := scene_items(w)
	testing.expect_value(t, len(items), 2)
	testing.expect(t, items[0].model_id != items[1].model_id, "a solid for each key")
	first := gfx.model_data(items[0].model_id)
	testing.expect(t, first != nil && first.high.z - first.low.z >= 20, "as deep as asked")
	second := gfx.model_data(items[1].model_id)
	testing.expect(t, second.low.x >= 50 && second.high.x <= 150 && second.high.x > 100, "inside the 100 by 100 given at 50, 50")
}

@(thread_local)
abi_svg_for_test: i32

@(test)
test_a_kept_svg_is_replaced_under_its_number_when_its_file_changes :: proc(t: ^testing.T) {
	defer svgs_stop()
	first := `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect width="10" height="10"/></svg>`
	second := `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 40"><rect width="20" height="40"/><text x="1" y="1">hi</text></svg>`
	a, error := add_svg("some/where.svg", 1, transmute([]u8)first)
	testing.expect_value(t, error, gfx.Svg_Error.None)
	testing.expect_value(t, svg_size(a), [2]f64{10, 10})
	_, found := find_svg("some/where.svg", 1)
	testing.expect(t, found, "found by path and time")
	b, _ := add_svg("some/where.svg", 2, transmute([]u8)second)
	testing.expect_value(t, b, a)
	testing.expect_value(t, svg_size(a), [2]f64{20, 40})
	testing.expect(t, .Text in svg_lost(a), "the text cannot be drawn")
	_, found = find_svg("some/where.svg", 1)
	testing.expect(t, !found, "the old time is gone")
	_, bad := add_svg("not.svg", 1, transmute([]u8)string("plain words"))
	testing.expect_value(t, bad, gfx.Svg_Error.Not_Svg)
	other, _ := add_svg("other.svg", 1, transmute([]u8)first)
	testing.expect(t, other != a, "another path is another drawing")
	testing.expect_value(t, svg_size(Svg(100)), [2]f64{})
}

@(test)
test_the_c_wireframe_draws_the_shapes_after_it_as_their_edges_until_it_is_turned_off :: proc(t: ^testing.T) {
	begin()
	defer finish()
	defer gfx.shape_edges_stop()
	w := window(200, 200)
	draw(proc() {
		abi_box(0, 0, 0, 10)
		abi_wireframe(1)
		abi_box(0, 0, 0, 10)
		abi_wireframe(0)
		abi_box(0, 0, 0, 10)
	})
	step()
	items := win_for(w).list.scene.items
	testing.expect_value(t, len(items), 1 + 20 + 1)
}
