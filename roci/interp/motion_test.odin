// SPDX-License-Identifier: 0BSD
package interp

import "core:math"
import "core:testing"

import "../"

@(test)
test_the_accelerometer_and_the_gyroscope_are_vectors_of_three_that_read_zero_with_no_sensor :: proc(t: ^testing.T) {
	p := run_text(t, `a = accelerometer
g = gyroscope
ax = a.x
az = a.z
draw [ background 0 ]
`, 1)
	defer finish(p)
	testing.expect_value(t, as_number(global_named(p, "ax")), 0)
	testing.expect_value(t, as_number(global_named(p, "az")), 0)
	testing.expect_value(t, len(p.errors), 0)
}

@(test)
test_a_sketch_reads_what_the_device_feels_each_frame :: proc(t: ^testing.T) {
	defer roci.feed_motion({}, {}, on = false)
	roci.feed_motion({0, 0, roci.STANDARD_GRAVITY}, {0, 0, 0})
	p := run_text(t, `down = 0
level = 0
spin = 0
draw [
  down = accelerometer.z
  level = accelerometer.x
  spin = gyroscope.z
]
`, 2)
	defer finish(p)
	testing.expect(t, abs(as_number(global_named(p, "down")) - 1) < 1e-9, "flat: z is 1")
	roci.feed_motion({-roci.STANDARD_GRAVITY, 0, 0}, {0, 0, math.PI / 2})
	roci.step()
	testing.expect(t, abs(as_number(global_named(p, "level")) - 1) < 1e-9, "tilted to the right: x is 1")
	testing.expect(t, abs(as_number(global_named(p, "spin")) + 90) < 1e-9, "a quarter turn a second counter-clockwise is -90 clockwise")
	testing.expect_value(t, len(p.errors), 0)
}

// The tilt example rolls the ball the way the device is tilted and keeps it in the window.
@(test)
test_the_tilt_example_rolls_the_ball_the_way_the_device_is_tilted :: proc(t: ^testing.T) {
	defer roci.feed_motion({}, {}, on = false)
	roci.feed_motion({-roci.STANDARD_GRAVITY * 0.5, 0, roci.STANDARD_GRAVITY * 0.8}, {})
	p := run_text(t, example_text("tilt"), 120)
	defer finish(p)
	ball := as_record(global_named(p, "ball"))
	pos := as_pair(read_field(p, ball, "pos"))
	testing.expect(t, pos.x > 300, "tilted to the right: the ball rolled to the right")
	testing.expect(t, abs(pos.y - 350) < 60, "and not up or down much")
	testing.expect(t, pos.x <= 400 - 26 + 1e-6, "it is held in by the wall")
	roci.feed_motion({0, roci.STANDARD_GRAVITY * 0.5, 0}, {})
	for _ in 0 ..< 600 {
		roci.step()
	}
	pos = as_pair(read_field(p, ball, "pos"))
	testing.expect(t, pos.y > 600, "held upright, the ball runs down the screen")
	testing.expect_value(t, len(p.errors), 0)
}
