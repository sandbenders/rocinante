package roci

import "core:os"
import "core:testing"

// A movie with a sound: tests/movies/tiny-sound.mpg is two seconds of a 440 hertz tone beside the test
// pattern. Headless steps are a sixtieth of a second, and the mixer is stepped with them.

@(private = "file")
sound_movie :: proc() -> []byte {
	data, err := os.read_entire_file("tests/movies/tiny-sound.mpg", context.temp_allocator)
	return data if err == nil else nil
}

@(private = "file")
silent_movie :: proc() -> []byte {
	data, err := os.read_entire_file("tests/movies/tiny.mpg", context.temp_allocator)
	return data if err == nil else nil
}

@(private = "file")
steps :: proc(count: int) {
	for _ in 0 ..< count {
		step()
	}
}

@(private = "file")
sound_of :: proc(picture: Image) -> Sound {
	return movie_of(picture).sound
}

@(test)
test_a_movie_with_sound_has_a_sound_and_one_without_has_none :: proc(t: ^testing.T) {
	start_headless(1)
	defer shutdown()
	loud, ok := add_movie(sound_movie())
	testing.expect(t, ok)
	quiet, quiet_ok := add_movie(silent_movie())
	testing.expect(t, quiet_ok)
	testing.expect(t, movie_has_sound(movie_of(loud)))
	testing.expect(t, !movie_has_sound(movie_of(quiet)))
	state := movie_state(loud)
	testing.expect_value(t, state.volume, 100)
	testing.expect_value(t, state.pan, 0)
	testing.expect_value(t, movie_state(quiet).volume, 100)
	// the movie's sound is as long as its picture
	testing.expect(t, sound_state(sound_of(loud)).length > 1.9 && sound_state(sound_of(loud)).length < 2.1)
	testing.expect(t, !sound_state(sound_of(loud)).playing, "a movie is at rest until it plays")
}

@(test)
test_playing_a_movie_plays_its_sound_and_the_picture_follows_it :: proc(t: ^testing.T) {
	start_headless(1)
	defer shutdown()
	movie, _ := add_movie(sound_movie())
	movie_play(movie)
	testing.expect(t, sound_state(sound_of(movie)).playing)
	steps(30)
	heard := sound_state(sound_of(movie))
	testing.expect(t, heard.at > 0.45 && heard.at < 0.55, "half a second of 1/60 steps")
	shown := movie_state(movie).at
	testing.expect(t, abs(shown - heard.at) < 0.05, "the picture is where the sound is, to a frame")
}

@(test)
test_pausing_a_movie_holds_its_sound_and_playing_goes_on :: proc(t: ^testing.T) {
	start_headless(1)
	defer shutdown()
	movie, _ := add_movie(sound_movie())
	movie_play(movie)
	steps(20)
	movie_pause(movie)
	testing.expect(t, !sound_state(sound_of(movie)).playing)
	held := sound_state(sound_of(movie)).at
	steps(20)
	testing.expect_value(t, sound_state(sound_of(movie)).at, held)
	movie_play(movie)
	steps(20)
	testing.expect(t, sound_state(sound_of(movie)).at > held + 0.3)
}

@(test)
test_a_movie_moved_in_time_moves_its_sound_too :: proc(t: ^testing.T) {
	start_headless(1)
	defer shutdown()
	movie, _ := add_movie(sound_movie())
	movie_set(movie, at = 1.0)
	testing.expect(t, abs(sound_state(sound_of(movie)).at - 1.0) < 0.05)
	movie_forward(movie, 0.5)
	testing.expect(t, abs(sound_state(sound_of(movie)).at - 1.5) < 0.05)
	movie_rewind(movie, 1.0)
	testing.expect(t, abs(sound_state(sound_of(movie)).at - 0.5) < 0.05)
	movie_rewind(movie)
	testing.expect_value(t, sound_state(sound_of(movie)).at, 0)
	// the picture is where the sound is after the move
	movie_play(movie)
	steps(6)
	testing.expect(t, abs(movie_state(movie).at - sound_state(sound_of(movie)).at) < 0.05)
}

@(test)
test_a_movies_volume_and_pan_are_its_sounds :: proc(t: ^testing.T) {
	start_headless(1)
	defer shutdown()
	movie, _ := add_movie(sound_movie())
	movie_set(movie, volume = 40, pan = -30)
	state := movie_state(movie)
	testing.expect(t, abs(state.volume - 40) < 0.001)
	testing.expect(t, abs(state.pan - -30) < 0.001)
	// a movie with no sound takes the settings and says nothing changed
	quiet, _ := add_movie(silent_movie())
	movie_set(quiet, volume = 40, pan = -30)
	testing.expect_value(t, movie_state(quiet).volume, 100)
	testing.expect_value(t, movie_state(quiet).pan, 0)
}

@(test)
test_a_movie_that_plays_faster_ends_sooner_with_its_sound :: proc(t: ^testing.T) {
	start_headless(1)
	defer shutdown()
	movie, _ := add_movie(sound_movie())
	movie_set(movie, speed = 2)
	movie_play(movie)
	steps(30)
	heard := sound_state(sound_of(movie))
	testing.expect(t, heard.speed == 2)
	testing.expect(t, heard.at > 0.9 && heard.at < 1.1, "half a second at twice the speed is a second of the movie")
	testing.expect(t, abs(movie_state(movie).at - heard.at) < 0.06)
}

@(test)
test_a_movie_with_sound_stops_at_its_end_and_plays_again_from_the_start :: proc(t: ^testing.T) {
	start_headless(1)
	defer shutdown()
	movie, _ := add_movie(sound_movie())
	movie_play(movie)
	steps(150)
	testing.expect(t, !movie_state(movie).playing, "the movie came to its end")
	testing.expect(t, !sound_state(sound_of(movie)).playing)
	testing.expect(t, movie_state(movie).at > 1.9, "on its last picture")
	movie_play(movie)
	testing.expect(t, movie_state(movie).playing)
	testing.expect(t, sound_state(sound_of(movie)).at < 0.1, "the sound starts over with the picture")
	steps(12)
	testing.expect(t, movie_state(movie).at < 0.4)
}

@(test)
test_a_looping_movie_with_sound_goes_round_with_its_sound :: proc(t: ^testing.T) {
	start_headless(1)
	defer shutdown()
	movie, _ := add_movie(sound_movie())
	movie_loop(movie)
	testing.expect(t, movie_state(movie).looping)
	testing.expect(t, sound_state(sound_of(movie)).looping)
	steps(150) // two and a half seconds of a two second movie
	state := movie_state(movie)
	testing.expect(t, state.playing, "a loop does not end")
	testing.expect(t, state.at < 1.0, "it came round")
	testing.expect(t, abs(state.at - sound_state(sound_of(movie)).at) < 0.1, "the picture went round with the sound")
	// the loop is the sketch's to turn off: it plays to its end then
	movie_set(movie, looping = false)
	testing.expect(t, !movie_state(movie).looping)
	testing.expect(t, !sound_state(sound_of(movie)).looping)
}

@(test)
test_the_sound_of_a_movie_goes_with_the_sketch :: proc(t: ^testing.T) {
	start_headless(1)
	movie, _ := add_movie(sound_movie())
	movie_play(movie)
	shutdown()
	// a new run: the old movie went with the pictures, and its sound with the mixer
	start_headless(1)
	defer shutdown()
	testing.expect(t, !is_movie(movie))
	other, _ := add_movie(sound_movie())
	testing.expect(t, movie_has_sound(movie_of(other)))
	testing.expect(t, !sound_state(sound_of(other)).playing, "a new movie does not inherit the old one's play")
}
