// SPDX-License-Identifier: 0BSD
package roci

import "core:math"
import "core:testing"

import "platform"

@(private = "file")
near :: proc(a, b: [3]f64) -> bool {
	return abs(a.x - b.x) < 1e-9 && abs(a.y - b.y) < 1e-9 && abs(a.z - b.z) < 1e-9
}

@(test)
test_a_device_at_rest_reads_one_gravity_along_the_axis_that_points_at_the_earth :: proc(t: ^testing.T) {
	defer feed_motion({}, {}, on = false)
	g := STANDARD_GRAVITY
	// flat on a table, face up: the sensor feels the table push up along z, and the pull is into the screen
	feed_motion({0, 0, g}, {})
	testing.expect(t, near(accelerometer(), {0, 0, 1}), "flat, face up: { 0, 0, 1 }")
	// held upright in front of a person: the pull is down the screen
	feed_motion({0, g, 0}, {})
	testing.expect(t, near(accelerometer(), {0, 1, 0}), "upright: y down the screen is positive")
	// tilted to the right (the right edge lower): the sensor feels the push on its left, so the pull is to the right
	feed_motion({-g, 0, 0}, {})
	testing.expect(t, near(accelerometer(), {1, 0, 0}), "tilted right: x positive")
	feed_motion({g, 0, 0}, {})
	testing.expect(t, near(accelerometer(), {-1, 0, 0}), "tilted left: x negative")
	// face down on the table
	feed_motion({0, 0, -g}, {})
	testing.expect(t, near(accelerometer(), {0, 0, -1}), "face down: z negative")
}

@(test)
test_the_axes_follow_the_screen_when_it_is_turned :: proc(t: ^testing.T) {
	defer feed_motion({}, {}, on = false)
	g := STANDARD_GRAVITY
	// a phone held upright in landscape, its right side up (the natural top to the left): the sensor feels the push along its own +x
	feed_motion({g, 0, 0}, {}, .Quarter)
	testing.expect(t, near(accelerometer(), {0, 1, 0}), "landscape, right side up: the pull is down the screen")
	// the other landscape: the sensor feels it along -x
	feed_motion({-g, 0, 0}, {}, .Three_Quarters)
	testing.expect(t, near(accelerometer(), {0, 1, 0}), "landscape, left side up: the pull is down the screen")
	// upside down in portrait
	feed_motion({0, -g, 0}, {}, .Half)
	testing.expect(t, near(accelerometer(), {0, 1, 0}), "portrait upside down: the pull is down the screen")
	// landscape, right side up: the phone's natural top is to the left of the screen, so when it points at the sky the screen's left edge is the
	// high one and the pull is toward the right of the screen
	feed_motion({0, g, 0}, {}, .Quarter)
	testing.expect(t, near(accelerometer(), {1, 0, 0}), "landscape, right side up, left edge high: the pull is to the right")
	// the other landscape has the natural top to the right of the screen: pointing at the earth makes the right edge the low one
	feed_motion({0, -g, 0}, {}, .Three_Quarters)
	testing.expect(t, near(accelerometer(), {1, 0, 0}), "landscape, left side up, right edge low: the pull is to the right")
	feed_motion({0, g, 0}, {}, .Three_Quarters)
	testing.expect(t, near(accelerometer(), {-1, 0, 0}), "and the other way: to the left")
}

@(test)
test_the_gyroscope_is_in_degrees_a_second_about_the_screens_axes_clockwise_positive :: proc(t: ^testing.T) {
	defer feed_motion({}, {}, on = false)
	// a half turn a second counter-clockwise as the person sees it is about +z (toward them) in SDL's axes: clockwise is positive on the screen, so it is negative
	feed_motion({}, {0, 0, math.PI})
	turn := gyroscope()
	testing.expect(t, near(turn, {0, 0, -180}), "counter-clockwise about the line of sight is negative z")
	feed_motion({}, {math.PI / 2, 0, 0})
	testing.expect(t, near(gyroscope(), {90, 0, 0}), "about x it is the same")
	feed_motion({}, {0, math.PI / 2, 0})
	testing.expect(t, near(gyroscope(), {0, -90, 0}), "about y the axis is flipped with the screen's")
	feed_motion({}, {math.PI / 2, 0, 0}, .Quarter)
	testing.expect(t, near(gyroscope(), {0, -90, 0}), "turned a quarter, the x of the device is the y of the screen")
}

@(test)
test_a_device_with_no_sensors_reads_zero_and_the_four_turns_are_distinct :: proc(t: ^testing.T) {
	feed_motion({}, {}, on = false)
	begin()
	defer finish()
	testing.expect(t, near(accelerometer(), {}))
	testing.expect(t, near(gyroscope(), {}))
	seen := make(map[[3]f64]bool, context.temp_allocator)
	for r in platform.Rotation {
		seen[motion_to_screen({1, 2, 3}, r)] = true
	}
	testing.expect_value(t, len(seen), 4)
	// a turn and a half-turn together are a half turn: turning twice by a quarter is turning by a half
	for v in ([][3]f64{{1, 2, 3}, {-4, 5, -6}}) {
		once := motion_to_screen(v, .Quarter)
		// `once` is in the screen's axes (y down, z into it); the device's axes are the same turned and flipped, so undo that to turn again
		again := motion_to_screen({once.x, -once.y, -once.z}, .Quarter)
		testing.expect(t, near(again, motion_to_screen(v, .Half)), "two quarters are a half")
	}
}

@(test)
test_the_c_motion_functions_give_the_same_readings_as_the_values :: proc(t: ^testing.T) {
	defer feed_motion({}, {}, on = false)
	feed_motion({0, 0, STANDARD_GRAVITY}, {0, 0, math.PI})
	a, g := abi_accelerometer(), abi_gyroscope()
	testing.expect(t, abs(a.z - 1) < 1e-9 && a.x == 0)
	testing.expect(t, abs(g.z + 180) < 1e-9)
	feed_motion({}, {}, on = false)
	begin()
	defer finish()
	testing.expect_value(t, abi_accelerometer(), Abi_Vec3{})
}
