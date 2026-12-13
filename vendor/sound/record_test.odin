package sound

import "core:fmt"
import "core:os"
import "core:testing"

// A picture of vertical colour bars that slide one pixel a frame, so every frame differs.
@(private = "file")
bars :: proc(width, height, frame: int) -> []byte {
	colours := [?][3]u8{{235, 30, 30}, {30, 200, 60}, {40, 60, 230}, {240, 220, 40}, {20, 20, 20}, {250, 250, 250}}
	pixels := make([]byte, width * height * 4, context.temp_allocator)
	for y in 0 ..< height {
		for x in 0 ..< width {
			c := colours[((x + frame * 2) * len(colours) / width) % len(colours)]
			at := (y * width + x) * 4
			pixels[at], pixels[at + 1], pixels[at + 2], pixels[at + 3] = c.r, c.g, c.b, 255
		}
	}
	return pixels
}

@(private = "file")
record_bars :: proc(t: ^testing.T, path: string, width, height, count, fps: int) -> bool {
	recorder, ok := recorder_open(path, width, height, fps)
	if !testing.expectf(t, ok, "%s opens for recording", path) {
		return false
	}
	for frame in 0 ..< count {
		testing.expect(t, recorder_frame(recorder, bars(width, height, frame)))
	}
	testing.expect_value(t, recorder_close(&recorder), count)
	return true
}

@(test)
test_a_recording_reads_back_as_the_same_pictures :: proc(t: ^testing.T) {
	if !video_available() {
		return
	}
	// 160 by 96 takes the matrix of the small pictures, 1280 by 720 that of the big ones, and 131 by 77 has odd sides
	sizes := [?][2]int{{160, 96}, {131, 77}, {1280, 720}}
	for size in sizes {
		path := fmt.tprintf("output/tests/record-%dx%d.webm", size.x, size.y)
		os.make_directory_all("output/tests")
		defer os.remove(path)
		if !record_bars(t, path, size.x, size.y, 30, 30) {
			continue
		}
		data, err := os.read_entire_file(path, context.temp_allocator)
		testing.expect(t, err == nil)
		movie, opened := movie_open(data)
		if !testing.expectf(t, opened, "%s opens as a movie", path) {
			continue
		}
		defer movie_close(&movie)
		testing.expect_value(t, movie.width, size.x)
		testing.expect_value(t, movie.height, size.y)
		testing.expectf(t, movie.duration > 0.99 && movie.duration < 1.01, "%s: a second, not %v", path, movie.duration)
		testing.expectf(t, movie.rate > 29 && movie.rate < 31, "%s: 30 pictures a second, not %v", path, movie.rate)
		for frame in ([?]int{0, 7, 19, 29}) {
			movie_seek(movie, (f64(frame) + 0.5) / 30)
			pixels, fresh := movie_picture(movie)
			testing.expectf(t, fresh, "%s: a picture at frame %d", path, frame)
			if fresh {
				d := distance(pixels, bars(size.x, size.y, frame))
				testing.expectf(t, d < 6, "%s frame %d is %v from what was recorded", path, frame, d)
			}
		}
	}
}

@(test)
test_a_recording_has_key_pictures_to_seek_to_and_cues :: proc(t: ^testing.T) {
	if !video_available() {
		return
	}
	os.make_directory_all("output/tests")
	path := "output/tests/record-keys.webm"
	defer os.remove(path)
	// five seconds at 10 a second: a key picture every two seconds, so several clusters
	if !record_bars(t, path, 64, 48, 50, 10) {
		return
	}
	data, _ := os.read_entire_file(path, context.temp_allocator)
	// the file starts with the EBML header and holds the cues' id
	testing.expect(t, len(data) > 4 && data[0] == 0x1A && data[1] == 0x45 && data[2] == 0xDF && data[3] == 0xA3)
	cues := false
	clusters := 0
	for i in 0 ..< len(data) - 4 {
		if data[i] == 0x1C && data[i + 1] == 0x53 && data[i + 2] == 0xBB && data[i + 3] == 0x6B {
			cues = true
		}
		if data[i] == 0x1F && data[i + 1] == 0x43 && data[i + 2] == 0xB6 && data[i + 3] == 0x75 {
			clusters += 1
		}
	}
	testing.expect(t, cues, "the cues are written")
	testing.expectf(t, clusters >= 3, "a cluster for each key picture, not %d", clusters)
	movie, opened := movie_open(data)
	if !testing.expect(t, opened) {
		return
	}
	defer movie_close(&movie)
	testing.expectf(t, movie.duration > 4.99 && movie.duration < 5.01, "five seconds, not %v", movie.duration)
}

@(test)
test_a_recording_that_cannot_start_or_has_no_pictures_leaves_nothing :: proc(t: ^testing.T) {
	if !video_available() {
		return
	}
	_, ok := recorder_open("output/tests/record-none/missing-folder/x.webm", 64, 48, 30)
	testing.expect(t, !ok, "a folder that is not there")
	_, ok = recorder_open("output/tests/record-size.webm", 0, 48, 30)
	testing.expect(t, !ok, "no width")
	_, ok = recorder_open("output/tests/record-size.webm", 64, 20000, 30)
	testing.expect(t, !ok, "too tall")
	os.make_directory_all("output/tests")
	recorder, opened := recorder_open("output/tests/record-empty.webm", 64, 48, 30)
	testing.expect(t, opened)
	testing.expect(t, !recorder_frame(recorder, make([]byte, 10, context.temp_allocator)), "a short picture is refused")
	testing.expect_value(t, recorder_close(&recorder), 0)
	testing.expect(t, !os.exists("output/tests/record-empty.webm"), "a file with no pictures is taken away")
	testing.expect_value(t, recorder_close(&recorder), 0)
}

@(test)
test_a_picture_may_be_reused_at_once_and_a_burst_beyond_the_buffers_arrives_whole_and_in_order :: proc(t: ^testing.T) {
	if !video_available() {
		return
	}
	os.make_directory_all("output/tests")
	path := "output/tests/record-burst.webm"
	defer os.remove(path)
	width, height, count := 320, 192, 48 // sixteen times the buffers the encoder's thread holds
	recorder, ok := recorder_open(path, width, height, 24)
	if !testing.expect(t, ok) {
		return
	}
	// one picture, painted a grey of its own for each frame and given again at once: the encoder must have its own copy
	picture := make([]byte, width * height * 4, context.temp_allocator)
	for frame in 0 ..< count {
		grey := u8(16 + frame * 4)
		for at := 0; at < len(picture); at += 4 {
			picture[at], picture[at + 1], picture[at + 2], picture[at + 3] = grey, grey, grey, 255
		}
		testing.expect(t, recorder_frame(recorder, picture))
	}
	testing.expect_value(t, recorder_close(&recorder), count)
	testing.expect_value(t, recorder.handle, nil)
	data, err := os.read_entire_file(path, context.temp_allocator)
	testing.expect(t, err == nil)
	movie, opened := movie_open(data)
	if !testing.expect(t, opened) {
		return
	}
	defer movie_close(&movie)
	for frame in ([?]int{0, 1, 2, 3, 10, 24, 47}) {
		movie_seek(movie, (f64(frame) + 0.5) / 24)
		pixels, fresh := movie_picture(movie)
		if !testing.expectf(t, fresh, "a picture at frame %d", frame) {
			continue
		}
		want := int(16 + frame * 4)
		// the middle of the picture, red channel, as the greys were written
		middle := ((height / 2) * width + width / 2) * 4
		got := int(pixels[middle])
		testing.expectf(t, abs(got - want) < 8, "frame %d is grey %d, and %d was recorded", frame, got, want)
	}
	// a second close, and a picture after it, are refused
	testing.expect_value(t, recorder_close(&recorder), 0)
	testing.expect(t, !recorder_frame(recorder, picture))
}
