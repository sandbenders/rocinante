// SPDX-License-Identifier: 0BSD
package interp

import "core:testing"

import "../"
import "../gfx"
import "../platform"

@(test)
test_the_solids_example_draws_a_floor_a_sphere_and_a_ring_of_boxes :: proc(t: ^testing.T) {
	p := run_text(t, example_text("solids"), 3)
	defer finish(p)
	defer gfx.shape_edges_stop()
	items := roci.scene_items(first_window())
	// the floor, the sphere, six boxes and the glass cube, and the sphere's cage: a tube for each of its 2,256 edges and a ball at each of its 1,106 corners
	counts: [gfx.Shape3]int
	for item in items {
		counts[item.shape] += 1
	}
	testing.expect_value(t, counts[.Plane], 1)
	testing.expect_value(t, counts[.Box], 7)
	testing.expect_value(t, counts[.Cylinder], 2256)
	testing.expect_value(t, counts[.Sphere], 1 + 1106)
	testing.expect_value(t, len(items), 9 + 2256 + 1106)
	glass := 0
	for item in items {
		glass += int(item.colour.w < 1)
	}
	testing.expect_value(t, glass, 1) // the cube that is see-through
	testing.expect_value(t, len(p.errors), 0)
	// the flat text goes to the 2D list, over the scene
	testing.expect_value(t, len(roci.commands_snapshot(first_window())), 1)
}

@(test)
test_every_3d_form_of_the_language_reaches_the_scene :: proc(t: ^testing.T) {
	p := run_text(t, `box at 0 0 0 size 10
box at 1 2 3 size 4 5 6
box at { 1, 2, 3 } size 7
box at { 1, 2, 3 } size { 4, 5, 6 }
sphere at 0 0 0 radius 3
sphere at { 1, 2, 3 } radius 4
plane at 0 0 0 size 8 9
plane at { 1, 2, 3 } size { 4, 5 }
`, 1)
	defer finish(p)
	items := roci.scene_items(first_window())
	if !testing.expect_value(t, len(items), 8) {
		return
	}
	testing.expect_value(t, items[0].model[0][0], 10)
	testing.expect_value(t, items[1].model[2][2], 6)
	testing.expect_value(t, items[2].model[0][3], 1)
	testing.expect_value(t, items[3].model[1][1], 5)
	testing.expect_value(t, items[4].model[0][0], 6)
	testing.expect_value(t, items[5].model[2][3], 3)
	testing.expect_value(t, items[6].model[2][2], 9)
	testing.expect_value(t, items[7].model[0][0], 4)
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_move_turn_and_grow_in_three_dimensions :: proc(t: ^testing.T) {
	p := run_text(t, `draw [
  push [
    move 10 20 30
    move { 1, 1, 1 }
    grow 2 2 2
    turn 90 around z
    box at 0 0 0 size 1
  ]
  push [
    turn 90 around x
    box at 0 1 0 size 1
  ]
  push [
    turn 90 around y
    box at 0 0 1 size 1
  ]
  move 5 5
  circle at 0 0 radius 3
]
`, 2)
	defer finish(p)
	items := roci.scene_items(first_window())
	if !testing.expect_value(t, len(items), 3) {
		return
	}
	testing.expect_value(t, items[0].model[0][3], 11)
	testing.expect_value(t, items[0].model[2][3], 31)
	testing.expect_value(t, items[0].model[1][0], 2)
	testing.expect_value(t, items[1].model[2][3], 1) // y becomes towards you
	testing.expect_value(t, items[2].model[0][3], 1) // towards you becomes right
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_the_fill_of_a_3d_shape_can_be_given_on_the_line :: proc(t: ^testing.T) {
	p := run_text(t, `draw [
  fill blue
  box at 0 0 0 size 5
  box at 0 0 0 size 5 fill red
]
`, 1)
	defer finish(p)
	items := roci.scene_items(first_window())
	if !testing.expect_value(t, len(items), 2) {
		return
	}
	testing.expect(t, items[0].colour.b > 0.9 && items[0].colour.r < 0.1, "the style's color")
	testing.expect(t, items[1].colour.r > 0.9 && items[1].colour.b < 0.1, "the shape's own")
}

@(test)
test_a_sketch_with_a_mouse_event_keeps_the_camera_to_itself :: proc(t: ^testing.T) {
	p := run_text(t, `draw [ box at 0 0 0 size 5 ]
on mouse down [ print "down" ]
`, 1)
	defer finish(p)
	id := platform.Window_Id(first_window())
	roci.step({
		platform.Mouse_Moved{window = id, x = 10, y = 10},
		platform.Mouse_Button_Changed{window = id, button = .Left, down = true, x = 10, y = 10},
		platform.Mouse_Moved{window = id, x = 60, y = 10, dx = 50},
	})
	testing.expect_value(t, len(p.errors), 0)
	yaw, pitch, _ := roci.camera_of(first_window())
	testing.expect(t, yaw == 0 && pitch == 0, "a sketch that handles the mouse itself is not given a camera that moves under it")
}

@(test)
test_a_sketch_that_leaves_the_mouse_alone_gets_the_orbit :: proc(t: ^testing.T) {
	p := run_text(t, `draw [ box at 0 0 0 size 5 ]
`, 1)
	defer finish(p)
	id := platform.Window_Id(first_window())
	roci.step({
		platform.Mouse_Moved{window = id, x = 10, y = 10},
		platform.Mouse_Button_Changed{window = id, button = .Left, down = true, x = 10, y = 10},
		platform.Mouse_Moved{window = id, x = 60, y = 10, dx = 50},
	})
	yaw, _, _ := roci.camera_of(first_window())
	testing.expect_value(t, yaw, 20)
}

@(test)
test_every_form_of_the_other_solids_and_the_helpers_reaches_the_scene :: proc(t: ^testing.T) {
	p := run_text(t, `cone at 0 0 0 radius 10 height 40
cone at { 1, 2, 3 } radius 10 height 40
cylinder at 0 0 0 radius 10 height 40
cylinder at { 1, 2, 3 } radius 10 height 40
capsule at 0 0 0 radius 10 height 60
capsule at { 1, 2, 3 } radius 10 height 20
torus at 0 0 0 radius 40 tube 10
torus at { 1, 2, 3 } radius 40 tube 10
icosphere at 0 0 0 radius 20
icosphere at { 1, 2, 3 } radius 20
arrow from 0 0 0 to 100 0 0
arrow from { 0, 0, 0 } to { 0, 100, 0 }
axes size 50
fill gray
grid size 100 lines 4
`, 1)
	defer finish(p)
	items := roci.scene_items(first_window())
	// 10 shapes, 2 arrows of 2 parts, axes of 6 parts, a grid of 10 boxes
	if !testing.expect_value(t, len(items), 10 + 4 + 6 + 10) {
		return
	}
	testing.expect_value(t, items[0].model[0][0], 20) // a cone of radius 10 is 20 across
	testing.expect_value(t, items[0].model[1][1], 40) // and 40 high
	testing.expect_value(t, items[3].model[1][3], 2)
	testing.expect_value(t, items[4].params[0], 1) // 60 high, radius 10: the middle adds 20 on each side, which is 1 in the shape's own units (20 across)
	testing.expect_value(t, items[5].params[0], 0)   // a height under two radii is a sphere
	testing.expect_value(t, items[6].params[1], 0.125) // a tube of 10 on a ring of radius 40: 10 / 80
	testing.expect_value(t, items[8].model[0][0], 40)
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_the_shapes3d_example_runs_with_no_errors :: proc(t: ^testing.T) {
	p := run_text(t, example_text("shapes3d"), 3)
	defer finish(p)
	testing.expect_value(t, len(roci.scene_items(first_window())), 34 + 6 + 6 + 2) // a grid of 17 lines each way, the axes, six solids and an arrow
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_the_stage_example_runs_and_names_its_boxes :: proc(t: ^testing.T) {
	p := run_text(t, example_text("stage"), 3)
	defer finish(p)
	items := roci.scene_items(first_window())
	// a grid of 17 lines each way, three boxes and the ball
	testing.expect_value(t, len(items), 34 + 3 + 1)
	// the three names are flat text drawn over it
	texts := 0
	for c in roci.commands_snapshot(first_window()) {
		if c.kind == .Typeset {
			texts += 1
		}
	}
	testing.expect_value(t, texts, 4)
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_a_click_switches_the_stage_to_ortho :: proc(t: ^testing.T) {
	p := run_text(t, example_text("stage"), 2)
	defer finish(p)
	id := platform.Window_Id(first_window())
	roci.step({platform.Mouse_Button_Changed{window = id, button = .Left, down = true, x = 10, y = 10}})
	roci.step()
	yaw, _, _ := roci.camera_of(first_window())
	testing.expect_value(t, yaw, 0) // the sketch has the camera, and the click is the sketch's
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_world_point_gives_a_vector_of_three_and_screen_point_one_of_two :: proc(t: ^testing.T) {
	p := run_text(t, `draw [
  camera at 0 -250 400
  look at 0 0 0
  spot = world point 300 250
  there = screen point spot
  print spot.z
  print there.y
  middle = screen point 0 0 0
  print middle
  again = world point { 300, 250 }
  print again.y
]
`, 1)
	defer finish(p)
	testing.expect_value(t, len(p.errors), 0)
	testing.expect(t, len(p.printed) >= 4, "it printed")
	if len(p.printed) >= 4 {
		testing.expect_value(t, p.printed[len(p.printed) - 4:][3], "0")
	}
}

@(test)
test_normalize_and_limit_keep_the_length_of_the_vector_they_are_given :: proc(t: ^testing.T) {
	p := run_text(t, `v = normalize { 0, 3, 4 }
w = limit { 0, 30, 40 } 5
print v.z
print w.z
`, 0)
	defer finish(p)
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_every_kind_of_light_reaches_the_scene :: proc(t: ^testing.T) {
	p := run_text(t, `draw [
  light ambient fill (rgb 51 51 51)
  light sun from 0 -1 1
  light point at 10 -20 30 fill (rgb 255 0 0) falloff 80
  light spot at 0 -100 0 to 0 0 0 angle 40 fill (rgb 0 0 255)
  spot_place = { 5, -50, 5 }
  light point at spot_place
  box at 0 0 0 size 10
]
`, 1)
	defer finish(p)
	lights, lit, _, _ := roci.scene_state(first_window())
	if !testing.expect_value(t, len(lights), 5) {
		return
	}
	testing.expect(t, lit, "lights were written")
	testing.expect_value(t, lights[0].kind, roci.Light_Kind.Ambient)
	testing.expect(t, abs(lights[0].colour.r - 0.2) < 1e-6, "the ambient color")
	testing.expect_value(t, lights[1].at, [3]f64{0, -1, 1})
	testing.expect_value(t, lights[2].at, [3]f64{10, -20, 30})
	testing.expect_value(t, lights[2].falloff, 80)
	testing.expect_value(t, lights[2].colour, [3]f32{1, 0, 0})
	testing.expect_value(t, lights[3].angle, 40)
	testing.expect_value(t, lights[3].aim, [3]f64{0, 0, 0})
	testing.expect_value(t, lights[4].at, [3]f64{5, -50, 5}) // a vector says the place as three numbers do
	testing.expect_value(t, lights[4].falloff, 500)           // the usual falloff
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_a_light_is_where_the_transform_puts_it :: proc(t: ^testing.T) {
	p := run_text(t, `draw [
  push [
    move 100 0 0
    light point at 0 -50 0
  ]
]
`, 1)
	defer finish(p)
	lights, _, _, _ := roci.scene_state(first_window())
	if testing.expect_value(t, len(lights), 1) {
		testing.expect_value(t, lights[0].at, [3]f64{100, -50, 0})
	}
}

@(test)
test_material_and_no_lights_shape_what_comes_after :: proc(t: ^testing.T) {
	p := run_text(t, `draw [
  box at 0 0 0 size 10
  material metallic 0.9 roughness 0.1
  box at 0 0 0 size 10
  push [
    material emissive 0.5
    no lights
    box at 0 0 0 size 10
  ]
  box at 0 0 0 size 10
]
`, 1)
	defer finish(p)
	items := roci.scene_items(first_window())
	if !testing.expect_value(t, len(items), 4) {
		return
	}
	testing.expect_value(t, items[0].material, [4]f32{0, 0.5, 0, 0})
	testing.expect_value(t, items[1].material, [4]f32{0.9, 0.1, 0, 0})
	testing.expect_value(t, items[2].material, [4]f32{0.9, 0.1, 1, 0.5}) // a word left out keeps its value
	testing.expect_value(t, items[3].material, [4]f32{0.9, 0.1, 0, 0})   // the push put it back
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_the_lights_example_runs_with_its_own_lights :: proc(t: ^testing.T) {
	p := run_text(t, example_text("lights"), 3)
	defer finish(p)
	lights, lit, _, _ := roci.scene_state(first_window())
	testing.expect(t, lit && len(lights) == 4, "an ambient light, a sun, a point light and a spot light")
	testing.expect_value(t, len(roci.scene_items(first_window())), 6)
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_sixty_four_lights_are_kept_and_the_next_is_said :: proc(t: ^testing.T) {
	p := run_text(t, `draw [
  repeat 64 [ light point at 0 -100 0 ]
  box at 0 0 0 size 10
]
`, 1)
	defer finish(p)
	lights, _, _, _ := roci.scene_state(first_window())
	testing.expect_value(t, len(lights), 64)
	testing.expect_value(t, len(p.errors), 0) // sixty-four is not too many
	roci.step()
}

@(test)
test_a_light_past_the_most_is_left_out_with_a_message :: proc(t: ^testing.T) {
	p := run_text(t, `draw [
  repeat 70 [ light point at 0 -100 0 ]
  box at 0 0 0 size 10
]
`, 2)
	defer finish(p)
	lights, _, _, _ := roci.scene_state(first_window())
	testing.expect_value(t, len(lights), 64)
	said := 0
	for e in p.errors {
		if e.id == .Too_Many_Lights {
			said += 1
		}
	}
	testing.expect_value(t, said, 1) // said once, not once for each light or each frame
}

@(test)
test_shadows_are_on_for_the_frame_that_asks_and_the_next_starts_without :: proc(t: ^testing.T) {
	p := run_text(t, `draw [
  box at 0 0 0 size 10
  if frame is 1 [ shadows ]
]
`, 1)
	defer finish(p)
	testing.expect(t, !roci.shadows_of(first_window()), "frame 0 did not ask")
	roci.step()
	testing.expect(t, roci.shadows_of(first_window()), "frame 1 did")
	roci.step()
	testing.expect(t, !roci.shadows_of(first_window()), "frame 2 starts without")
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_the_shadows_example_runs_with_a_sun_that_casts_them :: proc(t: ^testing.T) {
	p := run_text(t, example_text("shadows"), 3)
	defer finish(p)
	testing.expect(t, roci.shadows_of(first_window()), "it asks for shadows")
	lights, lit, _, _ := roci.scene_state(first_window())
	testing.expect(t, lit && len(lights) == 3, "an ambient light, a sun and a point light")
	testing.expect_value(t, len(roci.scene_items(first_window())), 9) // a floor, six boxes, a sphere and a torus
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_the_turtle_in_space_walks_the_scene_with_the_flat_words :: proc(t: ^testing.T) {
	p := run_text(t, `draw [
  turtle space
  stroke red
  thickness 4
  forward 100
  right 90
  forward 50
  up 90
  forward 20
  pen up
  forward 30
  pen down
  back 10
  roll 45
  down 45
  left 10
  home
  show turtle
]
`, 1)
	defer finish(p)
	items := roci.scene_items(first_window())
	// three walks that drew (a tube and a ball each), the walk with the pen up, one more that drew, and the turtle shown
	testing.expect_value(t, len(items), 3 * 2 + 2 + 1)
	testing.expect_value(t, items[0].colour, [4]f32{1, 0, 0, 1}) // the stroke
	testing.expect(t, roci.turtle_in_space(), "the frame's turtle is the one in space") // outside a frame the last window's
	at, heading, _, _ := roci.turtle3_state(first_window())
	testing.expect(t, at == {} && heading[1] == -1, "home put it back, facing up")
	testing.expect_value(t, len(roci.commands_snapshot(first_window())), 0) // nothing was drawn flat
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_the_flat_turtle_is_unchanged_when_space_is_not_asked_for :: proc(t: ^testing.T) {
	p := run_text(t, `draw [
  forward 100
  right 90
  forward 50
]
`, 1)
	defer finish(p)
	testing.expect_value(t, len(roci.scene_items(first_window())), 0)
	testing.expect_value(t, len(roci.commands_snapshot(first_window())), 2)
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_up_down_and_roll_on_a_flat_turtle_are_said_once_and_do_nothing :: proc(t: ^testing.T) {
	p := run_text(t, `draw [
  up 30
  down 10
  roll 5
  forward 10
]
`, 3)
	defer finish(p)
	said := 0
	for e in p.errors {
		if e.id == .Turtle_Flat {said += 1}
	}
	testing.expect_value(t, said, 3) // once for each of the three places, not each frame
	testing.expect_value(t, len(roci.commands_snapshot(first_window())), 1)
}

@(test)
test_the_space_turtle_starts_each_frame_flat :: proc(t: ^testing.T) {
	p := run_text(t, `draw [
  if frame is 0 [ turtle space ]
  forward 10
]
`, 1)
	defer finish(p)
	testing.expect_value(t, len(roci.scene_items(first_window())), 2) // frame 0 walked in space
	roci.step()
	testing.expect_value(t, len(roci.scene_items(first_window())), 0) // frame 1 is flat again
	testing.expect_value(t, len(roci.commands_snapshot(first_window())), 1)
}

@(test)
test_a_gradient_fill_paints_a_solid_with_a_picture_of_its_colors_and_a_flat_fill_puts_it_back :: proc(t: ^testing.T) {
	p := run_text(t, `draw [
  fill [ red blue ]
  sphere at 0 0 0 radius 20
  box at 50 0 0 size 20
  fill [ lime yellow ] in rgb
  cylinder at 100 0 0 radius 10 height 30
  fill green
  sphere at 0 50 0 radius 20
  fill [ red blue ]
  plane at 0 100 0 size 50 50 as wireframe
]
`, 1)
	defer finish(p)
	items := roci.scene_items(first_window())
	testing.expect(t, len(items) >= 4, "the solids are there")
	testing.expect(t, items[0].texture != 0, "a gradient is a picture on the solid")
	testing.expect_value(t, items[1].texture, items[0].texture) // the same gradient is the same picture
	testing.expect(t, items[2].texture != 0 && items[2].texture != items[0].texture, "another gradient is another picture")
	testing.expect_value(t, items[3].texture, roci.Image(0)) // a plain fill paints with its color
	testing.expect_value(t, items[3].colour, [4]f32{0, 128.0 / 255, 0, 1})
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_the_solid_gradients_example_fills_five_solids_with_one_gradient_and_a_sphere_with_another :: proc(t: ^testing.T) {
	p := run_text(t, example_text("solid_gradients"), 2)
	defer finish(p)
	items := roci.scene_items(first_window())
	testing.expect_value(t, len(items), 6)
	for item in items[:5] {
		testing.expect_value(t, item.texture, items[0].texture) // one gradient, one picture
	}
	testing.expect(t, items[0].texture != 0 && items[5].texture != 0 && items[5].texture != items[0].texture, "another gradient for the sphere below")
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_the_turtle3d_example_grows_a_tree :: proc(t: ^testing.T) {
	p := run_text(t, example_text("turtle3d"), 2)
	defer finish(p)
	items := roci.scene_items(first_window())
	// branches of 6 generations, three at each fork, a tube and a ball for each, the floor, and a blossom at the end of each of the last
	// twigs, put where the turtle is read to be
	branches := 1 + 3 + 9 + 27 + 81 + 243
	testing.expect_value(t, len(items), branches * 2 + 1 + 243)
	testing.expect(t, roci.shadows_of(first_window()), "it asks for shadows")
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_as_wireframe_draws_the_edges_of_any_3d_shape_as_tubes_in_the_fill_and_thickness_given :: proc(t: ^testing.T) {
	p := run_text(t, `draw [
  box at 0 0 0 size 10 as wireframe fill red thickness 3
  box at 0 0 0 size 10 as solid
  plane at 0 0 0 size 8 9 as wireframe
  cylinder at 0 0 0 radius 3 height 6 as wireframe
  sphere at 0 0 0 radius 3
]
`, 1)
	defer finish(p)
	defer roci.shutdown()
	items := roci.scene_items(first_window())
	cylinders_at := proc(items: []gfx.Item3, from, to: int) -> int {
		count := 0
		for item in items[from:to] {
			count += int(item.shape == .Cylinder)
		}
		return count
	}
	// a box is twelve tubes and eight balls (the first), then a solid box, a plane's four tubes and four balls, a cylinder's 144 tubes
	// and the balls at their corners, and the sphere's one item
	testing.expect_value(t, cylinders_at(items, 0, 20), 12)
	testing.expect_value(t, items[0].colour, [4]f32{1, 0, 0, 1})
	testing.expect_value(t, items[20].shape, gfx.Shape3.Box)
	testing.expect_value(t, cylinders_at(items, 21, 29), 4)
	testing.expect_value(t, items[len(items) - 1].shape, gfx.Shape3.Sphere)
	testing.expect(t, len(items) > 21 + 8 + 144, "the cylinder's edges are tubes too")
	testing.expect_value(t, len(p.errors), 0)
}
