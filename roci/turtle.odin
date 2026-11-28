// SPDX-License-Identifier: 0BSD
//
// The turtle verbs. Each window has its own turtle, which starts every frame in
// the middle of the window facing up; `right` turns it clockwise, as `turn` turns
// the canvas. Its lines are drawn in the stroke, or in black while the stroke is
// off, and `push` saves where it is (gfx/turtle.odin holds the rules).
package roci

import "core:math"
import "gfx"

@(private = "file")
turtle_home_point :: proc(w: ^Win) -> [2]f64 {
	return {f64(w.width) / 2, f64(w.height) / 2}
}

// `forward 100` walks the turtle; `forward rain by 10` moves a sound ahead (sound.odin).
forward :: proc{forward_distance, forward_sound}

// Walks the turtle forward, drawing a line while the pen is down.
forward_distance :: proc(distance: f64) {
	w := current_win()
	if scene := &w.list.scene; scene.turtle.on {
		gfx.turtle3_forward(scene, distance, f64(w.list.style.thickness), turtle3_ink(&w.list))
		return
	}
	gfx.turtle_forward(&w.list, distance, turtle_home_point(w))
}

// Walks the turtle backwards, without turning it round.
back :: proc(distance: f64) {
	forward(-distance)
}

// Turns the turtle anticlockwise, in degrees.
left :: proc(degrees: f64) {
	if scene := &current_list().scene; scene.turtle.on {
		gfx.turtle3_right(scene, -degrees)
		return
	}
	gfx.turtle_right(current_list(), -degrees)
}

// Turns the turtle clockwise, in degrees.
right :: proc(degrees: f64) {
	if scene := &current_list().scene; scene.turtle.on {
		gfx.turtle3_right(scene, degrees)
		return
	}
	gfx.turtle_right(current_list(), degrees)
}

// Lifts the pen: the turtle moves without drawing.
pen_up :: proc() {
	if scene := &current_list().scene; scene.turtle.on {
		gfx.turtle3_pen(scene, false)
		return
	}
	gfx.turtle_pen(current_list(), false)
}

// Puts the pen down: the turtle draws as it moves.
pen_down :: proc() {
	if scene := &current_list().scene; scene.turtle.on {
		gfx.turtle3_pen(scene, true)
		return
	}
	gfx.turtle_pen(current_list(), true)
}

// Sends the turtle back to the middle of the window, facing up, without drawing.
home :: proc() {
	if scene := &current_list().scene; scene.turtle.on {
		gfx.turtle3_home(scene)
		return
	}
	gfx.turtle_home(current_list())
}

// Where the turtle is in the current window, for tests and tools.
turtle_position :: proc() -> [2]f64 {
	w := current_win()
	return gfx.turtle_position(&w.list, turtle_home_point(w))
}

// Where the turtle is, which way it faces and whether its pen is down: what a
// sketch reads as `turtle`. A sketch with the turtle in space reads the three-number position and the three directions as
// well: the turtle's own when it walks the scene, and for a flat turtle the same in the plane of the window (the screen's z
// is 0, and the directions are the ones a turtle in space starts with, turned by the angle).
Turtle_State :: struct {
	pos:     [2]f64, // in the coordinates shapes are drawn in
	angle:   f64,    // degrees clockwise from up, from 0 up to but not including 360
	down:    bool,   // whether moving draws
	in_space: bool,  // the turtle walks the 3D scene (`turtle space`); `pos3` and the directions are then the scene's
	pos3:    [3]f64, // where it is in space (with a z of 0 for a flat turtle)
	forward: [3]f64, // the way it faces
	up:      [3]f64, // where its top is
	right:   [3]f64, // where its right side is
}

// The current window's turtle.
turtle_state :: proc() -> Turtle_State {
	w := current_win()
	if scene := &w.list.scene; scene.turtle.on {
		forward, up, right := gfx.turtle3_axes(&scene.turtle)
		forward, up, right = clean_axis(forward), clean_axis(up), clean_axis(right)
		// the angle the turtle faces on the screen: clockwise from up, as the flat turtle says it, and 0 for a turtle that faces
		// straight at the viewer or away from them, which has no way on the screen
		angle := 0.0
		if forward.x != 0 || forward.y != 0 {
			angle = math.to_degrees(math.atan2(forward.x, -forward.y))
		}
		if angle < 0 {
			angle += 360
		}
		if angle >= 360 {
			angle = 0
		}
		return {
			pos = {scene.turtle.at.x, scene.turtle.at.y},
			angle = angle,
			down = !scene.turtle.pen_up,
			in_space = true,
			pos3 = scene.turtle.at,
			forward = forward,
			up = up,
			right = right,
		}
	}
	pos := gfx.turtle_position(&w.list, turtle_home_point(w))
	angle := gfx.turtle_angle(&w.list)
	sine, cosine := sin_deg(angle), cos_deg(angle)
	return {
		pos = pos,
		angle = angle,
		down = gfx.turtle_is_down(&w.list),
		pos3 = {pos.x, pos.y, 0},
		forward = clean_axis({sine, -cosine, 0}),
		up = {0, 0, 1},
		right = clean_axis({cosine, sine, 0}),
	}
}

// A direction without the rounding noise of the turns that made it (6e-17 for 0, and a minus sign on a zero), which a sketch
// would otherwise print and compare: what is within a billionth of a whole number is that whole number.
@(private = "file")
clean_axis :: proc(v: [3]f64) -> [3]f64 {
	clean :: proc(x: f64) -> f64 {
		rounded := math.round(x)
		if abs(x - rounded) < 1e-9 {
			return rounded + 0 // no minus sign on a zero
		}
		return x
	}
	return {clean(v.x), clean(v.y), clean(v.z)}
}

// Draws the turtle itself where it is, pointing the way it faces.
show_turtle :: proc() {
	w := current_win()
	if scene := &w.list.scene; scene.turtle.on {
		gfx.turtle3_show(scene, turtle3_ink(&w.list))
		return
	}
	gfx.turtle_show(&w.list, turtle_home_point(w))
}

// ---- the turtle in space (gfx/turtle3.odin) ----

// What the turtle in space draws with: the stroke, or black while the stroke is off, as the flat one does.
@(private = "file")
turtle3_ink :: proc(list: ^gfx.Command_List) -> Colour {
	return list.style.stroke if list.style.stroke_on else gfx.TURTLE_INK
}

// Makes the window's turtle for the rest of the frame the one that walks the 3D scene, from the origin
// facing up the screen: `forward`, `left`, `right`, `pen up`, `pen down`, `home` and `show turtle` then
// act on it, and `up`, `down` and `roll` turn it in the other ways.
turtle_space :: proc() {
	scene := &current_list().scene
	if !scene.turtle.on {
		scene.turtle = gfx.Turtle3{on = true, pen_up = scene.turtle.pen_up}
	}
}

// Whether the window's turtle is the one in space.
turtle_in_space :: proc() -> bool {
	return current_list().scene.turtle.on
}

// Tips the turtle's nose towards its top, in degrees. Gives false when the turtle is flat, which turns nothing.
turtle_up :: proc(degrees: f64) -> bool {
	scene := &current_list().scene
	if !scene.turtle.on {
		return false
	}
	gfx.turtle3_up(scene, degrees)
	return true
}

// Tips the turtle's nose away from its top.
turtle_down :: proc(degrees: f64) -> bool {
	return turtle_up(-degrees)
}

// Rolls the turtle about the way it faces, its top going to the right, in degrees.
turtle_roll :: proc(degrees: f64) -> bool {
	scene := &current_list().scene
	if !scene.turtle.on {
		return false
	}
	gfx.turtle3_roll(scene, degrees)
	return true
}

// Where the turtle in space is, which way it faces and where its top and right side are, for tests and tools.
turtle3_state :: proc(w: Window) -> (at, heading, top, side: [3]f64) {
	if win := win_for(w); win != nil {
		t := &win.list.scene.turtle
		h, u, s := gfx.turtle3_axes(t)
		return t.at, h, u, s
	}
	return
}
