// SPDX-License-Identifier: 0BSD
//
// Movies: `load "clip.mpg"` gives a picture that changes as the movie plays, so it goes wherever a
// picture goes (drawn, a fill, made over by the pixel verbs) and `play`, `loop`, `pause`, `rewind`
// and `set` move it. The picture a sketch holds is the movie's own number, which never changes;
// every verb that takes a picture asks `movie_frame` for the picture of the moment, which is the
// number itself for anything that is not a movie. The decoding is vendor/sound's (MPEG-1, pl_mpeg);
// the movie moves on by the time a frame took (`movies_step`, once a frame, as sounds do) and the
// picture of a frame is made the first time it is asked for, so a movie nobody shows costs only
// its decoding. A movie that has sound also has a sound of the mixer's, made from the same bytes
// (`add_sound` reads an MPEG program stream's audio), which `play`, `loop`, `pause`, `rewind`,
// `forward` and `set` move together with the picture; the picture then follows the sound's clock,
// as players do, so the two cannot drift, a stalled sound holds the picture and a movie that
// has no sound moves by the time a frame took, as before.
package roci

import "audio"
import "core:strings"
import sound_files "../vendor/sound"
import "gfx"

// What a movie is doing now; a number that is no movie gives every field 0.
Movie_State :: struct {
	playing: bool,
	looping: bool,
	at:      f64, // seconds
	length:  f64, // seconds
	speed:   f64,
	volume:  f64, // 0 to 100: 100 for a movie that has no sound
	pan:     f64, // -100 to 100
}

@(private)
Playing_Movie :: struct {
	file:    sound_files.Movie,
	current: Image, // the picture of the moment: `handle` until the first new picture is made
	moved:   bool,  // the decoder may hold a picture that no picture of ours shows yet
	playing: bool,
	looping: bool,
	speed:   f64,
	sound:       Sound, // the movie's sound in the mixer, 0 when it has none
	sound_epoch: int,   // which set of sounds `sound` belongs to (`sound_epoch`)
}

@(thread_local) @(private) movies: map[Image]^Playing_Movie
@(thread_local) @(private) movies_epoch: int // which set of pictures the numbers of `movies` belong to

// Opens a movie from the bytes of an MPEG-1 file and gives the picture that stands for it, showing
// its first picture, at rest. False for bytes that are no movie.
add_movie :: proc(bytes: []u8) -> (Image, bool) {
	file, ok := sound_files.movie_open(bytes)
	if !ok {
		return 0, false
	}
	pixels, _ := sound_files.movie_picture(file)
	handle, made := gfx.image_add_pixels(file.width, file.height, pixels)
	if !made {
		sound_files.movie_close(&file)
		return 0, false
	}
	movies_forget_stale()
	if movies == nil {
		movies = make(map[Image]^Playing_Movie)
	}
	m := new(Playing_Movie)
	m^ = Playing_Movie{file = file, current = handle, speed = 1}
	// the sound of the movie, when it has some: the picture follows its clock, so it does not loop by itself
	if sound, has := add_sound(bytes); has {
		m.sound = sound
		m.sound_epoch = sounds_epoch
		sound_files.movie_set_loop(m.file, false)
	}
	movies[handle] = m
	return handle, true
}

// Whether a file is read as a movie, by what its name ends with (in any case): `.mpg` and `.mpeg` (MPEG-1),
// `.webm`, `.mp4`, `.m4v`, `.mov` and `.mkv` (AV1, VP9 and VP8 where the build has their decoders, H.264 and HEVC where the system has one; the file says which it holds).
is_movie_file :: proc(path: string) -> bool {
	lower := strings.to_lower(path, context.temp_allocator)
	for suffix in ([?]string{".mpg", ".mpeg", ".webm", ".mp4", ".m4v", ".mov", ".mkv"}) {
		if strings.has_suffix(lower, suffix) {
			return true
		}
	}
	return false
}

// Whether a picture is a movie.
is_movie :: proc(picture: Image) -> bool {
	movies_forget_stale()
	return picture in movies
}

// The picture to draw for a picture number: for a movie the picture of the moment, made now when the
// movie has moved on since the last one was; the number itself for anything else.
movie_frame :: proc(picture: Image) -> Image {
	if len(movies) == 0 {
		return picture
	}
	m := movie_of(picture)
	if m == nil {
		return picture
	}
	if m.moved {
		m.moved = false
		pixels, fresh := sound_files.movie_picture(m.file)
		if fresh {
			if id, ok := gfx.image_add_pixels(m.file.width, m.file.height, pixels); ok {
				if m.current != picture {
					gfx.image_release(m.current)
				}
				m.current = id
			}
		}
	}
	if gfx.image_data(m.current) == nil {
		m.current = picture
	}
	gfx.image_touch(m.current)
	return m.current
}

// How a movie is: playing or not, looping, where it is and how long it is, and its speed.
movie_state :: proc(picture: Image) -> Movie_State {
	m := movie_of(picture)
	if m == nil {
		return {}
	}
	state := Movie_State{playing = m.playing, looping = m.looping, at = sound_files.movie_time(m.file), length = m.file.duration, speed = m.speed, volume = 100}
	if movie_has_sound(m) {
		heard := sound_state(m.sound)
		state.volume = heard.volume
		state.pan = heard.pan
	}
	return state
}

// Starts a movie, from where it is, or from its start when it had come to its end.
movie_play :: proc(picture: Image) {
	if m := movie_of(picture); m != nil {
		if !m.looping && sound_files.movie_ended(m.file) {
			movie_to(m, 0)
		}
		m.playing = true
		movie_sound_start(m)
	}
}

// Starts a movie over and over: it begins again each time it ends.
movie_loop :: proc(picture: Image) {
	if m := movie_of(picture); m != nil {
		m.looping = true
		sound_files.movie_set_loop(m.file, !movie_has_sound(m))
		m.playing = true
		movie_sound_start(m)
	}
}

// Stops a movie where it is; `movie_play` goes on from there.
movie_pause :: proc(picture: Image) {
	if m := movie_of(picture); m != nil {
		m.playing = false
		if movie_has_sound(m) {
			pause(m.sound)
		}
	}
}

// Puts a movie back at its start, or `by` seconds back from where it is.
movie_rewind :: proc(picture: Image, by := Maybe(f64){}) {
	if m := movie_of(picture); m != nil {
		back, has := by.?
		movie_to(m, sound_files.movie_time(m.file) - back if has else 0)
	}
}

// Puts a movie `by` seconds on from where it is.
movie_forward :: proc(picture: Image, by: f64) {
	if m := movie_of(picture); m != nil {
		movie_to(m, sound_files.movie_time(m.file) + by)
	}
}

// Changes a movie: where it is (`at`, seconds), how fast it plays (`speed`, 1 is as filmed, 0 stops
// the picture without pausing) and whether it loops.
movie_set :: proc(picture: Image, at: Maybe(f64) = nil, speed: Maybe(f64) = nil, looping: Maybe(bool) = nil, volume: Maybe(f64) = nil, pan: Maybe(f64) = nil) {
	m := movie_of(picture)
	if m == nil {
		return
	}
	if v, ok := at.?; ok {
		movie_to(m, v)
	}
	if v, ok := speed.?; ok {
		m.speed = max(v, 0)
	}
	if v, ok := looping.?; ok {
		m.looping = v
		sound_files.movie_set_loop(m.file, v && !movie_has_sound(m))
	}
	if movie_has_sound(m) {
		set_sound(m.sound, volume = volume, pan = pan, speed = m.speed if speed != nil else nil, looping = looping)
	}
}

// Moves every movie that is playing on by `seconds` (the time a frame took). Called once a frame.
movies_step :: proc(seconds: f64) {
	for _, m in movies {
		if !m.playing {
			continue
		}
		if movie_has_sound(m) {
			movie_follow_sound(m)
		} else {
			sound_files.movie_advance(m.file, seconds * m.speed)
			m.moved = true
		}
		if !m.looping && sound_files.movie_ended(m.file) {
			m.playing = false
			if movie_has_sound(m) {
				pause(m.sound)
			}
		}
	}
}

// Lets go of every movie. Called by `shutdown`; the pictures go with all the others.
movies_stop :: proc() {
	for _, m in movies {
		sound_files.movie_close(&m.file)
		free(m)
	}
	delete(movies)
	movies = nil
}

@(private)
movie_of :: proc(picture: Image) -> ^Playing_Movie {
	movies_forget_stale()
	return movies[picture] if picture in movies else nil
}

@(private)
movie_to :: proc(m: ^Playing_Movie, time: f64) {
	sound_files.movie_seek(m.file, time)
	m.moved = true
	if movie_has_sound(m) {
		set_sound(m.sound, at = sound_files.movie_time(m.file))
	}
}

// Whether the movie has a sound that is still there (a restart lets every sound go).
@(private)
movie_has_sound :: proc(m: ^Playing_Movie) -> bool {
	return m.sound != 0 && m.sound_epoch == sounds_epoch && audio.has_sound(the_mixer(), m.sound)
}

// Starts the sound of a movie from where the movie is, looping when the movie does.
@(private)
movie_sound_start :: proc(m: ^Playing_Movie) {
	if !movie_has_sound(m) {
		return
	}
	set_sound(m.sound, speed = m.speed)
	if m.looping {
		loop(m.sound)
	} else {
		play(m.sound)
	}
}

// Puts the picture where the sound is: on by what the sound has gone ahead of it, or, when the sound
// is behind it (it wrapped round, or was moved), at the sound's place.
@(private)
movie_follow_sound :: proc(m: ^Playing_Movie) {
	heard := sound_state(m.sound)
	here := sound_files.movie_time(m.file)
	ahead := heard.at - here
	if ahead < -0.1 {
		sound_files.movie_seek(m.file, heard.at)
		m.moved = true
	} else if ahead > 0 {
		sound_files.movie_advance(m.file, ahead)
		m.moved = true
	}
	// a sound that has ended where the picture has not (the two lengths differ a little) takes the picture to its end
	if !heard.playing && !m.looping && heard.at >= heard.length - 0.001 {
		sound_files.movie_advance(m.file, m.file.duration - sound_files.movie_time(m.file) + 1)
		m.moved = true
	}
}

// A restart lets go of every picture, and so of the numbers movies are known by.
@(private)
movies_forget_stale :: proc() {
	if movies_epoch != gfx.images_epoch() {
		movies_stop()
		movies_epoch = gfx.images_epoch()
	}
}
