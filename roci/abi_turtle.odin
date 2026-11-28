// SPDX-License-Identifier: 0BSD
//
// Reading the turtle from C: roci_turtle_state, the record of the language's value `turtle`: where the current window's turtle is, which way it
// faces and whether its pen is down, flat or in space.
package roci

import "core:c"

Abi_Turtle :: struct {
	pos:      Abi_Vec3, // where it is (z is 0 for a flat turtle)
	forward:  Abi_Vec3, // the way it faces
	up:       Abi_Vec3, // where its top is
	right:    Abi_Vec3, // where its right side is
	angle:    f64,      // degrees clockwise from up on the screen, from 0 up to but not including 360
	down:     c.int,    // 1 while the pen is down
	in_space: c.int,    // 1 when it walks the 3D scene (roci_turtle_space was called this frame)
}

abi_turtle_group :: proc(all: ^[dynamic]Abi_Entry) {
	append(all, abi_entry("roci_turtle_state", typeid_of(type_of(abi_turtle_state)), "roci_turtle roci_turtle_state(void)", "Where the current window's turtle is: its position (the third number is 0 for the flat turtle), the three directions it faces (forward, up and right, which for a flat turtle are the way it faces in the window's plane, the way out of the window and its right side), its angle in degrees clockwise from up on the screen, whether its pen is down, and whether it is the turtle in space. The turtle starts every frame in the middle of the window, or at the origin facing up the screen in space."))
}

@(export, link_name = "roci_turtle_state")
abi_turtle_state :: proc "c" () -> Abi_Turtle {
	context = abi_context()
	state := turtle_state()
	return {
		pos = {state.pos3.x, state.pos3.y, state.pos3.z},
		forward = {state.forward.x, state.forward.y, state.forward.z},
		up = {state.up.x, state.up.y, state.up.z},
		right = {state.right.x, state.right.y, state.right.z},
		angle = state.angle,
		down = 1 if state.down else 0,
		in_space = 1 if state.in_space else 0,
	}
}
