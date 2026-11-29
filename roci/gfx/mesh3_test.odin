// SPDX-License-Identifier: 0BSD
package gfx

import "../maths"
import "core:math"
import "core:testing"

// The twelve triangles of a unit cube, two for each face, with their corners in the order each face is cut.
cube_corners :: proc() -> [][3]f64 {
	p := [8][3]f64{{0, 0, 0}, {1, 0, 0}, {1, 1, 0}, {0, 1, 0}, {0, 0, 1}, {1, 0, 1}, {1, 1, 1}, {0, 1, 1}}
	faces := [6][4]int{{0, 1, 2, 3}, {5, 4, 7, 6}, {4, 0, 3, 7}, {1, 5, 6, 2}, {4, 5, 1, 0}, {3, 2, 6, 7}}
	out := make([dynamic][3]f64, context.temp_allocator)
	for f in faces {
		append(&out, p[f[0]], p[f[1]], p[f[2]], p[f[0]], p[f[2]], p[f[3]])
	}
	return out[:]
}

@(test)
test_a_cube_has_twelve_feature_edges_and_no_diagonals :: proc(t: ^testing.T) {
	data, ok := mesh_data(cube_corners())
	defer model_data_destroy(&data)
	testing.expect(t, ok)
	testing.expect_value(t, len(data.edges), 12)
	testing.expect_value(t, len(data.indices), 36)
	testing.expect_value(t, data.low, [3]f32{0, 0, 0})
	testing.expect_value(t, data.high, [3]f32{1, 1, 1})
	for edge in data.edges {
		d := edge[1] - edge[0]
		testing.expect_value(t, int(abs(d.x) + abs(d.y) + abs(d.z)), 1) // along one axis only
	}
}

@(test)
test_a_square_of_two_triangles_shows_its_four_sides_and_a_lone_triangle_its_three :: proc(t: ^testing.T) {
	square := [][3]f64{{0, 0, 0}, {1, 0, 0}, {1, 1, 0}, {0, 0, 0}, {1, 1, 0}, {0, 1, 0}}
	data, ok := mesh_data(square)
	defer model_data_destroy(&data)
	testing.expect(t, ok)
	testing.expect_value(t, len(data.edges), 4)
	lone, ok2 := mesh_data(square[:3])
	defer model_data_destroy(&lone)
	testing.expect(t, ok2)
	testing.expect_value(t, len(lone.edges), 3)
}

@(test)
test_two_triangles_that_are_not_in_one_plane_show_the_edge_they_share :: proc(t: ^testing.T) {
	folded := [][3]f64{{0, 0, 0}, {1, 0, 0}, {1, 1, 0}, {0, 0, 0}, {1, 1, 0}, {0, 1, 0.5}}
	data, _ := mesh_data(folded)
	defer model_data_destroy(&data)
	testing.expect_value(t, len(data.edges), 5)
	// a fold of a quarter of a degree is flat enough to leave out
	almost := [][3]f64{{0, 0, 0}, {1, 0, 0}, {1, 1, 0}, {0, 0, 0}, {1, 1, 0}, {0, 1, 0.003}}
	other, _ := mesh_data(almost)
	defer model_data_destroy(&other)
	testing.expect_value(t, len(other.edges), 4)
}

@(test)
test_an_edge_of_three_triangles_is_shown_even_when_they_are_flat :: proc(t: ^testing.T) {
	three := [][3]f64{{0, 0, 0}, {1, 0, 0}, {1, 1, 0}, {0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {0, 0, 0}, {1, 0, 0}, {0.5, -1, 0}}
	data, _ := mesh_data(three)
	defer model_data_destroy(&data)
	found := false
	for edge in data.edges {
		found ||= (edge[0] == [3]f32{0, 0, 0} && edge[1] == [3]f32{1, 0, 0}) || (edge[1] == [3]f32{0, 0, 0} && edge[0] == [3]f32{1, 0, 0})
	}
	testing.expect(t, found, "the edge three triangles share")
}

@(test)
test_a_mesh_has_flat_normals_and_triangles_with_no_area_or_no_number_are_left_out :: proc(t: ^testing.T) {
	corners := [][3]f64{
		{0, 0, 0}, {1, 0, 0}, {0, 1, 0}, // normal +z
		{0, 0, 0}, {1, 1, 1}, {2, 2, 2}, // no area
		{0, 0, 0}, {math.inf_f64(1), 0, 0}, {0, 1, 0}, // not a number
		{5, 5, 5}, {6, 5, 5}, // two corners left over
	}
	data, ok := mesh_data(corners[:10])
	defer model_data_destroy(&data)
	testing.expect(t, ok)
	testing.expect_value(t, len(data.indices), 3)
	for v in data.vertices {
		testing.expect_value(t, v.normal, [3]f32{0, 0, 1})
	}
	_, none := mesh_data(corners[3:6])
	testing.expect(t, !none, "only a triangle with no area")
	_, empty := mesh_data(nil)
	testing.expect(t, !empty)
	_, short := mesh_data(corners[:2])
	testing.expect(t, !short)
}

@(test)
test_a_mesh_is_kept_under_its_key_and_replaced_when_its_corners_change :: proc(t: ^testing.T) {
	defer models_stop()
	a := cube_corners()
	id := mesh_keep("test:a", a)
	testing.expect(t, id != 0)
	version := model_version(id)
	testing.expect_value(t, mesh_keep("test:a", a), id)
	testing.expect_value(t, model_version(id), version) // the same corners: nothing was made again
	moved := make([][3]f64, len(a), context.temp_allocator)
	for p, i in a {moved[i] = p + {1, 0, 0}}
	testing.expect_value(t, mesh_keep("test:a", moved), id)
	testing.expect_value(t, model_version(id), version + 1)
	other := mesh_keep("test:b", a)
	testing.expect(t, other != id, "another key, another mesh")
	testing.expect_value(t, mesh_keep("test:c", nil), Model_Id(0))
	testing.expect(t, mesh_hash(a) != mesh_hash(moved))
	testing.expect_value(t, mesh_hash(nil), i64(0))
}

@(test)
test_a_filled_mesh_is_one_item_in_the_color_given_and_follows_the_transform :: proc(t: ^testing.T) {
	defer models_stop()
	s: Scene3
	scene_begin(&s)
	defer scene_destroy(&s)
	id := mesh_keep("test:fill", cube_corners())
	scene_move(&s, 10, 20, 30)
	testing.expect_value(t, scene_add_mesh(&s, id, maths.Colour{255, 0, 0, 255}), 1)
	testing.expect_value(t, len(s.items), 1)
	item := s.items[0]
	testing.expect_value(t, item.shape, Shape3.Model)
	testing.expect_value(t, item.colour, [4]f32{1, 0, 0, 1})
	testing.expect_value(t, item.model[0][3], 10)
	testing.expect_value(t, scene_add_mesh(&s, 0, maths.Colour{}), 0)
}

@(test)
test_a_wireframe_is_a_tube_for_each_edge_and_a_ball_for_each_corner :: proc(t: ^testing.T) {
	defer models_stop()
	s: Scene3
	scene_begin(&s)
	defer scene_destroy(&s)
	id := mesh_keep("test:wire", cube_corners())
	testing.expect_value(t, scene_add_wireframe(&s, id, 0.1, maths.Colour{0, 255, 0, 255}), 12)
	cylinders, spheres := 0, 0
	for item in s.items {
		#partial switch item.shape {
		case .Cylinder: cylinders += 1
		case .Sphere:   spheres += 1
		}
	}
	testing.expect_value(t, cylinders, 12)
	testing.expect_value(t, spheres, 8)
	// each tube is as long as its edge, 1, and as wide as asked: the y scale of its matrix is the length
	for item in s.items {
		if item.shape == .Cylinder {
			length := math.sqrt(item.model[0][1] * item.model[0][1] + item.model[1][1] * item.model[1][1] + item.model[2][1] * item.model[2][1])
			testing.expect(t, abs(length - 1) < 1e-4, "an edge of the cube")
		}
	}
}

@(test)
test_a_wireframe_that_cannot_be_drawn_adds_nothing :: proc(t: ^testing.T) {
	defer models_stop()
	s: Scene3
	scene_begin(&s)
	defer scene_destroy(&s)
	id := mesh_keep("test:none", cube_corners())
	testing.expect_value(t, scene_add_wireframe(&s, id, 0, maths.Colour{}), 0)
	testing.expect_value(t, scene_add_wireframe(&s, id, math.inf_f64(1), maths.Colour{}), 0)
	testing.expect_value(t, scene_add_wireframe(&s, 0, 1, maths.Colour{}), 0)
	testing.expect_value(t, len(s.items), 0)
}

@(test)
test_the_edges_of_the_shapes_are_where_their_faces_meet_at_an_angle :: proc(t: ^testing.T) {
	defer shape_edges_stop()
	testing.expect_value(t, len(shape_edges(.Box, {})), 12)
	testing.expect_value(t, len(shape_edges(.Plane, {})), 4) // the diagonal that cuts the square in two is not an edge
	testing.expect_value(t, len(shape_edges(.Model, {})), 0)  // a model's are found from the model
	testing.expect_value(t, len(shape_edges(.Cylinder, {})), 144) // 48 down the side and a ring of 48 at each end
	testing.expect_value(t, len(shape_edges(.Cone, {})), 96)      // 48 up the side and the ring of the base
	sphere := shape_edges(.Sphere, {})
	testing.expect_value(t, len(sphere), 2256) // 23 rings of 48 and 48 meridians of 24, and none of the squares' diagonals
	for edge in shape_edges(.Box, {}) {
		length := math.sqrt((edge[1].x - edge[0].x) * (edge[1].x - edge[0].x) + (edge[1].y - edge[0].y) * (edge[1].y - edge[0].y) + (edge[1].z - edge[0].z) * (edge[1].z - edge[0].z))
		testing.expect(t, abs(length - 1) < 1e-5, "a cube of side 1 has edges of length 1")
	}
}

@(test)
test_the_edges_of_a_shape_are_kept_and_follow_its_stretch_and_its_tube :: proc(t: ^testing.T) {
	defer shape_edges_stop()
	first := shape_edges(.Box, {})
	testing.expect(t, raw_data(first) == raw_data(shape_edges(.Box, {})), "asked again, the same edges come back")
	height :: proc(edges: [][2][3]f32) -> f32 {
		top := f32(0)
		for edge in edges {
			top = max(top, abs(edge[0].y), abs(edge[1].y))
		}
		return top
	}
	plain, stretched := height(shape_edges(.Capsule, {0, 0})), height(shape_edges(.Capsule, {2, 0}))
	testing.expect(t, abs(stretched - plain - 2) < 1e-4, "each half of a capsule moves out by the stretch")
	thin, fat := height(shape_edges(.Torus, {0, 0.05})), height(shape_edges(.Torus, {0, 0.2}))
	testing.expect(t, fat > thin, "a torus's tube makes its ring reach further")
	testing.expect(t, raw_data(shape_edges(.Capsule, {0, 0})) != raw_data(shape_edges(.Capsule, {2, 0})), "other numbers are other edges")
}

@(test)
test_a_wireframe_shape_is_a_tube_for_each_edge_a_ball_for_each_corner_and_follows_its_place_and_size :: proc(t: ^testing.T) {
	defer shape_edges_stop()
	s: Scene3
	scene_begin(&s)
	defer scene_destroy(&s)
	testing.expect_value(t, scene_add_shape_wireframe(&s, .Box, {10, 20, 30}, {2, 4, 6}, {}, 0.1, maths.Colour{255, 0, 0, 255}), 12)
	cylinders, spheres := 0, 0
	low, high := [3]f32{max(f32), max(f32), max(f32)}, [3]f32{min(f32), min(f32), min(f32)}
	for item in s.items {
		#partial switch item.shape {
		case .Cylinder: cylinders += 1
		case .Sphere:
			spheres += 1
			p := [3]f32{item.model[0][3], item.model[1][3], item.model[2][3]}
			low, high = {min(low.x, p.x), min(low.y, p.y), min(low.z, p.z)}, {max(high.x, p.x), max(high.y, p.y), max(high.z, p.z)}
		}
	}
	testing.expect_value(t, cylinders, 12)
	testing.expect_value(t, spheres, 8)
	testing.expect_value(t, low, [3]f32{9, 18, 27}) // the corners of a cube of 2 by 4 by 6 about 10 20 30
	testing.expect_value(t, high, [3]f32{11, 22, 33})
	// under a transform of the scene, as the solid would be
	scene_move(&s, 100, 0, 0)
	before := len(s.items)
	scene_add_shape_wireframe(&s, .Plane, {0, 0, 0}, {1, 1, 1}, {}, 0.1, maths.Colour{})
	testing.expect_value(t, s.items[before].model[0][3] >= 99, true)
}

@(test)
test_a_wireframe_shape_that_cannot_be_drawn_adds_nothing :: proc(t: ^testing.T) {
	defer shape_edges_stop()
	s: Scene3
	scene_begin(&s)
	defer scene_destroy(&s)
	nan := math.nan_f64()
	testing.expect_value(t, scene_add_shape_wireframe(&s, .Box, {}, {1, 1, 1}, {}, 0, maths.Colour{}), 0)
	testing.expect_value(t, scene_add_shape_wireframe(&s, .Box, {nan, 0, 0}, {1, 1, 1}, {}, 1, maths.Colour{}), 0)
	testing.expect_value(t, scene_add_shape_wireframe(&s, .Box, {}, {1, math.inf_f64(1), 1}, {}, 1, maths.Colour{}), 0)
	testing.expect_value(t, scene_add_shape_wireframe(&s, .Box, {}, {1, 1, 1}, {0, nan}, 1, maths.Colour{}), 0)
	testing.expect_value(t, scene_add_shape_wireframe(&s, .Model, {}, {1, 1, 1}, {}, 1, maths.Colour{}), 0) // a model has none of its own
	testing.expect_value(t, len(s.items), 0)
}

@(test)
test_a_loaded_models_edges_are_found_from_its_triangles_the_first_time_and_it_is_drawn_to_size :: proc(t: ^testing.T) {
	defer models_stop()
	s: Scene3
	scene_begin(&s)
	defer scene_destroy(&s)
	// a model made of a cube, as a file would give it: no edges yet
	data, ok := mesh_data(cube_corners())
	testing.expect(t, ok)
	delete(data.edges)
	data.edges = nil
	data.edges_made = false
	id := model_add("test:loaded", 1, data)
	testing.expect_value(t, scene_add_loaded_wireframe(&s, id, {0, 0, 0}, 10, 0.2, maths.Colour{0, 0, 255, 255}), 12)
	testing.expect(t, model_data(id).edges_made, "found once")
	testing.expect_value(t, len(model_data(id).edges), 12)
	// its longest side is 10 now, so the corners are 5 from its middle
	biggest := f32(0)
	for item in s.items {
		if item.shape == .Sphere {
			biggest = max(biggest, abs(item.model[0][3]))
		}
	}
	testing.expect(t, abs(biggest - 5) < 1e-4, "a cube of side 1 drawn 10 long")
	before := len(s.items)
	testing.expect_value(t, scene_add_loaded_wireframe(&s, id, {0, 0, 0}, 10, 0.2, maths.Colour{}), 12) // asked again, nothing is found again
	testing.expect_value(t, len(model_data(id).edges), 12)
	testing.expect_value(t, len(s.items), before * 2)
	testing.expect_value(t, scene_add_loaded_wireframe(&s, id, {0, 0, 0}, math.nan_f64(), 0.2, maths.Colour{}), 0)
	testing.expect_value(t, scene_add_loaded_wireframe(&s, 0, {0, 0, 0}, 10, 0.2, maths.Colour{}), 0)
	testing.expect_value(t, scene_add_loaded_wireframe(&s, id, {0, 0, 0}, 10, 0, maths.Colour{}), 0)
}

@(test)
test_a_corner_has_the_color_given_for_it_and_white_past_the_end_of_the_list :: proc(t: ^testing.T) {
	triangle := [][3]f64{{0, 0, 0}, {1, 0, 0}, {0, 1, 0}}
	colours := []maths.Colour{{255, 0, 0, 255}, {0, 128, 0, 255}}
	data, ok := mesh_data(triangle, Mesh_Detail{colours = colours})
	defer model_data_destroy(&data)
	testing.expect(t, ok)
	testing.expect_value(t, data.vertices[0].colour, [4]u8{255, 0, 0, 255})
	testing.expect_value(t, data.vertices[1].colour, [4]u8{0, 128, 0, 255})
	testing.expect_value(t, data.vertices[2].colour, [4]u8{255, 255, 255, 255}) // no color for the third corner
	// a channel past the range is held in it, and a half rounds up
	wild := []maths.Colour{{300, -5, 127.5, 255}}
	more, _ := mesh_data(triangle, Mesh_Detail{colours = wild})
	defer model_data_destroy(&more)
	testing.expect_value(t, more.vertices[0].colour, [4]u8{255, 0, 128, 255})
}

@(test)
test_a_corner_has_the_place_on_the_picture_pinned_to_it_and_the_picture_is_the_color_of_the_part :: proc(t: ^testing.T) {
	triangle := [][3]f64{{0, 0, 0}, {1, 0, 0}, {0, 1, 0}}
	pins := [][2]f64{{0, 0}, {1, 0.25}}
	data, _ := mesh_data(triangle, Mesh_Detail{pins = pins, image = Image_Id(9)})
	defer model_data_destroy(&data)
	testing.expect_value(t, data.vertices[0].uv, [2]f32{0, 0})
	testing.expect_value(t, data.vertices[1].uv, [2]f32{1, 0.25})
	testing.expect_value(t, data.vertices[2].uv, [2]f32{0, 0}) // no place for the third
	testing.expect_value(t, data.parts[0].textures[.Colour], Image_Id(9))
	plain, _ := mesh_data(triangle)
	defer model_data_destroy(&plain)
	testing.expect_value(t, plain.parts[0].textures[.Colour], Image_Id(0))
}

@(test)
test_faces_name_the_corners_of_each_triangle_by_number_from_one :: proc(t: ^testing.T) {
	// a square from four places and two triangles that share two of them
	square := [][3]f64{{0, 0, 0}, {1, 0, 0}, {1, 1, 0}, {0, 1, 0}}
	colours := []maths.Colour{{255, 0, 0, 255}, {0, 255, 0, 255}, {0, 0, 255, 255}, {255, 255, 0, 255}}
	data, ok := mesh_data(square, Mesh_Detail{faces = {1, 2, 3, 1, 3, 4}, colours = colours})
	defer model_data_destroy(&data)
	testing.expect(t, ok)
	testing.expect_value(t, len(data.indices), 6)
	testing.expect_value(t, len(data.vertices), 6) // flat shaded: each triangle has corners of its own
	testing.expect_value(t, data.vertices[2].position, [3]f32{1, 1, 0})
	testing.expect_value(t, data.vertices[5].position, [3]f32{0, 1, 0})
	testing.expect_value(t, data.vertices[3].colour, [4]u8{255, 0, 0, 255}) // the first place again, with its own color
	testing.expect_value(t, data.vertices[5].colour, [4]u8{255, 255, 0, 255})
	testing.expect_value(t, len(data.edges), 4) // the diagonal between the two is not an edge, as with corners in turn
}

@(test)
test_a_face_with_a_corner_that_is_not_there_is_left_out_and_so_is_a_corner_or_two_left_over :: proc(t: ^testing.T) {
	square := [][3]f64{{0, 0, 0}, {1, 0, 0}, {1, 1, 0}, {0, 1, 0}}
	// 0 and 5 are not corners (they count from 1 to 4), and a negative number is none either
	data, ok := mesh_data(square, Mesh_Detail{faces = {1, 2, 3, 0, 2, 3, 1, 2, 5, -1, 2, 3, 1, 3, 4, 2}})
	defer model_data_destroy(&data)
	testing.expect(t, ok)
	testing.expect_value(t, len(data.indices), 6) // the first and the fifth were kept; the last 2 is left over
	_, none := mesh_data(square, Mesh_Detail{faces = {0, 1, 2}})
	testing.expect(t, !none, "a mesh whose only face is not one is nothing")
	_, short := mesh_data(square, Mesh_Detail{faces = {1, 2}})
	testing.expect(t, !short, "two numbers are no triangle")
}

@(test)
test_a_mesh_with_other_colors_pins_faces_or_picture_is_another_mesh_for_the_key :: proc(t: ^testing.T) {
	corners := [][3]f64{{0, 0, 0}, {1, 0, 0}, {0, 1, 0}}
	plain := mesh_hash(corners)
	testing.expect(t, plain == mesh_hash(corners, Mesh_Detail{}), "no detail is the same as none given")
	hashes := [?]i64{
		mesh_hash(corners, Mesh_Detail{colours = {{255, 0, 0, 255}}}),
		mesh_hash(corners, Mesh_Detail{colours = {{254, 0, 0, 255}}}),
		mesh_hash(corners, Mesh_Detail{pins = {{0, 0}}}),
		mesh_hash(corners, Mesh_Detail{pins = {{0, 0.5}}}),
		mesh_hash(corners, Mesh_Detail{faces = {1, 2, 3}}),
		mesh_hash(corners, Mesh_Detail{faces = {1, 3, 2}}),
		mesh_hash(corners, Mesh_Detail{image = Image_Id(1)}),
		mesh_hash(corners, Mesh_Detail{image = Image_Id(2)}),
	}
	for a, i in hashes {
		testing.expect(t, a != plain, "any detail changes the stamp")
		for b, j in hashes {
			testing.expectf(t, i == j || a != b, "details %d and %d have the same stamp", i, j)
		}
	}
	// kept under a key, a mesh that gets other colors is sent again
	defer models_stop()
	first := mesh_keep("hash:test", corners)
	again := mesh_keep("hash:test", corners)
	painted := mesh_keep("hash:test", corners, Mesh_Detail{colours = {{255, 0, 0, 255}}})
	testing.expect_value(t, first, again)
	testing.expect(t, painted != 0)
	testing.expect(t, mesh_hash(nil, Mesh_Detail{colours = {{1, 1, 1, 1}}}) == 0, "no corners, no stamp")
}
