// SPDX-License-Identifier: 0BSD
package interp

import "core:testing"

import "../"
import "../gfx"

@(test)
test_an_svg_with_a_depth_is_a_solid_in_the_scene_and_without_one_is_flat_as_always :: proc(t: ^testing.T) {
	root := make_svg_folder(t, "svg_solid_depth")
	p := run_in_folder(t, root, "draw [\n  svg \"badge.svg\" at 0 0 size 100 50 depth 20\n  svg \"badge.svg\" at 0 0 size 100 50\n]\n", 2)
	defer finish(p)
	items := roci.scene_items(first_window())
	if !testing.expect_value(t, len(items), 1) {return}
	testing.expect_value(t, items[0].shape, gfx.Shape3.Model)
	data := gfx.model_data(items[0].model_id)
	if !testing.expect(t, data != nil && len(data.indices) > 0, "the shapes of the drawing are blocks") {return}
	depth := data.high.z - data.low.z
	testing.expect(t, depth >= 20 && depth < 30, "as deep as asked, and a little more for the layers")
	testing.expect_value(t, data.low.x, 0)
	testing.expect_value(t, data.high.x, 100)
	testing.expect(t, len(paths_drawn()) > 0, "the one without a depth is drawn flat")
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_one_svg_call_in_a_loop_makes_each_solid_its_own_and_one_drawn_again_is_made_once :: proc(t: ^testing.T) {
	root := make_svg_folder(t, "svg_solid_loop")
	p := run_in_folder(t, root, "draw [\n  for i from 1 to 3 [\n    push [\n      move (i * 120) 0 0\n      svg \"badge.svg\" at 0 0 depth 10\n    ]\n  ]\n]\n", 2)
	defer finish(p)
	items := roci.scene_items(first_window())
	if !testing.expect_value(t, len(items), 3) {return}
	testing.expect(t, items[0].model_id != items[1].model_id && items[1].model_id != items[2].model_id, "a solid for each time round")
	id := items[0].model_id
	for _ in 0 ..< 3 {
		roci.step()
	}
	testing.expect_value(t, gfx.model_version(id), 1) // drawn every frame from the same drawing, it is sent once
}

@(test)
test_an_svg_with_a_depth_that_is_not_above_zero_or_a_file_that_is_not_there_draws_no_solid :: proc(t: ^testing.T) {
	root := make_svg_folder(t, "svg_solid_none")
	p := run_in_folder(t, root, "draw [\n  svg \"badge.svg\" at 0 0 depth 0\n  svg \"badge.svg\" at 0 0 depth -5\n  svg \"nothing.svg\" at 0 0 depth 10\n]\n", 2)
	defer finish(p)
	testing.expect_value(t, len(roci.scene_items(first_window())), 0)
}

@(test)
test_the_svg_solid_example_turns_a_thick_badge_beside_a_thin_one :: proc(t: ^testing.T) {
	roci.start_headless(1)
	p, ok := load("sketch.roci", example_text("svg_solid"))
	testing.expect(t, ok)
	p.path = "examples/svg_solid/sketch.roci"
	start(p)
	roci.step()
	roci.step()
	defer finish(p)
	items := roci.scene_items(first_window())
	testing.expect_value(t, len(items), 3) // the floor and the two badges
	testing.expect(t, roci.shadows_of(first_window()), "they cast shadows")
	testing.expect_value(t, len(p.errors), 0)
}
