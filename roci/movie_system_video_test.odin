#+build darwin
package roci

import "core:testing"
import sound_files "../vendor/sound"

// H.264 and HEVC movies, which a Mac's own decoder reads (tests/movies/tiny-h264.mp4, tiny-h264.mkv and tiny-hevc.mp4: the two seconds
// of test pattern the other movies are, 160 by 96, 25 pictures a second).
@(test)
test_an_h264_or_hevc_movie_plays_in_the_roci_layer_on_a_mac :: proc(t: ^testing.T) {
	start_headless(1)
	defer shutdown()
	if !sound_files.video_available() {
		return
	}
	for path in ([?]string{"tests/movies/tiny-h264.mp4", "tests/movies/tiny-h264.mkv", "tests/movies/tiny-hevc.mp4"}) {
		movie, ok := add_movie(file(path))
		testing.expectf(t, ok, "%s opens", path)
		if !ok {
			continue
		}
		testing.expect(t, is_movie(movie))
		testing.expect_value(t, image_size(movie), [2]f64{160, 96})
		state := movie_state(movie)
		testing.expect(t, state.length > 1.9 && state.length < 2.1)
		at_rest := checksum(movie_frame(movie))
		movie_play(movie)
		for _ in 0 ..< 30 {
			step()
		}
		testing.expectf(t, checksum(movie_frame(movie)) != at_rest, "%s changes its picture", path)
		movie_set(movie, at = 1.5)
		testing.expectf(t, abs(movie_state(movie).at - 1.5) < 0.001, "%s moves to a time", path)
		movie_rewind(movie)
		testing.expect_value(t, checksum(movie_frame(movie)), at_rest)
	}
}
