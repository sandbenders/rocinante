// SPDX-License-Identifier: 0BSD
package interp

import "core:testing"

import "../"
import "../platform"

// The tip of the chain: the translation of the last sphere in the scene, in the world.
@(private = "file")
arm_tip :: proc() -> [3]f32 {
	items := roci.scene_items(first_window())
	last := items[len(items) - 1]
	return {last.model[0][3], last.model[1][3], last.model[2][3]}
}

// The arm example is a hierarchy made of nested `push` blocks: a plane, a body and four limbs of a box and a joint each, and
// the mouse changes the bend at every joint, so the hand moves though only one number changed.
@(test)
test_the_arm_example_carries_each_limb_on_the_one_before_it :: proc(t: ^testing.T) {
	p := run_text(t, example_text("arm"), 2)
	defer finish(p)
	items := roci.scene_items(first_window())
	testing.expect_value(t, len(items), 10)
	straight := arm_tip()
	w := first_window()
	roci.step({platform.Mouse_Moved{window = platform.Window_Id(w), x = 640, y = 100}})
	roci.step()
	testing.expect_value(t, len(roci.scene_items(w)), 10)
	testing.expect(t, abs(as_number(global_named(p, "bend")) - 70) < 1e-6, "the right edge bends 70 degrees")
	bent := arm_tip()
	testing.expect(t, abs(bent.x - straight.x) + abs(bent.y - straight.y) > 20, "a bigger bend at every joint moves the hand")
	testing.expect_value(t, len(p.errors), 0)
}
