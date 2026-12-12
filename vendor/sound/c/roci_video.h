// SPDX-License-Identifier: 0BSD
//
// AV1, VP9 and VP8 movies in WebM and MP4 files: a small reader of the two containers (it lists the
// pictures of the video track: where each is, when it is shown and whether it can be started from),
// and the decoders dav1d (BSD-2-Clause, AV1) and libvpx (BSD-3-Clause, VP9 and VP8), built by
// tools/video-libs.sh. Moved on by the seconds a frame took, like the MPEG-1 movies of roci_movie.h,
// which hands a file to roci_web_open when it is not an MPEG program stream. The file is only
// compiled in when the build says ROCI_VIDEO, so a system without the two libraries still builds.
// Only the picture is read (the sound of these files is not decoded yet), nothing waits and nothing
// but the movie's own memory is touched.
#ifdef ROCI_VIDEO
#include <dav1d/dav1d.h>
#include <vpx/vpx_decoder.h>
#include <vpx/vp8dx.h>

// H.264 and HEVC are decoded by the system (no decoder of ours, since the codecs are patented and each system has a licensed
// one): VideoToolbox on a Mac. Where a system has none, a file with such a picture is not a movie this reads.
#ifdef __APPLE__
#define ROCI_SYSTEM_VIDEO 1
#include <CoreFoundation/CoreFoundation.h>
#include <CoreMedia/CoreMedia.h>
#include <CoreVideo/CoreVideo.h>
#include <VideoToolbox/VideoToolbox.h>
#endif

enum { ROCI_CODEC_NONE = 0, ROCI_CODEC_VP8, ROCI_CODEC_VP9, ROCI_CODEC_AV1, ROCI_CODEC_H264, ROCI_CODEC_HEVC };

typedef struct {
	uint64_t offset; // where the picture's bytes are in the file
	uint32_t size;
	double pts; // seconds, when it is shown
	int key;    // it can be started from
} roci_sample;

typedef struct {
	int codec;
	int width, height;
	roci_sample *samples; // in the order they are decoded
	size_t count, capacity;
	uint8_t *config; // AV1's configuration OBUs (the sequence header), when the container keeps them apart
	size_t config_size;
	double duration;
} roci_track;

static int roci_track_add(roci_track *t, uint64_t offset, uint64_t size, double pts, int key) {
	if (t->count == t->capacity) {
		size_t capacity = t->capacity ? t->capacity * 2 : 256;
		roci_sample *grown = (roci_sample *)realloc(t->samples, capacity * sizeof(roci_sample));
		if (grown == NULL) {
			return 0;
		}
		t->samples = grown;
		t->capacity = capacity;
	}
	if (size > 0x7fffffffu) {
		return 0;
	}
	t->samples[t->count++] = (roci_sample){offset, (uint32_t)size, pts, key};
	return 1;
}

static void roci_track_free(roci_track *t) {
	free(t->samples);
	free(t->config);
	memset(t, 0, sizeof(*t));
}

// ---- WebM (Matroska): read as one flat run of elements, which also copes with sizes left unknown ----

static int roci_ebml_id(const uint8_t *d, size_t n, size_t *at, uint32_t *id) {
	if (*at >= n) {
		return 0;
	}
	int len = 1;
	uint8_t first = d[*at];
	while (len <= 4 && !(first & (0x80 >> (len - 1)))) {
		len++;
	}
	if (len > 4 || *at + (size_t)len > n) {
		return 0;
	}
	uint32_t v = 0;
	for (int i = 0; i < len; i++) {
		v = (v << 8) | d[*at + i];
	}
	*at += (size_t)len;
	*id = v;
	return 1;
}

static int roci_ebml_size(const uint8_t *d, size_t n, size_t *at, uint64_t *size) {
	if (*at >= n) {
		return 0;
	}
	int len = 1;
	uint8_t first = d[*at];
	while (len <= 8 && !(first & (0x80 >> (len - 1)))) {
		len++;
	}
	if (len > 8 || *at + (size_t)len > n) {
		return 0;
	}
	uint64_t v = first & (0xff >> len);
	int ones = (v == (uint64_t)(0xff >> len));
	for (int i = 1; i < len; i++) {
		v = (v << 8) | d[*at + i];
		ones = ones && d[*at + i] == 0xff;
	}
	*at += (size_t)len;
	*size = ones ? UINT64_MAX : v;
	return 1;
}

static uint64_t roci_be(const uint8_t *p, int n) {
	uint64_t v = 0;
	for (int i = 0; i < n; i++) {
		v = (v << 8) | p[i];
	}
	return v;
}

static int roci_webm_codec(const uint8_t *s, size_t n) {
	if (n == 5 && memcmp(s, "V_VP8", 5) == 0) {
		return ROCI_CODEC_VP8;
	}
	if (n == 5 && memcmp(s, "V_VP9", 5) == 0) {
		return ROCI_CODEC_VP9;
	}
	if (n == 5 && memcmp(s, "V_AV1", 5) == 0) {
		return ROCI_CODEC_AV1;
	}
#ifdef ROCI_SYSTEM_VIDEO
	if (n == 15 && memcmp(s, "V_MPEG4/ISO/AVC", 15) == 0) {
		return ROCI_CODEC_H264;
	}
	if (n == 16 && memcmp(s, "V_MPEGH/ISO/HEVC", 16) == 0) {
		return ROCI_CODEC_HEVC;
	}
#endif
	return ROCI_CODEC_NONE;
}

// What is done when a track entry is over: the first video one the decoders know is the one kept.
#define ROCI_END_ENTRY \
	if (t_type == 1 && t_codec != ROCI_CODEC_NONE && video_number == 0) { \
		video_number = t_number; \
		track.codec = t_codec; \
		track.width = (int)t_width; \
		track.height = (int)t_height; \
		if (t_codec == ROCI_CODEC_AV1 && t_private_size > 4) { \
			track.config = (uint8_t *)malloc(t_private_size - 4); \
			if (track.config != NULL) { \
				memcpy(track.config, t_private + 4, t_private_size - 4); \
				track.config_size = t_private_size - 4; \
			} \
		} \
		if ((t_codec == ROCI_CODEC_H264 || t_codec == ROCI_CODEC_HEVC) && t_private_size > 0) { \
			track.config = (uint8_t *)malloc(t_private_size); \
			if (track.config != NULL) { \
				memcpy(track.config, t_private, t_private_size); \
				track.config_size = t_private_size; \
			} \
		} \
	} \
	free(t_private); \
	t_private = NULL; \
	t_private_size = 0; \
	t_number = t_type = t_width = t_height = 0; \
	t_codec = ROCI_CODEC_NONE;

// Reads a WebM file's video track (the first it can decode). 1 when there is one with pictures.
static int roci_webm_read(const uint8_t *d, size_t n, roci_track *out) {
	size_t at = 0;
	uint32_t id;
	uint64_t size;
	uint64_t scale = 1000000; // nanoseconds a tick of the clock is
	int64_t cluster_time = 0;
	uint64_t video_number = 0; // the track whose pictures are kept
	// the track being read, until its entry is over
	uint64_t t_number = 0, t_type = 0, t_width = 0, t_height = 0;
	int t_codec = ROCI_CODEC_NONE;
	uint8_t *t_private = NULL;
	size_t t_private_size = 0;
	int last_group_sample = -1; // the sample made by the BlockGroup being read, which a reference makes a non-key picture
	int in_group = 0;
	int ok = 1;
	roci_track track;
	memset(&track, 0, sizeof(track));
	while (ok && roci_ebml_id(d, n, &at, &id) && roci_ebml_size(d, n, &at, &size)) {
		switch (id) {
		// containers, entered rather than skipped
		case 0x18538067: // Segment
		case 0x1F43B675: // Cluster: the track entries are over
			ROCI_END_ENTRY
			continue;
		case 0x1654AE6B: // Tracks
		case 0x1549A966: // Info
		case 0xE0:       // Video
			continue;
		case 0xAE: // TrackEntry: the one before is over
			ROCI_END_ENTRY
			continue;
		case 0xA0: // BlockGroup
			in_group = 1;
			last_group_sample = -1;
			continue;
		default:
			break;
		}
		if (size == UINT64_MAX || size > n - at) {
			break; // an element that is not a container and runs on or off the end
		}
		const uint8_t *p = d + at;
		switch (id) {
		case 0x2AD7B1: // TimecodeScale
			scale = roci_be(p, (int)(size > 8 ? 8 : size));
			break;
		case 0xE7: // Cluster Timecode
			cluster_time = (int64_t)roci_be(p, (int)(size > 8 ? 8 : size));
			break;
		case 0xD7:
			t_number = roci_be(p, (int)(size > 8 ? 8 : size));
			break;
		case 0x83:
			t_type = roci_be(p, (int)(size > 8 ? 8 : size));
			break;
		case 0x86:
			t_codec = roci_webm_codec(p, (size_t)size);
			break;
		case 0xB0:
			t_width = roci_be(p, (int)(size > 8 ? 8 : size));
			break;
		case 0xBA:
			t_height = roci_be(p, (int)(size > 8 ? 8 : size));
			break;
		case 0x63A2: // CodecPrivate
			free(t_private);
			t_private = (uint8_t *)malloc((size_t)size + 1);
			if (t_private != NULL) {
				memcpy(t_private, p, (size_t)size);
				t_private_size = (size_t)size;
			}
			break;
		case 0xFB: // ReferenceBlock: the picture before it is not a key one
			if (in_group && last_group_sample >= 0) {
				track.samples[last_group_sample].key = 0;
			}
			break;
		case 0xA3: // SimpleBlock
		case 0xA1: { // Block
			size_t q = 0;
			uint64_t number;
			if (!roci_ebml_size(p, (size_t)size, &q, &number) || q + 3 > size) {
				break;
			}
			if (number != video_number || video_number == 0) {
				break;
			}
			int16_t relative = (int16_t)((p[q] << 8) | p[q + 1]);
			uint8_t flags = p[q + 2];
			if (flags & 0x06) {
				break; // laced blocks are not used for video
			}
			q += 3;
			double pts = (double)(cluster_time + relative) * (double)scale / 1e9;
			int key = id == 0xA3 ? (flags & 0x80) != 0 : 1;
			if (!roci_track_add(&track, at + q, size - q, pts, key)) {
				ok = 0;
			}
			if (id == 0xA1) {
				last_group_sample = (int)track.count - 1;
			}
			break;
		}
		default:
			break;
		}
		at += (size_t)size;
	}
	free(t_private);
	if (!ok || track.codec == ROCI_CODEC_NONE || track.count == 0) {
		roci_track_free(&track);
		return 0;
	}
	*out = track;
	return 1;
}

// ---- MP4 (ISO base media): the sample tables of the first video track it can decode ----

static uint32_t roci_u32(const uint8_t *p) {
	return (uint32_t)roci_be(p, 4);
}

// Finds a box named `type` among the boxes in d[from, to). Gives where its payload starts and ends.
static int roci_box_find(const uint8_t *d, size_t from, size_t to, const char *type, size_t *start, size_t *end) {
	size_t at = from;
	while (at + 8 <= to) {
		uint64_t size = roci_u32(d + at);
		size_t header = 8;
		if (size == 1) {
			if (at + 16 > to) {
				return 0;
			}
			size = roci_be(d + at + 8, 8);
			header = 16;
		} else if (size == 0) {
			size = to - at;
		}
		if (size < header || size > to - at) {
			return 0;
		}
		if (memcmp(d + at + 4, type, 4) == 0) {
			*start = at + header;
			*end = at + (size_t)size;
			return 1;
		}
		at += (size_t)size;
	}
	return 0;
}

static int roci_mp4_track(const uint8_t *d, size_t trak_start, size_t trak_end, roci_track *out) {
	size_t a, b, mdia_s, mdia_e, minf_s, minf_e, stbl_s, stbl_e;
	if (!roci_box_find(d, trak_start, trak_end, "mdia", &mdia_s, &mdia_e)) {
		return 0;
	}
	if (!roci_box_find(d, mdia_s, mdia_e, "hdlr", &a, &b) || b - a < 12 || memcmp(d + a + 8, "vide", 4) != 0) {
		return 0;
	}
	if (!roci_box_find(d, mdia_s, mdia_e, "mdhd", &a, &b) || b - a < 20) {
		return 0;
	}
	uint32_t timescale = d[a] == 1 ? roci_u32(d + a + 20) : roci_u32(d + a + 12);
	if (timescale == 0) {
		return 0;
	}
	if (!roci_box_find(d, mdia_s, mdia_e, "minf", &minf_s, &minf_e) || !roci_box_find(d, minf_s, minf_e, "stbl", &stbl_s, &stbl_e)) {
		return 0;
	}
	roci_track track;
	memset(&track, 0, sizeof(track));
	// the sample description: the codec, the size and, for AV1, its configuration
	if (!roci_box_find(d, stbl_s, stbl_e, "stsd", &a, &b) || b - a < 8 + 8 + 78) {
		return 0;
	}
	size_t entry = a + 8;
	if (memcmp(d + entry + 4, "av01", 4) == 0) {
		track.codec = ROCI_CODEC_AV1;
	} else if (memcmp(d + entry + 4, "vp09", 4) == 0) {
		track.codec = ROCI_CODEC_VP9;
	} else if (memcmp(d + entry + 4, "vp08", 4) == 0) {
		track.codec = ROCI_CODEC_VP8;
#ifdef ROCI_SYSTEM_VIDEO
	} else if (memcmp(d + entry + 4, "avc1", 4) == 0 || memcmp(d + entry + 4, "avc3", 4) == 0) {
		track.codec = ROCI_CODEC_H264;
	} else if (memcmp(d + entry + 4, "hvc1", 4) == 0 || memcmp(d + entry + 4, "hev1", 4) == 0) {
		track.codec = ROCI_CODEC_HEVC;
#endif
	} else {
		return 0;
	}
	size_t entry_end = entry + roci_u32(d + entry);
	if (entry_end > b) {
		entry_end = b;
	}
	track.width = (int)roci_be(d + entry + 32, 2);
	track.height = (int)roci_be(d + entry + 34, 2);
	if (track.codec == ROCI_CODEC_AV1 && roci_box_find(d, entry + 86, entry_end, "av1C", &a, &b) && b - a > 4) {
		track.config = (uint8_t *)malloc(b - a - 4);
		if (track.config != NULL) {
			memcpy(track.config, d + a + 4, b - a - 4);
			track.config_size = b - a - 4;
		}
	}
	if ((track.codec == ROCI_CODEC_H264 && roci_box_find(d, entry + 86, entry_end, "avcC", &a, &b)) ||
	    (track.codec == ROCI_CODEC_HEVC && roci_box_find(d, entry + 86, entry_end, "hvcC", &a, &b))) {
		track.config = (uint8_t *)malloc(b - a > 0 ? b - a : 1);
		if (track.config != NULL) {
			memcpy(track.config, d + a, b - a);
			track.config_size = b - a;
		}
	}
	size_t stts_s, stts_e, stsc_s, stsc_e, stsz_s, stsz_e, co_s, co_e, ss_s, ss_e, ct_s, ct_e;
	int has_stss = roci_box_find(d, stbl_s, stbl_e, "stss", &ss_s, &ss_e);
	int has_ctts = roci_box_find(d, stbl_s, stbl_e, "ctts", &ct_s, &ct_e);
	int wide = 0;
	if (!roci_box_find(d, stbl_s, stbl_e, "stts", &stts_s, &stts_e) || !roci_box_find(d, stbl_s, stbl_e, "stsc", &stsc_s, &stsc_e) ||
	    !roci_box_find(d, stbl_s, stbl_e, "stsz", &stsz_s, &stsz_e)) {
		roci_track_free(&track);
		return 0;
	}
	if (!roci_box_find(d, stbl_s, stbl_e, "stco", &co_s, &co_e)) {
		if (!roci_box_find(d, stbl_s, stbl_e, "co64", &co_s, &co_e)) {
			roci_track_free(&track);
			return 0;
		}
		wide = 1;
	}
	if (stsz_e - stsz_s < 12 || stsc_e - stsc_s < 8 || stts_e - stts_s < 8 || co_e - co_s < 8) {
		roci_track_free(&track);
		return 0;
	}
	uint32_t fixed = roci_u32(d + stsz_s + 4), samples = roci_u32(d + stsz_s + 8);
	uint32_t chunks = roci_u32(d + co_s + 4), runs = roci_u32(d + stsc_s + 4), timings = roci_u32(d + stts_s + 4);
	if (samples == 0 || (fixed == 0 && (uint64_t)samples * 4 > stsz_e - stsz_s - 12) || (uint64_t)runs * 12 > stsc_e - stsc_s - 8 ||
	    (uint64_t)chunks * (wide ? 8 : 4) > co_e - co_s - 8 || (uint64_t)timings * 8 > stts_e - stts_s - 8) {
		roci_track_free(&track);
		return 0;
	}
	// the sizes and places, chunk by chunk
	uint32_t sample = 0;
	uint32_t run = 0;
	double *pts = (double *)calloc(samples, sizeof(double));
	if (pts == NULL) {
		roci_track_free(&track);
		return 0;
	}
	// the times: decode times from stts, shifted by ctts when there is one
	{
		uint32_t i = 0;
		uint64_t dts = 0;
		for (uint32_t e = 0; e < timings && i < samples; e++) {
			uint32_t count = roci_u32(d + stts_s + 8 + e * 8), delta = roci_u32(d + stts_s + 12 + e * 8);
			for (uint32_t k = 0; k < count && i < samples; k++, i++) {
				pts[i] = (double)dts / timescale;
				dts += delta;
			}
		}
		uint32_t last = i ? i - 1 : 0;
		for (; i < samples; i++) { // fewer times than samples: go on at the last step
			pts[i] = pts[last];
		}
		if (has_ctts && ct_e - ct_s >= 8) {
			uint32_t entries = roci_u32(d + ct_s + 4);
			int signed_offsets = d[ct_s] >= 1;
			uint32_t j = 0;
			for (uint32_t e = 0; e < entries && j < samples && 8 + (uint64_t)(e + 1) * 8 <= ct_e - ct_s; e++) {
				uint32_t count = roci_u32(d + ct_s + 8 + e * 8);
				int64_t offset = signed_offsets ? (int32_t)roci_u32(d + ct_s + 12 + e * 8) : (int64_t)roci_u32(d + ct_s + 12 + e * 8);
				for (uint32_t k = 0; k < count && j < samples; k++, j++) {
					pts[j] += (double)offset / timescale;
				}
			}
		}
	}
	int ok = 1;
	for (uint32_t chunk = 0; chunk < chunks && sample < samples && ok; chunk++) {
		while (run + 1 < runs && roci_u32(d + stsc_s + 8 + (run + 1) * 12) <= chunk + 1) {
			run++;
		}
		uint32_t per = roci_u32(d + stsc_s + 12 + run * 12);
		uint64_t at = wide ? roci_be(d + co_s + 8 + (size_t)chunk * 8, 8) : roci_u32(d + co_s + 8 + (size_t)chunk * 4);
		for (uint32_t k = 0; k < per && sample < samples; k++, sample++) {
			uint32_t size = fixed ? fixed : roci_u32(d + stsz_s + 12 + (size_t)sample * 4);
			// a picture is a key one unless the table of them says only some are (set below)
			if (!roci_track_add(&track, at, size, pts[sample], !has_stss)) {
				ok = 0;
				break;
			}
			at += size;
		}
	}
	free(pts);
	if (!ok || track.count == 0) {
		roci_track_free(&track);
		return 0;
	}
	if (has_stss && ss_e - ss_s >= 8) {
		uint32_t entries = roci_u32(d + ss_s + 4);
		for (uint32_t e = 0; e < entries && 8 + (uint64_t)(e + 1) * 4 <= ss_e - ss_s; e++) {
			uint32_t number = roci_u32(d + ss_s + 8 + e * 4);
			if (number >= 1 && number <= track.count) {
				track.samples[number - 1].key = 1;
			}
		}
	}
	*out = track;
	return 1;
}

static int roci_mp4_read(const uint8_t *d, size_t n, roci_track *out) {
	size_t moov_s, moov_e, at;
	if (!roci_box_find(d, 0, n, "moov", &moov_s, &moov_e)) {
		return 0;
	}
	at = moov_s;
	while (at + 8 <= moov_e) {
		size_t trak_s, trak_e;
		if (!roci_box_find(d, at, moov_e, "trak", &trak_s, &trak_e)) {
			break;
		}
		if (roci_mp4_track(d, trak_s, trak_e, out)) {
			return 1;
		}
		at = trak_e;
	}
	return 0;
}

// ---- the movie ----

#define ROCI_AHEAD 8

typedef struct {
	int kind; // 2, so that the functions of roci_movie.h know it from an MPEG movie (whose first field is 0)
	uint8_t *file;
	size_t file_size;
	roci_track track;
	Dav1dContext *av1;
	vpx_codec_ctx_t vpx;
	int vpx_open;
	size_t next;       // the next picture to decode
	int config_fed;    // AV1's configuration has been given to the decoder since it started
	double time;       // where the movie is, in seconds
	int looping;
	uint8_t *pixels;   // the picture shown, width * height * 4 bytes
	uint8_t *ahead[ROCI_AHEAD]; // pictures that are decoded and not yet due, the soonest first (a decoder that reorders gives several at once)
	double ahead_pts[ROCI_AHEAD];
	int nahead;
	int fresh;
#ifdef ROCI_SYSTEM_VIDEO
	VTDecompressionSessionRef vt;
	CMVideoFormatDescriptionRef vt_format;
	int vt_drained;  // the decoder was asked for the pictures it holds back, since the last seek
	int vt_discard;  // pictures that come out are dropped (a seek is flushing the old ones)
#endif
	int width, height;
	double duration;
} roci_web;

// One plane of a decoded picture as a byte at a time, whatever its depth.
static inline int roci_sample_at(const uint8_t *row, int x, int wide, int shift) {
	return wide ? (((const uint16_t *)row)[x] >> shift) : row[x];
}

// Turns a decoded picture (planes of 8 or 16 bits, any of the usual chroma layouts, studio range) into red, green, blue and alpha
// bytes. The matrix is BT.709 for the pictures of 720 lines and more, BT.601 for the rest.
static void roci_convert(uint8_t *dest, int width, int height, const uint8_t *py, ptrdiff_t sy, const uint8_t *pu, const uint8_t *pv,
                         ptrdiff_t suv, int subx, int suby, int bits, int wide) {
	int shift = bits > 8 ? bits - 8 : 0;
	int rv, gu, gv, bu;
	if (height >= 720) {
		rv = 459; gu = 55; gv = 136; bu = 541; // BT.709 x 256, with the range's 1.164 folded in below
	} else {
		rv = 409; gu = 100; gv = 208; bu = 516; // BT.601
	}
	for (int y = 0; y < height; y++) {
		const uint8_t *row = py + (ptrdiff_t)y * sy;
		const uint8_t *urow = pu ? pu + (ptrdiff_t)(y >> suby) * suv : NULL;
		const uint8_t *vrow = pv ? pv + (ptrdiff_t)(y >> suby) * suv : NULL;
		uint8_t *out = dest + (size_t)y * width * 4;
		for (int x = 0; x < width; x++, out += 4) {
			int luma = (roci_sample_at(row, x, wide, shift) - 16) * 298;
			int u = urow ? roci_sample_at(urow, x >> subx, wide, shift) - 128 : 0;
			int v = vrow ? roci_sample_at(vrow, x >> subx, wide, shift) - 128 : 0;
			int r = (luma + rv * v + 128) >> 8;
			int g = (luma - gu * u - gv * v + 128) >> 8;
			int b = (luma + bu * u + 128) >> 8;
			out[0] = (uint8_t)(r < 0 ? 0 : r > 255 ? 255 : r);
			out[1] = (uint8_t)(g < 0 ? 0 : g > 255 ? 255 : g);
			out[2] = (uint8_t)(b < 0 ? 0 : b > 255 ? 255 : b);
			out[3] = 255;
		}
	}
}

// Keeps a decoded picture: as the picture shown when it is due, otherwise as the one ahead.

// Where a picture of this time goes: the one shown when its time has come, else a place in the queue of those that wait.
static uint8_t *roci_web_slot(roci_web *w, double pts) {
	if (pts <= w->time + 1e-9) {
		w->fresh = 1;
		return w->pixels;
	}
	size_t bytes = (size_t)w->width * w->height * 4;
	if (w->nahead == ROCI_AHEAD) { // more are waiting than are kept: the oldest is let go
		uint8_t *oldest = w->ahead[0];
		memmove(w->ahead, w->ahead + 1, sizeof(w->ahead[0]) * (ROCI_AHEAD - 1));
		memmove(w->ahead_pts, w->ahead_pts + 1, sizeof(w->ahead_pts[0]) * (ROCI_AHEAD - 1));
		w->ahead[ROCI_AHEAD - 1] = oldest;
		w->nahead--;
	}
	if (w->ahead[w->nahead] == NULL) {
		w->ahead[w->nahead] = (uint8_t *)malloc(bytes);
		if (w->ahead[w->nahead] == NULL) {
			return NULL;
		}
	}
	w->ahead_pts[w->nahead] = pts;
	return w->ahead[w->nahead++];
}

// One plane of a decoded picture as a byte at a time, whatever its depth.
static void roci_web_store(roci_web *w, double pts, const uint8_t *py, ptrdiff_t sy, const uint8_t *pu, const uint8_t *pv, ptrdiff_t suv,
                           int subx, int suby, int bits, int wide, int width, int height) {
	if (width != w->width || height != w->height) {
		return; // a stream that changes its size is not followed
	}
	uint8_t *to = roci_web_slot(w, pts);
	if (to != NULL) {
		roci_convert(to, width, height, py, sy, pu, pv, suv, subx, suby, bits, wide);
	}
}

static void roci_web_av1_pictures(roci_web *w) {
	Dav1dPicture pic;
	memset(&pic, 0, sizeof(pic));
	while (dav1d_get_picture(w->av1, &pic) == 0) {
		int subx = pic.p.layout != DAV1D_PIXEL_LAYOUT_I444, suby = pic.p.layout == DAV1D_PIXEL_LAYOUT_I420;
		int color = pic.p.layout != DAV1D_PIXEL_LAYOUT_I400;
		roci_web_store(w, (double)pic.m.timestamp / 1e6, (const uint8_t *)pic.data[0], pic.stride[0], color ? (const uint8_t *)pic.data[1] : NULL,
		               color ? (const uint8_t *)pic.data[2] : NULL, pic.stride[1], subx, suby, pic.p.bpc, pic.p.bpc > 8, pic.p.w, pic.p.h);
		dav1d_picture_unref(&pic);
	}
}

#ifdef ROCI_SYSTEM_VIDEO
// A picture VideoToolbox has made: a copy of its pixels as red, green, blue and alpha, put where its time says. The decoder gives pictures in
// the order they are shown (a stream with reordered pictures is asked for that), so the queue of those that wait stays in order.
static void roci_vt_output(void *refcon, void *frame, OSStatus status, VTDecodeInfoFlags flags, CVImageBufferRef image, CMTime pts, CMTime duration) {
	(void)frame;
	(void)flags;
	(void)duration;
	roci_web *w = (roci_web *)refcon;
	if (w->vt_discard || status != noErr || image == NULL || CVPixelBufferGetPixelFormatType(image) != kCVPixelFormatType_32BGRA) {
		return;
	}
	if ((int)CVPixelBufferGetWidth(image) != w->width || (int)CVPixelBufferGetHeight(image) != w->height) {
		return; // a stream that changes its size is not followed
	}
	uint8_t *to = roci_web_slot(w, CMTimeGetSeconds(pts));
	if (to == NULL || CVPixelBufferLockBaseAddress(image, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) {
		return;
	}
	const uint8_t *from = (const uint8_t *)CVPixelBufferGetBaseAddress(image);
	size_t stride = CVPixelBufferGetBytesPerRow(image);
	for (int y = 0; y < w->height; y++) {
		const uint8_t *row = from + (size_t)y * stride;
		uint8_t *out = to + (size_t)y * w->width * 4;
		for (int x = 0; x < w->width; x++) {
			out[x * 4 + 0] = row[x * 4 + 2];
			out[x * 4 + 1] = row[x * 4 + 1];
			out[x * 4 + 2] = row[x * 4 + 0];
			out[x * 4 + 3] = 255;
		}
	}
	CVPixelBufferUnlockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
}

// Starts the system's decoder for the file's picture, from the configuration the container keeps (avcC or hvcC). 0 when there is none or the
// system cannot decode this stream.
static int roci_vt_open(roci_web *w) {
	roci_track *t = &w->track;
	if (t->config == NULL || t->config_size < 7) {
		return 0;
	}
	int hevc = t->codec == ROCI_CODEC_HEVC;
	if (hevc && t->config_size < 23) {
		return 0;
	}
	CFDataRef atom = CFDataCreate(NULL, t->config, (CFIndex)t->config_size);
	CFStringRef name = CFStringCreateWithCString(NULL, hevc ? "hvcC" : "avcC", kCFStringEncodingUTF8);
	CFDictionaryRef atoms = CFDictionaryCreate(NULL, (const void **)&name, (const void **)&atom, 1, &kCFTypeDictionaryKeyCallBacks,
	                                           &kCFTypeDictionaryValueCallBacks);
	const void *ext_key = kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms;
	CFDictionaryRef extensions = CFDictionaryCreate(NULL, &ext_key, (const void **)&atoms, 1, &kCFTypeDictionaryKeyCallBacks,
	                                                &kCFTypeDictionaryValueCallBacks);
	OSStatus status = CMVideoFormatDescriptionCreate(NULL, hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264, t->width, t->height, extensions,
	                                                 &w->vt_format);
	CFRelease(extensions);
	CFRelease(atoms);
	CFRelease(name);
	CFRelease(atom);
	if (status != noErr || w->vt_format == NULL) {
		w->vt_format = NULL;
		return 0;
	}
	int format = kCVPixelFormatType_32BGRA;
	CFNumberRef number = CFNumberCreate(NULL, kCFNumberIntType, &format);
	const void *key = kCVPixelBufferPixelFormatTypeKey;
	CFDictionaryRef wanted = CFDictionaryCreate(NULL, &key, (const void **)&number, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	VTDecompressionOutputCallbackRecord callback = {roci_vt_output, w};
	status = VTDecompressionSessionCreate(NULL, w->vt_format, NULL, wanted, &callback, &w->vt);
	CFRelease(wanted);
	CFRelease(number);
	if (status != noErr) {
		w->vt = NULL;
		return 0;
	}
	return 1;
}

// Gives the decoder the picture whose bytes are `bytes` (units each led by their length, as an MP4 or Matroska file keeps them).
static void roci_vt_feed(roci_web *w, const uint8_t *bytes, size_t size, double pts) {
	CMBlockBufferRef block = NULL;
	if (CMBlockBufferCreateWithMemoryBlock(NULL, NULL, size, NULL, NULL, 0, size, kCMBlockBufferAssureMemoryNowFlag, &block) != noErr || block == NULL) {
		return;
	}
	if (CMBlockBufferReplaceDataBytes(bytes, block, 0, size) != noErr) {
		CFRelease(block);
		return;
	}
	CMSampleTimingInfo timing;
	timing.duration = kCMTimeInvalid;
	timing.presentationTimeStamp = CMTimeMake((int64_t)(pts * 90000 + (pts < 0 ? -0.5 : 0.5)), 90000);
	timing.decodeTimeStamp = kCMTimeInvalid;
	CMSampleBufferRef sample = NULL;
	if (CMSampleBufferCreateReady(NULL, block, w->vt_format, 1, 1, &timing, 1, &size, &sample) == noErr && sample != NULL) {
		VTDecodeInfoFlags info = 0;
		VTDecompressionSessionDecodeFrame(w->vt, sample, kVTDecodeFrame_EnableTemporalProcessing, NULL, &info);
		VTDecompressionSessionWaitForAsynchronousFrames(w->vt);
		CFRelease(sample);
	}
	CFRelease(block);
}
#endif

// Gives the decoder the picture number `i`.
static void roci_web_feed(roci_web *w, size_t i) {
	roci_sample *s = &w->track.samples[i];
	if (s->offset > w->file_size || s->size > w->file_size - s->offset) {
		return; // a picture that is not inside the file
	}
	const uint8_t *bytes = w->file + s->offset;
#ifdef ROCI_SYSTEM_VIDEO
	if (w->track.codec == ROCI_CODEC_H264 || w->track.codec == ROCI_CODEC_HEVC) {
		roci_vt_feed(w, bytes, s->size, s->pts);
		return;
	}
#endif
	if (w->track.codec == ROCI_CODEC_AV1) {
		for (int pass = 0; pass < 2; pass++) {
			const uint8_t *src = bytes;
			size_t size = s->size;
			if (pass == 0) {
				if (w->config_fed || w->track.config == NULL) {
					continue;
				}
				src = w->track.config;
				size = w->track.config_size;
				w->config_fed = 1;
			}
			Dav1dData data;
			memset(&data, 0, sizeof(data));
			uint8_t *buffer = dav1d_data_create(&data, size);
			if (buffer == NULL) {
				return;
			}
			memcpy(buffer, src, size);
			data.m.timestamp = (int64_t)(s->pts * 1e6 + (s->pts < 0 ? -0.5 : 0.5));
			while (data.sz > 0) {
				int r = dav1d_send_data(w->av1, &data);
				if (r < 0 && r != DAV1D_ERR(EAGAIN)) {
					break;
				}
				roci_web_av1_pictures(w);
			}
			dav1d_data_unref(&data);
			roci_web_av1_pictures(w);
		}
		w->config_fed = 1;
		return;
	}
	if (vpx_codec_decode(&w->vpx, bytes, s->size, NULL, 0) != VPX_CODEC_OK) {
		return;
	}
	vpx_codec_iter_t iter = NULL;
	vpx_image_t *img;
	while ((img = vpx_codec_get_frame(&w->vpx, &iter)) != NULL) {
		int wide = (img->fmt & VPX_IMG_FMT_HIGHBITDEPTH) != 0;
		int subx = img->x_chroma_shift, suby = img->y_chroma_shift;
		roci_web_store(w, s->pts, img->planes[0], img->stride[0], img->planes[1], img->planes[2], img->stride[1], subx, suby, (int)img->bit_depth, wide,
		               (int)img->d_w, (int)img->d_h);
	}
}

// Decodes what is due: a picture ahead that the time has reached becomes the one shown, and pictures
// are decoded until one is ahead of the time or there are no more.
static void roci_web_pump(roci_web *w) {
	for (;;) {
		if (w->nahead > 0) {
			if (w->ahead_pts[0] > w->time + 1e-9) {
				return;
			}
			uint8_t *t = w->pixels;
			w->pixels = w->ahead[0];
			memmove(w->ahead, w->ahead + 1, sizeof(w->ahead[0]) * (ROCI_AHEAD - 1));
			memmove(w->ahead_pts, w->ahead_pts + 1, sizeof(w->ahead_pts[0]) * (ROCI_AHEAD - 1));
			w->ahead[ROCI_AHEAD - 1] = t;
			w->nahead--;
			w->fresh = 1;
			continue;
		}
		if (w->next >= w->track.count) {
#ifdef ROCI_SYSTEM_VIDEO
			if (w->vt != NULL && !w->vt_drained) { // the last pictures are still inside the decoder
				w->vt_drained = 1;
				VTDecompressionSessionFinishDelayedFrames(w->vt);
				VTDecompressionSessionWaitForAsynchronousFrames(w->vt);
				continue;
			}
#endif
			return;
		}
		roci_web_feed(w, w->next++);
	}
}

static void roci_web_flush(roci_web *w) {
	if (w->av1 != NULL) {
		dav1d_flush(w->av1);
	}
	w->nahead = 0;
	w->config_fed = 0;
#ifdef ROCI_SYSTEM_VIDEO
	if (w->vt != NULL) { // what the decoder still holds is of the old place
		w->vt_discard = 1;
		VTDecompressionSessionFinishDelayedFrames(w->vt);
		VTDecompressionSessionWaitForAsynchronousFrames(w->vt);
		w->vt_discard = 0;
		w->vt_drained = 0;
	}
#endif
}

static int roci_web_ended(roci_web *w) {
	return w->next >= w->track.count && w->nahead == 0 && w->time >= w->duration;
}

static int roci_web_seek(roci_web *w, double time) {
	if (time < 0 || time > w->duration) {
		return 0;
	}
	size_t key = 0;
	for (size_t i = 0; i < w->track.count; i++) {
		if (w->track.samples[i].key && w->track.samples[i].pts <= time + 1e-9) {
			key = i;
		}
	}
	roci_web_flush(w);
	w->next = key;
	w->time = time;
	roci_web_pump(w);
	return 1;
}

static void roci_web_advance(roci_web *w, double seconds) {
	w->time += seconds;
	roci_web_pump(w);
	if (w->looping && roci_web_ended(w)) {
		double left = w->time - w->duration;
		roci_web_seek(w, 0);
		if (left > 0 && left < w->duration) {
			w->time = left;
			roci_web_pump(w);
		}
	}
}

static void roci_web_close(roci_web *w) {
	if (w == NULL) {
		return;
	}
	if (w->av1 != NULL) {
		dav1d_close(&w->av1);
	}
	if (w->vpx_open) {
		vpx_codec_destroy(&w->vpx);
	}
#ifdef ROCI_SYSTEM_VIDEO
	if (w->vt != NULL) {
		VTDecompressionSessionInvalidate(w->vt);
		CFRelease(w->vt);
	}
	if (w->vt_format != NULL) {
		CFRelease(w->vt_format);
	}
#endif
	roci_track_free(&w->track);
	free(w->file);
	free(w->pixels);
	for (int i = 0; i < ROCI_AHEAD; i++) {
		free(w->ahead[i]);
	}
	free(w);
}

// Opens a WebM or MP4 file with a VP8, VP9 or AV1 picture, copying the bytes. NULL when it is neither or
// holds a picture of another kind (H.264 and HEVC only where the system decodes them). The first picture is made at once.
static roci_web *roci_web_open(const void *data, size_t size, int *width, int *height, double *duration, double *rate) {
	const uint8_t *d = (const uint8_t *)data;
	if (size < 12) {
		return NULL;
	}
	roci_web *w = (roci_web *)calloc(1, sizeof(roci_web));
	if (w == NULL) {
		return NULL;
	}
	w->kind = 2;
	w->file = (uint8_t *)malloc(size);
	if (w->file == NULL) {
		free(w);
		return NULL;
	}
	memcpy(w->file, data, size);
	w->file_size = size;
	int read = 0;
	if (d[0] == 0x1A && d[1] == 0x45 && d[2] == 0xDF && d[3] == 0xA3) {
		read = roci_webm_read(w->file, size, &w->track);
	} else if (memcmp(d + 4, "ftyp", 4) == 0) {
		read = roci_mp4_read(w->file, size, &w->track);
	}
	if (!read || w->track.width <= 0 || w->track.height <= 0 || w->track.width > 16384 || w->track.height > 16384) {
		roci_web_close(w);
		return NULL;
	}
	// start at zero, and end where the last picture's turn is over
	double first = w->track.samples[0].pts, last = first;
	for (size_t i = 0; i < w->track.count; i++) {
		first = w->track.samples[i].pts < first ? w->track.samples[i].pts : first;
		last = w->track.samples[i].pts > last ? w->track.samples[i].pts : last;
	}
	for (size_t i = 0; i < w->track.count; i++) {
		w->track.samples[i].pts -= first;
	}
	double step = w->track.count > 1 ? (last - first) / (double)(w->track.count - 1) : 1.0 / 25;
	w->duration = last - first + step;
	w->track.duration = w->duration;
	w->width = w->track.width;
	w->height = w->track.height;
	w->pixels = (uint8_t *)calloc((size_t)w->width * w->height, 4);
	if (w->pixels == NULL) {
		roci_web_close(w);
		return NULL;
	}
	if (w->track.codec == ROCI_CODEC_H264 || w->track.codec == ROCI_CODEC_HEVC) {
#ifdef ROCI_SYSTEM_VIDEO
		if (!roci_vt_open(w)) {
			roci_web_close(w);
			return NULL;
		}
#else
		roci_web_close(w);
		return NULL;
#endif
	} else if (w->track.codec == ROCI_CODEC_AV1) {
		Dav1dSettings settings;
		dav1d_default_settings(&settings);
		settings.n_threads = 1;
		settings.max_frame_delay = 1;
		settings.logger.callback = NULL;
		if (dav1d_open(&w->av1, &settings) < 0) {
			w->av1 = NULL;
			roci_web_close(w);
			return NULL;
		}
	} else {
		vpx_codec_dec_cfg_t cfg;
		memset(&cfg, 0, sizeof(cfg));
		cfg.threads = 1;
		vpx_codec_iface_t *iface = w->track.codec == ROCI_CODEC_VP9 ? vpx_codec_vp9_dx() : vpx_codec_vp8_dx();
		if (vpx_codec_dec_init(&w->vpx, iface, &cfg, 0) != VPX_CODEC_OK) {
			roci_web_close(w);
			return NULL;
		}
		w->vpx_open = 1;
	}
	roci_web_pump(w);
	if (!w->fresh) { // nothing could be decoded: not a movie this reads
		roci_web_close(w);
		return NULL;
	}
	*width = w->width;
	*height = w->height;
	*duration = w->duration;
	*rate = (double)w->track.count / w->duration;
	return w;
}
#endif
