// SPDX-License-Identifier: 0BSD
//
// Recording to a WebM movie of VP9 pictures (c/roci_record.h, over libvpx's encoder and a muxer of our own):
// `recorder_open` makes the file, `recorder_frame` takes a picture as red, green, blue and alpha bytes, `recorder_close` finishes
// the file. `video_available` says whether this build has the encoder.
//
// The pictures are coded on a thread of the recorder's own, so the sketch goes on drawing while the encoder works: `recorder_frame`
// copies the picture into one of a few buffers made when the recording starts and returns, and the thread codes the buffers in the
// order they were given. When the encoder falls behind and every buffer is waiting, `recorder_frame` waits for one to be free,
// so no picture is ever left out and the memory stays at those few buffers.
package sound

import "core:c"
import "core:strings"
import "core:sync"
import "core:thread"

// The pictures that may wait for the encoder: each is `width * height * 4` bytes, and a sketch that draws faster than the encoder
// codes waits for one to be free.
RECORD_BUFFERS :: 3

// What the recorder and its thread share. All of it but the buffers' bytes is guarded by `lock`: the bytes of a buffer belong to the
// sketch's thread while it fills it and to the encoder's while it codes it, and the counts say whose.
@(private)
Record_State :: struct {
	handle:   rawptr,
	size:     int, // the bytes of a picture
	buffers:  [RECORD_BUFFERS][]byte,
	head:     int, // the buffer the thread codes next
	count:    int, // how many buffers hold a picture that is not coded yet
	stopping: bool, // no more pictures will come
	failed:   bool, // the encoder refused a picture
	lock:     sync.Mutex,
	work:     sync.Cond, // a picture is waiting, or no more will come
	space:    sync.Cond, // a buffer is free, or the encoder failed
	worker:   ^thread.Thread,
}

// A movie being written. `handle` is the encoder's (nil once closed).
Recorder :: struct {
	handle: rawptr,
	width:  int,
	height: int,
	state:  ^Record_State,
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
	state := new(Record_State)
	state.handle = handle
	state.size = width * height * 4
	for &buffer in state.buffers {
		buffer = make([]byte, state.size)
	}
	state.worker = thread.create(record_worker)
	state.worker.data = state
	thread.start(state.worker)
	return Recorder{handle = handle, width = width, height = height, state = state}, true
}

// The thread that codes the pictures, one after the other as they were given, until no more will come and none is left.
@(private)
record_worker :: proc(self: ^thread.Thread) {
	state := (^Record_State)(self.data)
	for {
		sync.mutex_lock(&state.lock)
		for state.count == 0 && !state.stopping {
			sync.cond_wait(&state.work, &state.lock)
		}
		if state.count == 0 {
			sync.mutex_unlock(&state.lock)
			return
		}
		index, failed := state.head, state.failed
		sync.mutex_unlock(&state.lock)
		// once a picture has been refused the rest are let go: the movie is not whole, and the sketch is told by its next picture
		coded := failed || roci_record_frame(state.handle, raw_data(state.buffers[index])) != 0
		sync.mutex_lock(&state.lock)
		if !coded {
			state.failed = true
		}
		state.head = (state.head + 1) % RECORD_BUFFERS
		state.count -= 1
		sync.cond_broadcast(&state.space)
		sync.mutex_unlock(&state.lock)
	}
}

// Gives one picture of `width * height * 4` bytes to the encoder's thread, which codes it. False when it could not be taken: the
// picture is too short, or an earlier one was refused, after which the movie is not whole. Waits while every buffer is full.
recorder_frame :: proc(recorder: Recorder, pixels: []byte) -> bool {
	state := recorder.state
	if state == nil || recorder.handle == nil || len(pixels) < state.size {
		return false
	}
	sync.mutex_lock(&state.lock)
	for state.count == RECORD_BUFFERS && !state.failed {
		sync.cond_wait(&state.space, &state.lock)
	}
	if state.failed {
		sync.mutex_unlock(&state.lock)
		return false
	}
	// the free buffer after the last full one; the thread only reads the ones the count says are full, and only this thread gives
	slot := (state.head + state.count) % RECORD_BUFFERS
	sync.mutex_unlock(&state.lock)
	copy(state.buffers[slot], pixels[:state.size])
	sync.mutex_lock(&state.lock)
	state.count += 1
	sync.cond_signal(&state.work)
	sync.mutex_unlock(&state.lock)
	return true
}

// Ends the movie and closes the file, once every picture given has been coded. Gives how many pictures it holds, or 0 when it is not
// whole (a file with no pictures is taken away).
recorder_close :: proc(recorder: ^Recorder) -> int {
	state := recorder.state
	if recorder.handle == nil || state == nil {
		return 0
	}
	sync.mutex_lock(&state.lock)
	state.stopping = true
	sync.cond_signal(&state.work)
	sync.mutex_unlock(&state.lock)
	thread.join(state.worker)
	thread.destroy(state.worker)
	frames := roci_record_close(state.handle)
	failed := state.failed
	for buffer in state.buffers {
		delete(buffer)
	}
	free(state)
	recorder^ = {}
	return 0 if failed else int(frames)
}
