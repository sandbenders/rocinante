package platform

import "core:testing"

@(test)
test_a_window_the_shape_of_the_device_is_upright_or_upside_down :: proc(t: ^testing.T) {
	// a phone that is naturally portrait, with a portrait window: SDL's quarter turn cannot be right
	testing.expect_value(t, settled_rotation(1, false, false), Rotation.Natural)
	testing.expect_value(t, settled_rotation(3, false, false), Rotation.Natural)
	// and what fits is kept, upside down too
	testing.expect_value(t, settled_rotation(0, false, false), Rotation.Natural)
	testing.expect_value(t, settled_rotation(2, false, false), Rotation.Half)
}

@(test)
test_a_window_turned_from_the_device_is_a_quarter_turn_one_way_or_the_other :: proc(t: ^testing.T) {
	// a naturally portrait phone with a landscape window: SDL says which quarter turn, and when it says upright it is a quarter
	testing.expect_value(t, settled_rotation(1, false, true), Rotation.Quarter)
	testing.expect_value(t, settled_rotation(3, false, true), Rotation.Three_Quarters)
	testing.expect_value(t, settled_rotation(0, false, true), Rotation.Quarter)
	testing.expect_value(t, settled_rotation(2, false, true), Rotation.Quarter)
}

@(test)
test_a_device_that_is_naturally_landscape_is_read_the_same_way_round :: proc(t: ^testing.T) {
	// a naturally landscape tablet: a landscape window is upright, a portrait one is turned a quarter
	testing.expect_value(t, settled_rotation(0, true, true), Rotation.Natural)
	testing.expect_value(t, settled_rotation(1, true, true), Rotation.Natural)
	testing.expect_value(t, settled_rotation(1, true, false), Rotation.Quarter)
	testing.expect_value(t, settled_rotation(3, true, false), Rotation.Three_Quarters)
	testing.expect_value(t, settled_rotation(0, true, false), Rotation.Quarter)
}
