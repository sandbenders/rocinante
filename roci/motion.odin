// SPDX-License-Identifier: 0BSD
//
// What a phone feels: `accelerometer` is which way gravity pulls on it and `gyroscope` how fast it turns, as vectors of three numbers in the
// screen's own axes (x to the right, y down, z into the screen, so a ball that rolls by the accelerometer's x and y rolls the way the device
// is tilted) and in friendly units (gravity is 1, so a phone lying flat face up reads { 0, 0, 1 }, and turning is in degrees a second, as
// everywhere else in the language, clockwise being positive). They follow the screen when it turns to landscape. A device with no such
// sensor, a computer and a headless run read { 0, 0, 0 }.
package roci

import "core:math"

import "platform"

// What a device at rest reads, in metres a second squared: the pull of gravity, which SDL says is 9.80665.
STANDARD_GRAVITY :: 9.80665

// A turn of the device is turned back, so the readings are in the axes of the screen as it is held: the vector `v` is in SDL's device axes
// (x right, y up, z toward the person), and the result in the screen's (x right, y down, z into the screen). The four turns of the screen from the
// device's natural orientation, counter-clockwise, are the four cases.
motion_to_screen :: proc(v: [3]f64, rotation: platform.Rotation) -> [3]f64 {
	switch rotation {
	case .Natural:        return {v.x, -v.y, -v.z}
	case .Quarter:        return {-v.y, -v.x, -v.z}
	case .Half:           return {-v.x, v.y, -v.z}
	case .Three_Quarters: return {v.y, v.x, -v.z}
	}
	return {v.x, -v.y, -v.z}
}

// The sensors as a device's own would say, for tests: SDL's readings and how the screen is turned.
@(private)
Motion_Fed :: struct {
	on:       bool,
	accel:    [3]f64, // metres a second squared
	gyro:     [3]f64, // radians a second
	rotation: platform.Rotation,
}

@(thread_local) @(private) motion_fed: Motion_Fed

// Gives a sketch the readings a device would, until `feed_motion` is called with `on` false: for tests.
feed_motion :: proc(accel, gyro: [3]f64, rotation := platform.Rotation.Natural, on := true) {
	motion_fed = Motion_Fed{on = on, accel = accel, gyro = gyro, rotation = rotation}
}

// SDL's readings and the turn of the screen, from the device or from `feed_motion`.
@(private)
motion_raw :: proc() -> (accel, gyro: [3]f64, has_accel, has_gyro: bool, rotation: platform.Rotation) {
	if motion_fed.on {
		return motion_fed.accel, motion_fed.gyro, true, true, motion_fed.rotation
	}
	if the.headless || graphics_refused {
		return
	}
	accel, gyro, has_accel, has_gyro = platform.motion_read()
	if (has_accel || has_gyro) && the.current != nil && the.current.handle != nil {
		rotation = platform.display_rotation(the.current.handle.handle)
	}
	return
}

// Which way gravity pulls on the device, in the units of gravity: lying flat and face up it is { 0, 0, 1 }, tilted to the right it has a
// positive x, and held upright in front of a person it has a positive y. { 0, 0, 0 } when the device has no accelerometer.
accelerometer :: proc() -> [3]f64 {
	raw, _, has, _, rotation := motion_raw()
	if !has {
		return {}
	}
	gravity := raw / -STANDARD_GRAVITY // the pull is the other way from what the sensor feels
	return motion_to_screen(gravity, rotation)
}

// How fast the device turns about each axis of the screen, in degrees a second, clockwise being positive. { 0, 0, 0 } when the device has
// no gyroscope.
gyroscope :: proc() -> [3]f64 {
	_, raw, _, has, rotation := motion_raw()
	if !has {
		return {}
	}
	return motion_to_screen(raw, rotation) * (180 / math.PI)
}

// What a gamepad's motion sensor says, as the language reads it: the same units and axes as a phone's (`accelerometer` and `gyroscope`),
// from SDL's readings, which are in the same axes for a pad held in front of you as for a phone in its natural orientation, so a pad
// lying flat with its face up reads { 0, 0, 1 }, a tilt to the right has a positive x, and turning is in degrees a second.
pad_motion :: proc(accel, gyro: [3]f64) -> (tilt, turning: [3]f64) {
	tilt = motion_to_screen(accel / -STANDARD_GRAVITY, .Natural)
	turning = motion_to_screen(gyro, .Natural) * (180 / math.PI)
	return
}
