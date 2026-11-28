// SPDX-License-Identifier: 0BSD
//
// The motion sensors of a phone or a tablet for C: roci_accelerometer and roci_gyroscope, in the units and axes of the language's values of
// the same names.
package roci

abi_motion_group :: proc(all: ^[dynamic]Abi_Entry) {
	append(all, abi_entry("roci_accelerometer", typeid_of(type_of(abi_accelerometer)), "roci_vec3 roci_accelerometer(void)", "Which way gravity pulls on a phone or a tablet, in the units of gravity and the screen's own axes (x to the right, y down, z into the screen): { 0, 0, 1 } lying flat and face up, { 0, 1, 0 } held upright, a positive x when tilted to the right. It follows the screen when it turns to landscape. { 0, 0, 0 } on a computer, which has no accelerometer."))
	append(all, abi_entry("roci_gyroscope", typeid_of(type_of(abi_gyroscope)), "roci_vec3 roci_gyroscope(void)", "How fast a phone or a tablet is turning, in degrees a second about the screen's own axes (x to the right, y down, z into the screen, clockwise as the person sees it positive about z). { 0, 0, 0 } on a computer, which has no gyroscope."))
}

@(export, link_name = "roci_accelerometer")
abi_accelerometer :: proc "c" () -> Abi_Vec3 {
	context = abi_context()
	v := accelerometer()
	return {v.x, v.y, v.z}
}

@(export, link_name = "roci_gyroscope")
abi_gyroscope :: proc "c" () -> Abi_Vec3 {
	context = abi_context()
	v := gyroscope()
	return {v.x, v.y, v.z}
}
