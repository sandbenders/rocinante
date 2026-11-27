// SPDX-License-Identifier: 0BSD
package interp

import "core:os"
import "core:strings"
import "core:testing"

import "../"
import "../folder"
import "../gfx"
import "../lang"

// A sketch folder holding the box-and-cone ship of tests/models (`tools/model` writes it) and the example's textured one, for tests of what `model` finds.
make_model_folder :: proc(t: ^testing.T, name: string) -> string {
	root := strings.concatenate({"output/tests/", name}, context.temp_allocator)
	_ = os.remove_all(root)
	testing.expect(t, folder.ensure_directory(strings.concatenate({root, "/assets/3d-models"}, context.temp_allocator)))
	ship, err := os.read_entire_file("tests/models/ship.glb", context.temp_allocator)
	testing.expect(t, err == nil)
	testing.expect(t, os.write_entire_file(strings.concatenate({root, "/assets/3d-models/ship.glb"}, context.temp_allocator), ship) == nil)
	for file in ([?]string{"striker.obj", "striker.mtl", "striker.png"}) {
		bytes, read_error := os.read_entire_file(strings.concatenate({"examples/model/assets/3d-models/", file}, context.temp_allocator), context.temp_allocator)
		testing.expect(t, read_error == nil)
		testing.expect(t, os.write_entire_file(strings.concatenate({root, "/assets/3d-models/", file}, context.temp_allocator), bytes) == nil)
	}
	testing.expect(t, os.write_entire_file(strings.concatenate({root, "/sketch.roci"}, context.temp_allocator), transmute([]byte)string("circle at 1 1 radius 1\n")) == nil)
	return root
}

run_in_folder :: proc(t: ^testing.T, root, text: string, frames: int) -> ^Interp {
	roci.start_headless(1)
	p, ok := load(strings.concatenate({root, "/sketch.roci"}, context.temp_allocator), text)
	if !ok {
		testing.expectf(t, false, "the sketch has errors:\n%s", lang.render_all(p.src, p.checked.diagnostics, context.temp_allocator))
		return p
	}
	p.home = strings.concatenate({root, "/sketch.roci"}, context.temp_allocator)
	start(p)
	for _ in 0 ..< frames {
		roci.step()
	}
	return p
}

@(test)
test_a_model_is_found_by_name_and_drawn_a_part_at_a_time :: proc(t: ^testing.T) {
	root := make_model_folder(t, "model_found")
	p := run_in_folder(t, root, "draw [ model \"ship.glb\" at 0 0 0 size 100 ]\n", 2)
	defer finish(p)
	items := roci.scene_items(first_window())
	// the ship is eight pieces, each with a mesh and a material of its own
	if !testing.expect_value(t, len(items), 8) {
		return
	}
	for item in items {
		testing.expect_value(t, item.shape, gfx.Shape3.Model)
	}
	testing.expect(t, items[0].material[0] > 0.6 && items[0].material[0] < 0.8, "the hull's metal came with the model")
	testing.expect(t, items[7].material[3] > 0.9, "the engines glow, from their emissive color")
	testing.expect_value(t, len(p.errors), 0)
	testing.expect_value(t, len(roci.scene_items(first_window())), 8)
}

@(test)
test_a_model_is_fitted_to_its_size_and_put_at_its_place :: proc(t: ^testing.T) {
	root := make_model_folder(t, "model_fit")
	p := run_in_folder(t, root, "draw [ model \"ship.glb\" at 10 20 30 size 200 ]\n", 1)
	defer finish(p)
	// the middle of the box the model holds, taken through each item, is the place, and the longest side is the size
	low, high := [3]f32{1e9, 1e9, 1e9}, [3]f32{-1e9, -1e9, -1e9}
	data := gfx.model_data(roci.scene_items(first_window())[0].model_id)
	if !testing.expect(t, data != nil, "the model is kept") {
		return
	}
	for item in roci.scene_items(first_window()) {
		for corner in 0 ..< 8 {
			p := [3]f32{data.low.x if corner & 1 == 0 else data.high.x, data.low.y if corner & 2 == 0 else data.high.y, data.low.z if corner & 4 == 0 else data.high.z}
			w: [3]f32
			for row in 0 ..< 3 {
				w[row] = item.model[row][0] * p.x + item.model[row][1] * p.y + item.model[row][2] * p.z + item.model[row][3]
			}
			for axis in 0 ..< 3 {
				low[axis], high[axis] = min(low[axis], w[axis]), max(high[axis], w[axis])
			}
		}
	}
	middle := (low + high) / 2
	size := high - low
	testing.expect(t, abs(middle.x - 10) < 1e-3 && abs(middle.y - 20) < 1e-3 && abs(middle.z - 30) < 1e-3, "the middle is where it was put")
	testing.expect(t, abs(max(size.x, size.y, size.z) - 200) < 1e-2, "the longest side is the size")
}

@(test)
test_a_model_can_be_given_a_vector_and_follows_the_transform :: proc(t: ^testing.T) {
	root := make_model_folder(t, "model_vector")
	p := run_in_folder(t, root, "draw [\n  push [\n    move 100 0 0\n    model \"ship.glb\" at { 0, 0, 0 } size 50\n  ]\n]\n", 1)
	defer finish(p)
	items := roci.scene_items(first_window())
	if testing.expect_value(t, len(items), 8) {
		testing.expect(t, items[0].model[0][3] > 90, "moved by the transform of the moment")
	}
}

@(test)
test_a_model_that_is_not_there_is_said_once_and_draws_nothing :: proc(t: ^testing.T) {
	root := make_model_folder(t, "model_missing")
	p := run_in_folder(t, root, "draw [ model \"nothing.glb\" at 0 0 0 size 100 ]\n", 5)
	defer finish(p)
	testing.expect_value(t, len(roci.scene_items(first_window())), 0)
	said := 0
	for e in p.errors {
		if e.id == .Model_Missing {said += 1}
	}
	testing.expect_value(t, said, 1)
}

@(test)
test_a_file_that_is_not_a_model_is_unreadable :: proc(t: ^testing.T) {
	root := make_model_folder(t, "model_broken")
	testing.expect(t, os.write_entire_file(strings.concatenate({root, "/assets/3d-models/broken.glb"}, context.temp_allocator), transmute([]byte)string("not a model")) == nil)
	p := run_in_folder(t, root, "draw [ model \"broken.glb\" at 0 0 0 size 100 ]\n", 2)
	defer finish(p)
	testing.expect_value(t, len(roci.scene_items(first_window())), 0)
	found := false
	for e in p.errors {
		found ||= e.id == .Model_Unreadable
	}
	testing.expect(t, found, "the file is said not to be a model")
}

@(test)
test_a_model_edited_while_the_sketch_runs_is_read_again :: proc(t: ^testing.T) {
	root := make_model_folder(t, "model_edited")
	p := run_in_folder(t, root, "draw [ model \"ship.glb\" at 0 0 0 size 100 ]\n", 2)
	defer finish(p)
	first := roci.scene_items(first_window())[0].model_id
	testing.expect_value(t, gfx.model_version(first), 1)
	// the same file with another time is the same model, in a new version
	path := strings.concatenate({root, "/assets/3d-models/ship.glb"}, context.temp_allocator)
	data, _ := os.read_entire_file(path, context.temp_allocator)
	again, error := roci.add_model(strings.concatenate({root, "/assets/3d-models/ship.glb"}, context.temp_allocator), 12345, data)
	testing.expect_value(t, error, gfx.Gltf_Error.None)
	testing.expect_value(t, again, first)
	testing.expect_value(t, gfx.model_version(first), 2)
	// a stamp that is already known gives the number without reading
	found, ok := roci.find_model(strings.concatenate({root, "/assets/3d-models/ship.glb"}, context.temp_allocator), 12345)
	testing.expect(t, ok && found == first, "found by its path and stamp")
	_, ok = roci.find_model("elsewhere.glb", 1)
	testing.expect(t, !ok, "an unknown path is not found")
}

@(test)
test_a_gltf_file_reads_only_the_files_beside_it :: proc(t: ^testing.T) {
	model_directory = "output/tests/neighbours"
	_ = os.remove_all(model_directory)
	testing.expect(t, folder.ensure_directory(model_directory))
	testing.expect(t, os.write_entire_file("output/tests/neighbours/data.bin", transmute([]byte)string("abcd")) == nil)
	bytes, ok := model_neighbour("data.bin")
	testing.expect(t, ok && string(bytes) == "abcd", "a file beside it")
	for bad in ([?]string{"", "../x.bin", "/etc/passwd", "a/../b", "C:\\x", "http://x/y.bin", "a\\b"}) {
		_, found := model_neighbour(bad)
		testing.expectf(t, !found, "`%s` is not read", bad)
	}
	_, found := model_neighbour("nothing.bin")
	testing.expect(t, !found, "a file that is not there")
}

@(test)
test_the_model_example_runs_with_its_ship :: proc(t: ^testing.T) {
	// the example's own folder, which is where its model is
	roci.start_headless(1)
	p, ok := load("examples/model/sketch.roci", example_text("model"))
	if !testing.expect(t, ok, "the example checks") {
		return
	}
	start(p)
	for _ in 0 ..< 3 {
		roci.step()
	}
	defer finish(p)
	testing.expect_value(t, len(p.errors), 0)
	defer gfx.shape_edges_stop()
	counts: [gfx.Shape3]int
	for item in roci.scene_items(first_window()) {
		counts[item.shape] += 1
	}
	testing.expect_value(t, counts[.Model], 1) // the ship (one material, one part)
	testing.expect_value(t, counts[.Plane], 1) // and the floor
	testing.expect(t, counts[.Cylinder] > 100, "and the wireframe copy of the ship, a tube for each of its edges")
	testing.expect(t, roci.shadows_of(first_window()), "it asks for shadows")
}

@(test)
test_an_obj_model_is_found_by_name_and_wears_its_picture :: proc(t: ^testing.T) {
	root := make_model_folder(t, "model_obj")
	p := run_in_folder(t, root, "draw [ model \"striker.obj\" at 0 0 0 size 100 ]\n", 2)
	defer finish(p)
	items := roci.scene_items(first_window())
	// one material, one part
	if !testing.expect_value(t, len(items), 1) {
		return
	}
	data := gfx.model_data(items[0].model_id)
	if !testing.expect(t, data != nil, "the model is kept") {
		return
	}
	testing.expect(t, data.parts[0].textures[.Colour] != 0, "the painted picture came with it")
	testing.expect(t, gfx.image_data(data.parts[0].textures[.Colour]) != nil, "and is kept")
	testing.expect_value(t, data.lost_textures, 0)
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_a_model_whose_picture_is_not_beside_it_draws_plain_and_says_so_once :: proc(t: ^testing.T) {
	root := make_model_folder(t, "model_lost_picture")
	// the same ship, with a material that names a picture that is not there
	testing.expect(t, os.write_entire_file(strings.concatenate({root, "/assets/3d-models/striker.mtl"}, context.temp_allocator), transmute([]byte)string("newmtl Texture\nKd 0.9 0.1 0.1\nmap_Kd gone.png\n")) == nil)
	p := run_in_folder(t, root, "draw [ model \"striker.obj\" at 0 0 0 size 100 ]\n", 5)
	defer finish(p)
	testing.expect_value(t, len(roci.scene_items(first_window())), 1)
	said := 0
	for e in p.errors {
		if e.id == .Model_Texture {said += 1}
	}
	testing.expect_value(t, said, 1)
}

@(test)
test_the_triangles_of_a_model_make_a_shape_that_collision_takes :: proc(t: ^testing.T) {
	root := make_model_folder(t, "model_triangles")
	text := `ship = { triangles: triangles "striker.obj" at 0 0 0 size 100 }
print (count ship.triangles % 3)
print ((count ship.triangles) > 300)
print (touching { 0, 0, 0 } ship)
print (touching { 1000, 0, 0 } ship)
print (touching { pos: { 1000, 0, 0 }, radius: 10 } ship)
bounds = { pos: { 0, 0, 0 }, size: { 100, 100, 100 } }
print (hits { 0, 0, 0 } [ ship bounds ])`
	p := run_in_folder(t, root, text, 1)
	defer finish(p)
	testing.expect_value(t, len(p.errors), 0)
	// the count of corners is a multiple of three, there are many, and the far point touches nothing
	testing.expect(t, len(p.printed) >= 5, "it printed")
	if len(p.printed) >= 5 {
		testing.expect_value(t, p.printed[0], "0")
		testing.expect_value(t, p.printed[1], "true")
		testing.expect_value(t, p.printed[3], "false")
		testing.expect_value(t, p.printed[4], "false")
	}
}

@(test)
test_a_ray_through_the_middle_of_the_window_meets_what_the_camera_looks_at :: proc(t: ^testing.T) {
	text := `ball = { pos: { 0, 0, 0 }, radius: 50 }
wall = { pos: { 0, 0, -200 }, size: { 400, 400, 10 } }
draw [
  camera at 0 0 500
  look at 0 0 0
  sight = ray { width / 2, height / 2 }
  h = cast sight [ wall ball ]
  print (round h.distance)
  print (round h.point.z)
  print sight.from
  print (round sight.to.z)
]`
	p := run_text(t, text, 1)
	defer finish(p)
	testing.expect_value(t, len(p.errors), 0)
	if testing.expect(t, len(p.printed) >= 4, "it printed") {
		testing.expect_value(t, p.printed[0], "450")
		testing.expect_value(t, p.printed[1], "50")
		testing.expect_value(t, p.printed[2], "{ 0, 0, 500 }")
		testing.expect_value(t, p.printed[3], "-99500")
	}
}

@(test)
test_a_model_as_a_wireframe_is_its_edges_as_tubes_in_the_fill :: proc(t: ^testing.T) {
	root := make_model_folder(t, "model_wire")
	p := run_in_folder(t, root, "draw [\n  fill gold\n  model \"ship.glb\" at 0 0 0 size 100 as wireframe thickness 2\n  model \"ship.glb\" at 200 0 0 size 100\n]\n", 2)
	defer finish(p)
	defer gfx.shape_edges_stop()
	items := roci.scene_items(first_window())
	tubes, balls, parts := 0, 0, 0
	for item in items {
		#partial switch item.shape {
		case .Cylinder: tubes += 1
		case .Sphere:   balls += 1
		case .Model:    parts += 1
		}
	}
	testing.expect(t, tubes > 12, "the ship's edges are tubes")
	testing.expect(t, balls > 8, "and a ball at each of their ends")
	testing.expect_value(t, parts, 8) // the second ship is the solid one, a part at a time
	testing.expect_value(t, items[0].colour, [4]f32{1, 215.0 / 255, 0, 1})
	testing.expect_value(t, len(p.errors), 0)
}
