package roci

import "core:os"
import "core:testing"
import "gfx"
import sound_files "../vendor/sound"

// AV1 and VP9 movies (WebM and MP4) are movies like MPEG-1 ones: tests/movies/tiny-vp9.webm and
// tiny-av1.mp4 are two seconds of test pattern, 160 by 96, 25 pictures a second.

@(private)
file :: proc(path: string) -> []byte {
	data, err := os.read_entire_file(path, context.temp_allocator)
	return data if err == nil else nil
}

// What a frame shows, to tell one picture of a movie from another.
@(private)
checksum :: proc(picture: Image) -> int {
	data := gfx.image_data(picture)
	if data == nil {
		return -1
	}
	sum := 0
	for b, i in data.pixels {
		sum += int(b) * (i % 251 + 1)
	}
	return sum
}

@(test)
test_file_names_are_movies_by_their_ending_in_any_case :: proc(t: ^testing.T) {
	for name in ([?]string{"a.mpg", "a.MPEG", "dir/a.webm", "A.Mp4", "x.mkv", "clip.MOV", "a.m4v"}) {
		testing.expectf(t, is_movie_file(name), "%s is a movie", name)
	}
	for name in ([?]string{"a.png", "a.wav", "mpg", "a.mp3", "a.m4a", ""}) {
		testing.expectf(t, !is_movie_file(name), "%s is not", name)
	}
}

@(test)
test_a_vp9_or_av1_movie_plays_in_the_roci_layer_as_an_mpeg_one_does :: proc(t: ^testing.T) {
	start_headless(1)
	defer shutdown()
	if !sound_files.video_available() {
		_, ok := add_movie(file("tests/movies/tiny-vp9.webm"))
		testing.expect(t, !ok, "a build without the decoders says it cannot read the movie")
		return
	}
	for path in ([?]string{"tests/movies/tiny-vp9.webm", "tests/movies/tiny-av1.mp4"}) {
		movie, ok := add_movie(file(path))
		testing.expectf(t, ok, "%s opens", path)
		if !ok {
			continue
		}
		testing.expect(t, is_movie(movie))
		testing.expect_value(t, image_size(movie), [2]f64{160, 96})
		state := movie_state(movie)
		testing.expect(t, state.length > 1.9 && state.length < 2.1)
		// a movie with no sound has the sound's defaults and moves by the time a frame took
		testing.expect_value(t, state.volume, 100)
		at_rest := checksum(movie_frame(movie))
		movie_play(movie)
		for _ in 0 ..< 30 {
			step()
		}
		state = movie_state(movie)
		testing.expectf(t, state.at > 0.45 && state.at < 0.55, "%s: half a second of 1/60 steps, at %v", path, state.at)
		testing.expectf(t, checksum(movie_frame(movie)) != at_rest, "%s changes its picture", path)
		movie_set(movie, at = 1.5)
		testing.expectf(t, abs(movie_state(movie).at - 1.5) < 0.001, "%s moves to a time", path)
		movie_rewind(movie)
		testing.expect_value(t, movie_state(movie).at, 0)
		testing.expect_value(t, checksum(movie_frame(movie)), at_rest)
	}
}

@(test)
test_a_h264_mp4_is_not_a_movie_this_reads :: proc(t: ^testing.T) {
	start_headless(1)
	defer shutdown()
	// an MP4 header with no video track this reads
	bytes := []byte{0, 0, 0, 24, 'f', 't', 'y', 'p', 'i', 's', 'o', 'm', 0, 0, 2, 0, 'i', 's', 'o', 'm', 'a', 'v', 'c', '1'}
	_, ok := add_movie(bytes)
	testing.expect(t, !ok)
}
