// SPDX-License-Identifier: 0BSD
//
// Recording to a WebM movie of VP9 pictures (c/roci_record.h, over libvpx's encoder and a muxer of our own):
// `recorder_open` makes the file, `recorder_frame` takes a picture as red, green, blue and alpha bytes and codes it at
// once, `recorder_close` finishes the file. `video_available` says whether this build has the encoder.
package sound

import "core:c"
import "core:strings"

// A movie being written. `handle` is the encoder's (nil once closed).
Recorder :: struct {
	handle: rawptr,
	width:  int,
	height: int,
}

// The quantizer a recording holds every picture to, 0 (finest) to 63.
RECORD_QUALITY :: 24

// Starts a movie of `width` by `height` pixels at `fps` pictures a second in the file `path`. ok is false when this build
// has no encoder or the file or the encoder cannot be made.
recorder_open :: proc(path: string, width, height, fps: int, quality := RECORD_QUALITY) -> (recorder: Recorder, ok: bool) {
	if !video_available() {
		return {}, false
	}
	name := strings.clone_to_cstring(path, context.temp_allocator)
	handle := roci_record_open(name, c.int(width), c.int(height), c.int(fps), c.int(quality))
	if handle == nil {
		return {}, false
	}
	return Recorder{handle = handle, width = width, height = height}, true
}

// Codes one picture of `width * height * 4` bytes. False when it could not be taken, after which the movie is not whole.
recorder_frame :: proc(recorder: Recorder, pixels: []byte) -> bool {
	if recorder.handle == nil || len(pixels) < recorder.width * recorder.height * 4 {
		return false
	}
	return roci_record_frame(recorder.handle, raw_data(pixels)) != 0
}

// Ends the movie and closes the file. Gives how many pictures it holds, or 0 when it is not whole (a file with no pictures is taken away).
recorder_close :: proc(recorder: ^Recorder) -> int {
	if recorder.handle == nil {
		return 0
	}
	frames := roci_record_close(recorder.handle)
	recorder^ = {}
	return int(frames)
}
