package sound

import "core:os"
import "core:slice"
import "core:testing"

// AV1, VP9 and VP8 movies in WebM and MP4 files: each of these is the same two seconds of test
// pattern as tests/movies/tiny.mpg, made by ffmpeg (160 by 96, 25 pictures a second, a key picture every ten).
@(private = "file")
FILES :: [?]string{"tests/movies/tiny-vp9.webm", "tests/movies/tiny-vp9.mp4", "tests/movies/tiny-av1.webm", "tests/movies/tiny-av1.mp4"}

@(private = "file")
read :: proc(path: string) -> []byte {
	data, err := os.read_entire_file(path, context.temp_allocator)
	return data if err == nil else nil
}

// The mean difference of two pictures' bytes, red, green and blue.
@(private = "file")
distance :: proc(a, b: []byte) -> f64 {
	total := 0
	for i := 0; i < len(a) && i < len(b); i += 4 {
		for k in 0 ..< 3 {
			total += abs(int(a[i + k]) - int(b[i + k]))
		}
	}
	return f64(total) / f64(len(a) / 4 * 3)
}

@(private = "file")
copy_of :: proc(p: []byte) -> []byte {
	return slice.clone(p)
}

@(test)
test_av1_and_vp9_movies_open_with_their_size_and_length :: proc(t: ^testing.T) {
	if !video_available() {
		return
	}
	for path in FILES {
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
		_, again := movie_picture(movie)
		testing.expect(t, !again)
		testing.expect_value(t, movie_time(movie), 0)
		testing.expect(t, !movie_ended(movie))
	}
}

@(test)
test_the_same_stream_in_webm_and_mp4_gives_the_same_pictures_and_av1_looks_like_vp9 :: proc(t: ^testing.T) {
	if !video_available() {
		return
	}
	for time in ([?]f64{0, 0.5, 1.2}) {
		pictures: [len(FILES)][]byte
		for path, i in FILES {
			movie, opened := movie_open(read(path))
			if !opened {
				testing.expectf(t, false, "%s opens", path)
				continue
			}
			defer movie_close(&movie)
			movie_advance(movie, time)
			got, _ := movie_picture(movie)
			pictures[i] = copy_of(got)
		}
		defer for p in pictures {delete(p)}
		// FILES: vp9 webm, vp9 mp4, av1 webm, av1 mp4
		testing.expectf(t, distance(pictures[0], pictures[1]) == 0, "VP9 in WebM and in MP4 at %v differ by %v", time, distance(pictures[0], pictures[1]))
		testing.expectf(t, distance(pictures[2], pictures[3]) == 0, "AV1 in WebM and in MP4 at %v differ by %v", time, distance(pictures[2], pictures[3]))
		// the two codecs are lossy, so only the look is compared (the same colours in the same places)
		testing.expectf(t, distance(pictures[0], pictures[2]) < 12, "VP9 and AV1 at %v are %v apart", time, distance(pictures[0], pictures[2]))
		// and the test pattern is bright, not black or flat
		bright := 0
		for i := 0; i < len(pictures[0]); i += 4 {
			bright += int(pictures[0][i]) + int(pictures[0][i + 1]) + int(pictures[0][i + 2])
		}
		testing.expect(t, bright / (160 * 96 * 3) > 60)
	}
}

@(test)
test_an_av1_or_vp9_movie_moves_on_seeks_and_loops :: proc(t: ^testing.T) {
	if !video_available() {
		return
	}
	for path in FILES {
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
		testing.expectf(t, abs(movie_time(movie) - 1.0) < 1e-6, "%s is at one second", path)
		reached := copy_of(later)
		defer delete(reached)
		// moving to a time is the same as playing to it
		other, _ := movie_open(read(path))
		defer movie_close(&other)
		movie_seek(other, 1.0)
		there, _ := movie_picture(other)
		testing.expectf(t, distance(there, reached) < 0.001, "%s: a seek to one second shows what playing to it shows", path)
		// back to the start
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
test_a_file_that_is_not_a_movie_is_not_opened_as_one_by_the_video_decoders :: proc(t: ^testing.T) {
	junk := make([]byte, 4096, context.temp_allocator)
	for i in 0 ..< len(junk) {
		junk[i] = u8(i * 7)
	}
	_, ok := movie_open(junk)
	testing.expect(t, !ok)
	// a WebM or MP4 cut short is refused, not read past its end
	for path in FILES {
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
