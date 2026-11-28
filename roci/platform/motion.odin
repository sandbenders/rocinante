// SPDX-License-Identifier: 0BSD
//
// The motion sensors of a phone or a tablet, through SDL's sensor API: an accelerometer and a gyroscope, opened the first time they are read
// (nothing is started for a sketch that never asks). The readings are SDL's own: the accelerometer in metres a second squared, which
// includes gravity (a device at rest reads 9.8 away from the earth, up), and the gyroscope in radians a second, counter-clockwise, both
// along axes fixed to the device as it is held in its natural orientation (x to the right, y to the top, z toward the person), whatever way
// it is turned. `display_rotation` says how far the screen is turned from that, so `roci` can give the sketch the screen's own axes. A
// computer with no such sensor has none: reading says so.
package platform

import sdl "vendor:sdl3"

// How far the screen is turned from the device's natural orientation, counter-clockwise: 0, a quarter, a half or three quarters of a turn.
Rotation :: enum {
	Natural,
	Quarter, // a phone turned to landscape with its right side up
	Half,
	Three_Quarters,
}

Motion_Sensors :: struct {
	started: bool,
	accel:   ^sdl.Sensor,
	gyro:    ^sdl.Sensor,
}

@(private)
motion_sensors: Motion_Sensors

// Opens the first accelerometer and gyroscope the system lists, once.
@(private)
motion_start :: proc() {
	if motion_sensors.started {
		return
	}
	motion_sensors.started = true
	if !sdl.InitSubSystem({.SENSOR}) {
		return
	}
	count: i32
	ids := sdl.GetSensors(&count)
	if ids == nil {
		return
	}
	defer sdl.free(ids)
	for id in ids[:count] {
		#partial switch sdl.GetSensorTypeForID(id) {
		case .ACCEL:
			if motion_sensors.accel == nil {
				motion_sensors.accel = sdl.OpenSensor(id)
			}
		case .GYRO:
			if motion_sensors.gyro == nil {
				motion_sensors.gyro = sdl.OpenSensor(id)
			}
		}
	}
}

// The latest readings as SDL gives them, and which of the two sensors this device has.
motion_read :: proc() -> (accel, gyro: [3]f64, has_accel, has_gyro: bool) {
	motion_start()
	values: [3]f32
	if motion_sensors.accel != nil && sdl.GetSensorData(motion_sensors.accel, raw_data(values[:]), 3) {
		accel, has_accel = {f64(values[0]), f64(values[1]), f64(values[2])}, true
	}
	if motion_sensors.gyro != nil && sdl.GetSensorData(motion_sensors.gyro, raw_data(values[:]), 3) {
		gyro, has_gyro = {f64(values[0]), f64(values[1]), f64(values[2])}, true
	}
	return
}

// Lets go of the sensors (when the program ends).
motion_stop :: proc() {
	if motion_sensors.accel != nil {
		sdl.CloseSensor(motion_sensors.accel)
	}
	if motion_sensors.gyro != nil {
		sdl.CloseSensor(motion_sensors.gyro)
	}
	motion_sensors = {}
}

@(private)
orientation_angle :: proc(o: sdl.DisplayOrientation) -> (turns: int, known: bool) {
	#partial switch o {
	case .PORTRAIT:          return 0, true
	case .LANDSCAPE:         return 1, true // right side up, relative to portrait
	case .PORTRAIT_FLIPPED:  return 2, true
	case .LANDSCAPE_FLIPPED: return 3, true
	}
	return 0, false
}

// How far a window's screen is turned from its device's natural orientation.
//
// On an iPhone SDL's orientation cannot be believed: an app that is locked to portrait (it never turns) was told that its screen
// was in landscape, so every reading came a quarter turn out (found 2026-11-28 on an iPhone 13 Pro, where SDL said landscape and the
// natural orientation portrait for a window that was upright). So there the window's own shape is checked against it, by `settled_rotation`.
display_rotation :: proc(window: ^sdl.Window) -> Rotation {
	display := sdl.GetDisplayForWindow(window)
	current, current_known := orientation_angle(sdl.GetCurrentDisplayOrientation(display))
	natural, natural_known := orientation_angle(sdl.GetNaturalDisplayOrientation(display))
	turns := 0
	if current_known && natural_known {
		turns = (current - natural + 4) % 4
	}
	when ODIN_PLATFORM_SUBTARGET_IOS {
		width, height: i32
		if natural_known && sdl.GetWindowSize(window, &width, &height) && width != height {
			return settled_rotation(turns, natural % 2 == 1, width > height)
		}
	}
	return Rotation(turns)
}

// The turn of a screen from SDL's quarter turns and the shape of the window: a window that is as tall as the device naturally is
// can only be upright or upside down (turns 0 or 2), and one that is not can only be turned a quarter either way (1 or 3), so SDL's
// answer is used when it fits the window, and where it does not the window wins: upright for the first, a quarter turn for the second
// (which of the two quarter turns it is, only SDL could say).
settled_rotation :: proc(turns: int, natural_landscape, window_landscape: bool) -> Rotation {
	swapped := natural_landscape != window_landscape
	if (turns % 2 == 1) == swapped {
		return Rotation(turns)
	}
	return .Quarter if swapped else .Natural
}
