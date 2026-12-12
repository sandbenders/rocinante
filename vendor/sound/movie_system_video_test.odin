#+build darwin
package sound

import "core:testing"

// H.264 and HEVC movies, decoded by the system (VideoToolbox on a Mac): the same two seconds as the other movie files, made by ffmpeg with
// pictures that are shown out of the order they are stored in (three B pictures between each pair of others), in MP4 and, for H.264, Matroska.
@(private = "file")
SYSTEM_FILES :: [?]string{"tests/movies/tiny-h264.mp4", "tests/movies/tiny-h264.mkv", "tests/movies/tiny-hevc.mp4"}

@(test)
test_h264_and_hevc_movies_open_with_their_size_and_length :: proc(t: ^testing.T) {
	if !video_available() {
		return
	}
	for path in SYSTEM_FILES {
		movie, ok := movie_open(read(path))
		testing.expectf(t, ok, "%s opens", path)
		if !ok {
			continue
		}
		defer movie_close(&movie)
		testing.expect_value(t, movie.width, 160)
		testing.expect_value(t, movie.height, 96)
		testing.expectf(t, movie.duration > 1.9 && movie.duration < 2.1, "%s: about two seconds, not %v", path, movie.duration)
		testing.expectf(t, movie.rate > 24 && movie.rate < 26, "%s: 25 pictures a second, not %v", path, movie.rate)
		pixels, fresh := movie_picture(movie)
		testing.expectf(t, fresh, "%s has its first picture at once", path)
		testing.expect_value(t, len(pixels), 160 * 96 * 4)
		testing.expect_value(t, movie_time(movie), 0)
		testing.expect(t, !movie_ended(movie))
	}
}

@(test)
test_h264_and_hevc_pictures_come_in_the_order_they_are_shown :: proc(t: ^testing.T) {
	if !video_available() {
		return
	}
	// the pictures at each time look like the VP9 file's (the codecs are lossy, so only the look is compared); a wrong order would not
	for time in ([?]f64{0, 0.08, 0.3, 0.5, 1.2, 1.84}) {
		reference, ref_ok := movie_open(read("tests/movies/tiny-vp9.mp4"))
		testing.expect(t, ref_ok)
		if !ref_ok {
			return
		}
		defer movie_close(&reference)
		movie_advance(reference, time)
		want, _ := movie_picture(reference)
		want = copy_of(want)
		defer delete(want)
		kept: [len(SYSTEM_FILES)][]byte
		for path, i in SYSTEM_FILES {
			movie, opened := movie_open(read(path))
			if !opened {
				testing.expectf(t, false, "%s opens", path)
				continue
			}
			defer movie_close(&movie)
			movie_advance(movie, time)
			got, _ := movie_picture(movie)
			kept[i] = copy_of(got)
			testing.expectf(t, distance(got, want) < 12, "%s at %v is %v from the VP9 picture", path, time, distance(got, want))
		}
		defer for p in kept {delete(p)}
		testing.expectf(t, distance(kept[0], kept[1]) == 0, "H.264 in MP4 and in Matroska at %v differ by %v", time, distance(kept[0], kept[1]))
	}
}

@(test)
test_an_h264_or_hevc_movie_moves_on_seeks_and_loops :: proc(t: ^testing.T) {
	if !video_available() {
		return
	}
	for path in SYSTEM_FILES {
		movie, ok := movie_open(read(path))
		if !ok {
			testing.expectf(t, false, "%s opens", path)
			continue
		}
		defer movie_close(&movie)
		first, _ := movie_picture(movie)
		first = copy_of(first)
		defer delete(first)
		movie_advance(movie, 1.0)
		later, fresh := movie_picture(movie)
		testing.expectf(t, fresh, "%s has a new picture after a second", path)
		testing.expectf(t, distance(later, first) > 3, "%s: the picture changes as it plays", path)
		reached := copy_of(later)
		defer delete(reached)
		// moving to a time is the same as playing to it, also from a place in the middle of a group of pictures
		other, _ := movie_open(read(path))
		defer movie_close(&other)
		movie_seek(other, 1.0)
		there, _ := movie_picture(other)
		testing.expectf(t, distance(there, reached) < 0.001, "%s: a seek to one second shows what playing to it shows", path)
		movie_seek(other, 0)
		start, _ := movie_picture(other)
		testing.expectf(t, distance(start, first) < 0.001, "%s: a seek to the start shows the first picture", path)
		// the end, and a loop that goes round
		movie_advance(movie, 5)
		testing.expectf(t, movie_ended(movie), "%s ends", path)
		movie_set_loop(movie, true)
		movie_seek(movie, 0)
		movie_advance(movie, 2.5)
		testing.expectf(t, !movie_ended(movie), "%s goes round when it loops", path)
		testing.expectf(t, movie_time(movie) < 1.0, "%s: its time wrapped, at %v", path, movie_time(movie))
	}
}

@(test)
test_an_h264_or_hevc_file_cut_short_is_refused_or_played_without_a_crash :: proc(t: ^testing.T) {
	for path in SYSTEM_FILES {
		whole := read(path)
		for cut in ([?]int{20, 200, len(whole) / 2}) {
			if cut >= len(whole) {
				continue
			}
			movie, opened := movie_open(whole[:cut])
			if opened {
				movie_advance(movie, 3)
				movie_close(&movie)
			}
		}
	}
}
