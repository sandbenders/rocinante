// SPDX-License-Identifier: 0BSD
package roci

import "core:os"
import "core:strings"
import "core:thread"
import "core:testing"
import "gfx"
import sound_files "../vendor/sound"

// A frame source for tests: a picture of the size asked for, every pixel one byte value, so a
// movie of them has known contents. It never draws, so it never starts SDL on a test thread.
solid_frames :: proc(width, height: int) -> (gfx.Image, bool) {
	pixels := make([]u8, width * height * 4)
	for &p in pixels {
		p = 200
	}
	return gfx.Image{width, height, pixels}, true
}

// Frames that get a pixel wider each time one is asked for, as a window being resized would.
@(thread_local) growing_width: int

growing_frames :: proc(width, height: int) -> (gfx.Image, bool) {
	growing_width += 1
	return solid_frames(width + (growing_width - 1) % 2, height)
}

@(test)
test_which_names_are_movies :: proc(t: ^testing.T) {
	for name in ([?]string{"a.apng", "a/b/CLIP.MP4", "x.mov", "x.webm", "x.mkv", "x.gif"}) {
		testing.expectf(t, is_record_name(name), "%s should be a movie", name)
	}
	for name in ([?]string{"a.png", "x.avi", ".mp4", ".apng", "mp4", "", "x.mp4.txt", "dir.mp4/file"}) {
		testing.expectf(t, !is_record_name(name), "%s should not be a movie", name)
	}
}

@(test)
test_a_name_that_is_not_a_movie_is_refused_with_the_names_that_are :: proc(t: ^testing.T) {
	start_headless(1)
	defer shutdown()
	ok, why := record("clip.avi")
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(why, ".apng") && strings.contains(why, ".mp4"), why)
	testing.expect(t, !is_recording())
}

@(test)
test_a_video_without_ffmpeg_is_refused_and_says_how_to_get_it :: proc(t: ^testing.T) {
	start_headless(1)
	defer shutdown()
	set_ffmpeg("output/tests/record/there-is-no-ffmpeg-here")
	defer set_ffmpeg("")
	ok, why := record("clip.mp4")
	testing.expect(t, !ok)
	testing.expect_value(t, why, INSTALL_FFMPEG)
	testing.expect(t, !is_recording())
	// an animation needs none
	ok, _ = record("clip.apng")
	testing.expect(t, ok)
	testing.expect(t, is_recording())
	no_record()
	_ = take_record_results()
}

@(test)
test_a_recording_that_is_ended_with_no_frame_says_so :: proc(t: ^testing.T) {
	start_headless(1)
	defer shutdown()
	ok, _ := record("output/tests/record/empty.apng")
	testing.expect(t, ok)
	no_record()
	testing.expect(t, !is_recording())
	results := take_record_results()
	if testing.expect_value(t, len(results), 1) {
		testing.expect(t, !results[0].ok)
		testing.expect(t, strings.contains(results[0].why, "No frame"), results[0].why)
	}
	no_record() // not recording: nothing happens
	testing.expect_value(t, len(take_record_results()), 0)
}

@(test)
test_an_animation_is_written_from_the_frames_one_for_each_step :: proc(t: ^testing.T) {
	_ = os.remove_all("output/tests/record_apng")
	set_frame_source(solid_frames)
	defer set_frame_source(nil)
	start_headless(1)
	defer shutdown()
	circle(10, 10, 5)
	ok, _ := record("output/tests/record_apng/a.apng")
	testing.expect(t, ok)
	step()
	step()
	step()
	no_record()
	results := take_record_results()
	if !testing.expect_value(t, len(results), 1) {
		return
	}
	testing.expect(t, results[0].ok, results[0].why)
	testing.expect_value(t, results[0].frames, 3)
	testing.expect_value(t, results[0].why, "")
	data, err := os.read_entire_file("output/tests/record_apng/a.apng", context.temp_allocator)
	testing.expect(t, err == nil)
	testing.expect(t, strings.has_prefix(string(data), "\x89PNG"))
	testing.expect(t, strings.contains(string(data), "acTL"))
}

@(test)
test_a_frame_of_another_size_is_left_out_and_said :: proc(t: ^testing.T) {
	_ = os.remove_all("output/tests/record_sizes")
	growing_width = 0
	set_frame_source(growing_frames)
	defer set_frame_source(nil)
	start_headless(1)
	defer shutdown()
	ok, _ := record("output/tests/record_sizes/a.apng")
	testing.expect(t, ok)
	for _ in 0 ..< 4 {
		step()
	}
	no_record()
	results := take_record_results()
	if testing.expect_value(t, len(results), 1) {
		// the sizes go 800, 801, 800, 801: two frames are of the first size
		testing.expect(t, results[0].ok, results[0].why)
		testing.expect_value(t, results[0].frames, 2)
		testing.expect(t, strings.contains(results[0].why, "2 frames of another size"), results[0].why)
	}
}

@(test)
test_a_picture_that_cannot_be_drawn_ends_the_recording_and_says_why :: proc(t: ^testing.T) {
	// No real graphics, as on a computer with no display: the first frame fails.
	set_graphics_refused(true)
	defer set_graphics_refused(false)
	start_headless(1)
	defer shutdown()
	circle(10, 10, 5)
	ok, _ := record("output/tests/record_refused/a.apng")
	testing.expect(t, ok)
	step()
	testing.expect(t, !is_recording())
	results := take_record_results()
	if testing.expect_value(t, len(results), 1) {
		testing.expect(t, !results[0].ok)
		testing.expect(t, results[0].why != "")
		testing.expect_value(t, results[0].frames, 0)
	}
	testing.expect(t, !os.exists("output/tests/record_refused/a.apng"))
}

@(test)
test_starting_a_second_recording_ends_the_first :: proc(t: ^testing.T) {
	start_headless(1)
	defer shutdown()
	ok, _ := record("output/tests/record_two/a.apng")
	testing.expect(t, ok)
	ok, _ = record("output/tests/record_two/b.apng")
	testing.expect(t, ok)
	results := take_record_results()
	if testing.expect_value(t, len(results), 1) {
		testing.expect_value(t, results[0].path, "output/tests/record_two/a.apng")
	}
	testing.expect(t, is_recording())
	no_record()
	_ = take_record_results()
}

@(test)
test_the_window_closing_or_the_sketch_ending_ends_a_recording :: proc(t: ^testing.T) {
	start_headless(1)
	ok, _ := record("output/tests/record_end/a.apng")
	testing.expect(t, ok)
	finish_recordings()
	results := take_record_results()
	testing.expect_value(t, len(results), 1)
	testing.expect(t, !is_recording())
	shutdown()
}

@(test)
test_each_kind_of_video_asks_ffmpeg_for_its_own_settings :: proc(t: ^testing.T) {
	for kind in ([?]struct {
		ext, part: string,
	}{{".webm", "libvpx-vp9"}, {".mov", "+faststart"}, {".mkv", "yuv420p"}, {".gif", "palettegen"}}) {
		rec := Recording{path = strings.concatenate({"x", kind.ext}, context.temp_allocator), ffmpeg = "ffmpeg", width = 320, height = 200}
		joined := strings.join(ffmpeg_arguments(&rec), " ", context.temp_allocator)
		testing.expectf(t, strings.contains(joined, kind.part), "%s: %s", kind.ext, joined)
		testing.expect(t, strings.has_suffix(joined, rec.path))
		testing.expect(t, strings.contains(joined, "-video_size 320x200"))
	}
}


@(test)
test_a_write_to_a_pipe_goes_through_whole_and_fails_when_the_reader_is_gone :: proc(t: ^testing.T) {
	read_end, write_end, err := os.pipe()
	if !testing.expect(t, err == nil) {
		return
	}
	// a reader that takes everything: a thread that reads until the writer closes
	Reader :: struct {
		file:  ^os.File,
		total: int,
	}
	reader := Reader{file = read_end}
	thread_proc :: proc(r: ^Reader) {
		buf: [4096]u8
		for {
			n, err := os.read(r.file, buf[:])
			if n > 0 {
				r.total += n
			}
			if err != nil || n == 0 {
				return
			}
		}
	}
	th := thread.create_and_start_with_poly_data(&reader, thread_proc)
	data := make([]u8, 3_000_000, context.temp_allocator) // far more than a pipe holds
	testing.expect(t, write_all(write_end, data))
	os.close(write_end)
	thread.join(th)
	thread.destroy(th)
	testing.expect_value(t, reader.total, len(data))
	os.close(read_end)

	// no reader: every write fails, and `write_all` says so instead of waiting for ever
	read_end, write_end, err = os.pipe()
	testing.expect(t, err == nil)
	os.close(read_end)
	ignore_broken_pipes()
	testing.expect(t, !write_all(write_end, data[:1000]))
	os.close(write_end)
	testing.expect(t, write_all(nil, nil), "nothing to write is written")
}

@(test)
test_a_webm_is_written_here_from_the_frames_and_needs_no_ffmpeg :: proc(t: ^testing.T) {
	if !sound_files.video_available() {
		return
	}
	_ = os.remove_all("output/tests/record_webm")
	set_ffmpeg("output/tests/record_webm/there-is-no-ffmpeg-here")
	defer set_ffmpeg("")
	set_frame_source(solid_frames)
	defer set_frame_source(nil)
	start_headless(1)
	defer shutdown()
	circle(10, 10, 5)
	ok, why := record("output/tests/record_webm/a.webm")
	testing.expect(t, ok, why)
	for _ in 0 ..< 5 {
		step()
	}
	no_record()
	results := take_record_results()
	if !testing.expect_value(t, len(results), 1) {
		return
	}
	testing.expect(t, results[0].ok, results[0].why)
	testing.expect_value(t, results[0].frames, 5)
	testing.expect_value(t, results[0].why, "")
	data, err := os.read_entire_file("output/tests/record_webm/a.webm", context.temp_allocator)
	testing.expect(t, err == nil)
	movie, opened := sound_files.movie_open(data)
	if testing.expect(t, opened, "the file is a movie") {
		defer sound_files.movie_close(&movie)
		testing.expect_value(t, movie.width, 800)
		testing.expect(t, movie.duration > 0.08 && movie.duration < 0.09, "five frames at 60 a second")
	}
}

@(test)
test_a_webm_that_cannot_be_started_says_why_and_ends_the_recording :: proc(t: ^testing.T) {
	if !sound_files.video_available() {
		return
	}
	os.make_directory_all("output/tests/record_webm_bad")
	testing.expect(t, os.write_entire_file("output/tests/record_webm_bad/file", []byte{1}) == nil)
	set_frame_source(solid_frames)
	defer set_frame_source(nil)
	start_headless(1)
	defer shutdown()
	ok, _ := record("output/tests/record_webm_bad/file/a.webm")
	testing.expect(t, ok)
	step()
	testing.expect(t, !is_recording())
	results := take_record_results()
	if testing.expect_value(t, len(results), 1) {
		testing.expect(t, !results[0].ok)
		testing.expect(t, strings.contains(results[0].why, "could not"), results[0].why)
	}
}
