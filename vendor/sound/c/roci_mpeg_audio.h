// SPDX-License-Identifier: 0BSD
//
// The sound of an MPEG-1 program stream (a `.mpg` movie), as a decoding backend for miniaudio, over
// pl_mpeg (included by roci_sound.c after roci_movie.h, which holds pl_mpeg's code). It reads the
// whole file through the decoder's own read (a movie's sound is not found without its picture's
// packets in between), keeps video off so only the audio packets are decoded, and gives the sound
// in the file's own rate, which miniaudio's decoder converts. A file that is not a program stream,
// or has no audio stream, fails at once so the next decoder gets its turn.
//
// pl_mpeg cannot seek by audio alone, so a move backwards starts the stream again and a move
// forwards decodes the frames in between and drops them (an MP2 frame is 1152 samples and decodes
// in microseconds, so a minute of it takes a few milliseconds).

typedef struct {
	ma_data_source_base base;
	plm_t *plm;
	uint8_t *bytes;
	ma_uint32 rate;
	ma_uint64 frames;  // in the file, by its duration
	ma_uint64 cursor;  // the next frame to give
	float held[PLM_AUDIO_SAMPLES_PER_FRAME * 2];
	int held_frames;   // decoded and not given yet, from held_at
	int held_at;
} roci_mpeg_audio;

// The next frame of sound as two floats, or 0 at the end.
static int roci_mpeg_audio_next(roci_mpeg_audio *a, float *left, float *right) {
	if (a->held_at >= a->held_frames) {
		plm_samples_t *samples = plm_decode_audio(a->plm);
		if (samples == NULL || samples->count <= 0) {
			return 0;
		}
		memcpy(a->held, samples->interleaved, sizeof(float) * 2 * (size_t)samples->count);
		a->held_frames = (int)samples->count;
		a->held_at = 0;
	}
	*left = a->held[a->held_at * 2];
	*right = a->held[a->held_at * 2 + 1];
	a->held_at += 1;
	return 1;
}

static ma_result roci_mpeg_audio_read(ma_data_source *source, void *out, ma_uint64 count, ma_uint64 *read) {
	roci_mpeg_audio *a = (roci_mpeg_audio *)source;
	float *dst = (float *)out;
	ma_uint64 done = 0;
	if (count > a->frames - a->cursor) {
		count = a->frames - a->cursor;
	}
	while (done < count) {
		float left, right;
		if (!roci_mpeg_audio_next(a, &left, &right)) {
			break;
		}
		dst[done * 2] = left;
		dst[done * 2 + 1] = right;
		done += 1;
	}
	a->cursor += done;
	*read = done;
	if (done == 0 && count > 0) {
		return MA_AT_END;
	}
	return MA_SUCCESS;
}

static ma_result roci_mpeg_audio_seek(ma_data_source *source, ma_uint64 frame) {
	roci_mpeg_audio *a = (roci_mpeg_audio *)source;
	if (frame > a->frames) {
		return MA_BAD_SEEK;
	}
	if (frame < a->cursor || (frame == 0 && a->cursor != 0)) {
		plm_rewind(a->plm);
		a->cursor = 0;
		a->held_frames = 0;
		a->held_at = 0;
	}
	// whole frames that fall before the target are decoded and dropped without copying
	while (a->cursor < frame) {
		ma_uint64 left_in_held = (ma_uint64)(a->held_frames - a->held_at);
		if (left_in_held > 0) {
			ma_uint64 take = frame - a->cursor < left_in_held ? frame - a->cursor : left_in_held;
			a->held_at += (int)take;
			a->cursor += take;
			continue;
		}
		plm_samples_t *samples = plm_decode_audio(a->plm);
		if (samples == NULL || samples->count <= 0) {
			break;
		}
		memcpy(a->held, samples->interleaved, sizeof(float) * 2 * (size_t)samples->count);
		a->held_frames = (int)samples->count;
		a->held_at = 0;
	}
	return a->cursor == frame ? MA_SUCCESS : MA_BAD_SEEK;
}

static ma_result roci_mpeg_audio_format(ma_data_source *source, ma_format *format, ma_uint32 *channels, ma_uint32 *rate, ma_channel *map, size_t map_cap) {
	roci_mpeg_audio *a = (roci_mpeg_audio *)source;
	*format = ma_format_f32;
	*channels = 2;
	*rate = a->rate;
	if (map != NULL) {
		ma_channel_map_init_standard(ma_standard_channel_map_default, map, map_cap, 2);
	}
	return MA_SUCCESS;
}

static ma_result roci_mpeg_audio_cursor(ma_data_source *source, ma_uint64 *cursor) {
	*cursor = ((roci_mpeg_audio *)source)->cursor;
	return MA_SUCCESS;
}

static ma_result roci_mpeg_audio_length(ma_data_source *source, ma_uint64 *length) {
	*length = ((roci_mpeg_audio *)source)->frames;
	return MA_SUCCESS;
}

static ma_data_source_vtable roci_mpeg_audio_vtable = {
	roci_mpeg_audio_read, roci_mpeg_audio_seek, roci_mpeg_audio_format, roci_mpeg_audio_cursor, roci_mpeg_audio_length, NULL, 0
};

static void roci_mpeg_audio_free(roci_mpeg_audio *a, const ma_allocation_callbacks *allocation) {
	if (a->plm != NULL) {
		plm_destroy(a->plm);
	}
	free(a->bytes);
	ma_free(a, allocation);
}

static ma_result roci_mpeg_audio_init(void *user_data, ma_read_proc on_read, ma_seek_proc on_seek, ma_tell_proc on_tell, void *source_user,
	const ma_decoding_backend_config *config, const ma_allocation_callbacks *allocation, ma_data_source **out) {
	(void)user_data;
	(void)config;
	(void)on_tell;
	roci_mpeg_audio *a = (roci_mpeg_audio *)ma_calloc(sizeof(roci_mpeg_audio), allocation);
	if (a == NULL) {
		return MA_OUT_OF_MEMORY;
	}
	// a program stream starts with the pack start code 00 00 01 BA
	unsigned char head[4];
	size_t got = 0;
	if (on_read(source_user, head, sizeof(head), &got) != MA_SUCCESS || got != sizeof(head) || head[0] != 0 || head[1] != 0 || head[2] != 1 || head[3] != 0xBA) {
		ma_free(a, allocation);
		return MA_INVALID_FILE;
	}
	if (on_seek(source_user, 0, ma_seek_origin_start) != MA_SUCCESS) {
		ma_free(a, allocation);
		return MA_BAD_SEEK;
	}
	size_t size = 0;
	size_t capacity = 1 << 20;
	a->bytes = (uint8_t *)malloc(capacity);
	while (a->bytes != NULL) {
		if (size == capacity) {
			uint8_t *grown = (uint8_t *)realloc(a->bytes, capacity * 2);
			if (grown == NULL) {
				break;
			}
			a->bytes = grown;
			capacity *= 2;
		}
		size_t chunk = 0;
		ma_result result = on_read(source_user, a->bytes + size, capacity - size, &chunk);
		size += chunk;
		if (result != MA_SUCCESS || chunk == 0) {
			break;
		}
	}
	if (a->bytes == NULL || size < 16) {
		roci_mpeg_audio_free(a, allocation);
		return MA_INVALID_FILE;
	}
	a->plm = plm_create_with_memory(a->bytes, size, 0);
	if (a->plm == NULL || !plm_probe(a->plm, 5 * 1024 * 1024) || plm_get_num_audio_streams(a->plm) < 1) {
		roci_mpeg_audio_free(a, allocation);
		return MA_INVALID_FILE;
	}
	plm_set_video_enabled(a->plm, 0);
	plm_set_audio_enabled(a->plm, 1);
	a->rate = (ma_uint32)plm_get_samplerate(a->plm);
	double duration = plm_get_duration(a->plm);
	if (a->rate == 0 || !(duration > 0)) {
		roci_mpeg_audio_free(a, allocation);
		return MA_INVALID_FILE;
	}
	a->frames = (ma_uint64)(duration * a->rate);
	ma_data_source_config source_config = ma_data_source_config_init();
	source_config.vtable = &roci_mpeg_audio_vtable;
	if (ma_data_source_init(&source_config, &a->base) != MA_SUCCESS) {
		roci_mpeg_audio_free(a, allocation);
		return MA_ERROR;
	}
	*out = (ma_data_source *)a;
	return MA_SUCCESS;
}

static void roci_mpeg_audio_uninit(void *user_data, ma_data_source *source, const ma_allocation_callbacks *allocation) {
	(void)user_data;
	roci_mpeg_audio *a = (roci_mpeg_audio *)source;
	ma_data_source_uninit(&a->base);
	roci_mpeg_audio_free(a, allocation);
}

static ma_decoding_backend_vtable roci_mpeg_audio_backend = {
	roci_mpeg_audio_init, NULL, NULL, NULL, roci_mpeg_audio_uninit
};
