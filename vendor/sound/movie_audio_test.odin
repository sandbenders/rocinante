// SPDX-License-Identifier: 0BSD
package sound

import "core:os"
import "core:testing"

// The sound of a movie: tests/movies/tiny-sound.mpg is two seconds of a 440 hertz tone beside the
// test pattern, and tiny.mpg has no sound at all.

@(private = "file")
file_bytes :: proc(path: string) -> []byte {
	data, err := os.read_entire_file(path, context.temp_allocator)
	return data if err == nil else nil
}

// How many times the left channel crosses zero going up, over `frames` frames.
@(private = "file")
rising_crossings :: proc(samples: []f32, frames: int) -> int {
	count := 0
	for i in 1 ..< frames {
		if samples[(i - 1) * 2] < 0 && samples[i * 2] >= 0 {
			count += 1
		}
	}
	return count
}

@(test)
test_the_sound_of_a_movie_opens_as_a_stream_with_the_movies_length :: proc(t: ^testing.T) {
	s, ok := stream_open_memory(file_bytes("tests/movies/tiny-sound.mpg"), 2, 48000)
	testing.expect(t, ok)
	defer stream_close(s)
	testing.expect(t, s.length > 47000 * 2 && s.length < 49000 * 2, "about two seconds at the rate asked for")
}

@(test)
test_the_sound_of_a_movie_is_its_tone :: proc(t: ^testing.T) {
	s, ok := stream_open_memory(file_bytes("tests/movies/tiny-sound.mpg"), 2, 44100)
	testing.expect(t, ok)
	defer stream_close(s)
	out := make([]f32, 44100 * 2, context.temp_allocator)
	got := stream_read(s, out, 44100)
	testing.expect_value(t, got, 44100)
	peak: f32
	for v in out {
		peak = max(peak, abs(v))
	}
	testing.expect(t, peak > 0.05 && peak <= 1.0, "a tone that is heard and does not clip")
	// the second after the start holds about 440 cycles' worth of rising crossings: 440 a second
	crossings := rising_crossings(out, got)
	testing.expect(t, crossings > 420 && crossings < 460, "440 hertz")
}

@(test)
test_a_stream_of_a_movies_sound_seeks_backwards_and_forwards :: proc(t: ^testing.T) {
	s, ok := stream_open_memory(file_bytes("tests/movies/tiny-sound.mpg"), 2, 44100)
	testing.expect(t, ok)
	defer stream_close(s)
	all := make([]f32, 80000 * 2, context.temp_allocator)
	total := stream_read(s, all, 80000)
	testing.expect(t, total > 80000 - 2000, "most of the two seconds")
	// forward, from the start: the same frames as reading through
	testing.expect(t, stream_seek(s, 0))
	forward := make([]f32, 1000 * 2, context.temp_allocator)
	testing.expect(t, stream_seek(s, 30000))
	testing.expect_value(t, stream_read(s, forward, 1000), 1000)
	for i in 0 ..< 1000 * 2 {
		if abs(forward[i] - all[30000 * 2 + i]) > 1e-6 {
			testing.expectf(t, false, "frame %d differs after a seek forward", i / 2)
			break
		}
	}
	// backwards from there
	testing.expect(t, stream_seek(s, 1234))
	testing.expect_value(t, stream_read(s, forward, 1000), 1000)
	for i in 0 ..< 1000 * 2 {
		if abs(forward[i] - all[1234 * 2 + i]) > 1e-6 {
			testing.expectf(t, false, "frame %d differs after a seek back", i / 2)
			break
		}
	}
}

@(test)
test_a_stream_of_a_movies_sound_ends_and_can_start_again :: proc(t: ^testing.T) {
	s, ok := stream_open_memory(file_bytes("tests/movies/tiny-sound.mpg"), 2, 44100)
	testing.expect(t, ok)
	defer stream_close(s)
	out := make([]f32, 100000 * 2, context.temp_allocator)
	got := stream_read(s, out, 100000)
	testing.expect(t, got < 100000, "the end comes before a hundred thousand frames")
	testing.expect_value(t, stream_read(s, out, 10), 0)
	testing.expect(t, stream_seek(s, 0))
	testing.expect_value(t, stream_read(s, out, 10), 10)
}

@(test)
test_a_movie_with_no_sound_has_no_sound_stream :: proc(t: ^testing.T) {
	_, ok := stream_open_memory(file_bytes("tests/movies/tiny.mpg"), 2, 44100)
	testing.expect(t, !ok)
}

@(test)
test_the_whole_sound_of_a_movie_can_be_decoded_at_once :: proc(t: ^testing.T) {
	samples, ok := decode(file_bytes("tests/movies/tiny-sound.mpg"), 2, 44100, context.temp_allocator)
	testing.expect(t, ok)
	testing.expect(t, len(samples) / 2 > 80000, "about two seconds")
}
