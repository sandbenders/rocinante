// SPDX-License-Identifier: 0BSD
//
// Recording to a movie: the finished pictures of a window go in as red, green, blue and alpha bytes, are
// turned to the planes a video holds (studio range, BT.709 from 720 lines up and BT.601 below, the matrix
// roci_video.h reads them with), coded as VP9 by libvpx (BSD-3-Clause, the encoder half of the library
// the decoder is) and written into a WebM file by a muxer of our own: the header, a seek head, the
// segment's information and track, one cluster for each key picture, and the cues that let a player
// seek. The sizes of the elements that are not known until later are written as eight bytes and patched
// when the file is closed, so a file that was being written when the program stopped is cut short and not
// broken in the middle of an element. Compiled in with roci_video.h, when the build says ROCI_VIDEO.
// Nothing here waits for anything but the encoder, and a frame is coded before the call returns, so a
// recording's size on disk follows the pictures one for one (no frames are held back).
#ifdef ROCI_VIDEO
#include <stdio.h>
#include <vpx/vp8cx.h>
#include <vpx/vpx_encoder.h>

typedef struct {
	FILE *file;
	vpx_codec_ctx_t codec;
	vpx_image_t image;
	int width, height, fps;
	int64_t frames;        // pictures given
	int64_t last_ms;       // the time of the last picture written, in milliseconds
	int failed;            // a write or the encoder failed
	char *path;
	// the muxer
	int64_t segment_data;  // where the segment's contents begin
	int64_t segment_size_at;
	int64_t cues_seek_at;  // where the seek head's position of the cues is
	int64_t duration_at;
	int64_t cluster_at;    // where the open cluster's size is, or -1
	int64_t cluster_ms;    // its timecode
	struct roci_cue {
		int64_t ms, position;
	} *cues;
	size_t cue_count, cue_capacity;
} roci_recorder;

static int64_t roci_rec_tell(FILE *f) {
#ifdef _WIN32
	return _ftelli64(f);
#else
	return (int64_t)ftello(f);
#endif
}

static int roci_rec_seek(FILE *f, int64_t at) {
#ifdef _WIN32
	return _fseeki64(f, at, SEEK_SET);
#else
	return fseeko(f, (off_t)at, SEEK_SET);
#endif
}

static void roci_rec_bytes(roci_recorder *r, const void *data, size_t size) {
	if (!r->failed && fwrite(data, 1, size, r->file) != size) {
		r->failed = 1;
	}
}

// An element's id, as the bytes it is written in (the length is in the id's top bits).
static void roci_rec_id(roci_recorder *r, uint32_t id) {
	uint8_t bytes[4];
	int n = id > 0xffffff ? 4 : id > 0xffff ? 3 : id > 0xff ? 2 : 1;
	for (int i = 0; i < n; i++) {
		bytes[i] = (uint8_t)(id >> (8 * (n - 1 - i)));
	}
	roci_rec_bytes(r, bytes, (size_t)n);
}

// A size in eight bytes, so it can be written over later.
static void roci_rec_size8(roci_recorder *r, uint64_t size) {
	uint8_t bytes[8];
	bytes[0] = 0x01;
	for (int i = 1; i < 8; i++) {
		bytes[i] = (uint8_t)(size >> (8 * (7 - i)));
	}
	roci_rec_bytes(r, bytes, 8);
}

// A size in as few bytes as it takes.
static void roci_rec_size(roci_recorder *r, uint64_t size) {
	uint8_t bytes[8];
	int n = 1;
	while (n < 8 && size >= ((uint64_t)1 << (7 * n)) - 1) {
		n++;
	}
	uint64_t marked = size | ((uint64_t)1 << (7 * n));
	for (int i = 0; i < n; i++) {
		bytes[i] = (uint8_t)(marked >> (8 * (n - 1 - i)));
	}
	roci_rec_bytes(r, bytes, (size_t)n);
}

static void roci_rec_uint(roci_recorder *r, uint32_t id, uint64_t value) {
	int n = 1;
	while (n < 8 && (value >> (8 * n)) != 0) {
		n++;
	}
	roci_rec_id(r, id);
	roci_rec_size(r, (uint64_t)n);
	uint8_t bytes[8];
	for (int i = 0; i < n; i++) {
		bytes[i] = (uint8_t)(value >> (8 * (n - 1 - i)));
	}
	roci_rec_bytes(r, bytes, (size_t)n);
}

// An unsigned number that always takes eight bytes, for one that is written over.
static void roci_rec_uint8(roci_recorder *r, uint32_t id, uint64_t value) {
	roci_rec_id(r, id);
	roci_rec_size(r, 8);
	uint8_t bytes[8];
	for (int i = 0; i < 8; i++) {
		bytes[i] = (uint8_t)(value >> (8 * (7 - i)));
	}
	roci_rec_bytes(r, bytes, 8);
}

static void roci_rec_string(roci_recorder *r, uint32_t id, const char *text) {
	roci_rec_id(r, id);
	roci_rec_size(r, strlen(text));
	roci_rec_bytes(r, text, strlen(text));
}

static void roci_rec_float64(roci_recorder *r, uint32_t id, double value) {
	uint64_t bits;
	memcpy(&bits, &value, 8);
	roci_rec_id(r, id);
	roci_rec_size(r, 8);
	uint8_t bytes[8];
	for (int i = 0; i < 8; i++) {
		bytes[i] = (uint8_t)(bits >> (8 * (7 - i)));
	}
	roci_rec_bytes(r, bytes, 8);
}

// Starts an element that holds others; gives where its size is, for roci_rec_end.
static int64_t roci_rec_begin(roci_recorder *r, uint32_t id) {
	roci_rec_id(r, id);
	int64_t at = roci_rec_tell(r->file);
	roci_rec_size8(r, 0);
	return at;
}

// Writes the size an element came to over the place roci_rec_begin left for it.
static void roci_rec_end(roci_recorder *r, int64_t size_at) {
	if (r->failed) {
		return;
	}
	int64_t here = roci_rec_tell(r->file);
	if (roci_rec_seek(r->file, size_at) != 0) {
		r->failed = 1;
		return;
	}
	roci_rec_size8(r, (uint64_t)(here - size_at - 8));
	if (roci_rec_seek(r->file, here) != 0) {
		r->failed = 1;
	}
}

// Writes eight bytes over `at` and goes back to the end.
static void roci_rec_patch8(roci_recorder *r, int64_t at, uint64_t value) {
	if (r->failed) {
		return;
	}
	int64_t here = roci_rec_tell(r->file);
	uint8_t bytes[8];
	for (int i = 0; i < 8; i++) {
		bytes[i] = (uint8_t)(value >> (8 * (7 - i)));
	}
	if (roci_rec_seek(r->file, at) != 0) {
		r->failed = 1;
		return;
	}
	roci_rec_bytes(r, bytes, 8);
	if (roci_rec_seek(r->file, here) != 0) {
		r->failed = 1;
	}
}

static void roci_rec_close_cluster(roci_recorder *r) {
	if (r->cluster_at >= 0) {
		roci_rec_end(r, r->cluster_at);
		r->cluster_at = -1;
	}
}

// Writes one coded picture as a block, in a cluster of its own when it is a key picture or the cluster is old.
static void roci_rec_block(roci_recorder *r, int64_t ms, int key, const uint8_t *data, size_t size) {
	if (r->cluster_at >= 0 && (key || ms - r->cluster_ms > 30000)) {
		roci_rec_close_cluster(r);
	}
	if (r->cluster_at < 0) {
		int64_t start = roci_rec_tell(r->file);
		r->cluster_at = roci_rec_begin(r, 0x1F43B675);
		r->cluster_ms = ms;
		roci_rec_uint(r, 0xE7, (uint64_t)ms);
		if (key) {
			if (r->cue_count == r->cue_capacity) {
				size_t capacity = r->cue_capacity ? r->cue_capacity * 2 : 64;
				struct roci_cue *grown = (struct roci_cue *)realloc(r->cues, capacity * sizeof(struct roci_cue));
				if (grown == NULL) {
					r->failed = 1;
					return;
				}
				r->cues = grown;
				r->cue_capacity = capacity;
			}
			r->cues[r->cue_count++] = (struct roci_cue){ms, start - r->segment_data};
		}
	}
	uint8_t head[4] = {0x81, (uint8_t)((ms - r->cluster_ms) >> 8), (uint8_t)(ms - r->cluster_ms), (uint8_t)(key ? 0x80 : 0)};
	roci_rec_id(r, 0xA3);
	roci_rec_size(r, size + 4);
	roci_rec_bytes(r, head, 4);
	roci_rec_bytes(r, data, size);
	r->last_ms = ms;
}

// Takes what the encoder has made, a packet at a time, and writes it.
static void roci_rec_drain(roci_recorder *r) {
	vpx_codec_iter_t iter = NULL;
	const vpx_codec_cx_pkt_t *packet;
	while ((packet = vpx_codec_get_cx_data(&r->codec, &iter)) != NULL) {
		if (packet->kind != VPX_CODEC_CX_FRAME_PKT) {
			continue;
		}
		int64_t ms = (packet->data.frame.pts * 1000 + r->fps / 2) / r->fps;
		roci_rec_block(r, ms, (packet->data.frame.flags & VPX_FRAME_IS_KEY) != 0, (const uint8_t *)packet->data.frame.buf,
		               packet->data.frame.sz);
	}
}

// Turns red, green, blue and alpha bytes into the three planes of the image the encoder takes.
static void roci_rec_planes(roci_recorder *r, const uint8_t *rgba) {
	int w = r->width, h = r->height;
	int wide = h >= 720;
	for (int y = 0; y < h; y++) {
		uint8_t *luma = r->image.planes[0] + (size_t)y * r->image.stride[0];
		const uint8_t *in = rgba + (size_t)y * w * 4;
		for (int x = 0; x < w; x++, in += 4) {
			int v = wide ? 47 * in[0] + 157 * in[1] + 16 * in[2] : 66 * in[0] + 129 * in[1] + 25 * in[2];
			luma[x] = (uint8_t)(16 + ((v + 128) >> 8));
		}
	}
	int cw = (w + 1) / 2, ch = (h + 1) / 2;
	for (int y = 0; y < ch; y++) {
		uint8_t *u = r->image.planes[1] + (size_t)y * r->image.stride[1];
		uint8_t *v = r->image.planes[2] + (size_t)y * r->image.stride[2];
		int y0 = y * 2, y1 = y * 2 + 1 < h ? y * 2 + 1 : y0;
		for (int x = 0; x < cw; x++) {
			int x0 = x * 2, x1 = x * 2 + 1 < w ? x * 2 + 1 : x0;
			const uint8_t *a = rgba + ((size_t)y0 * w + x0) * 4;
			const uint8_t *b = rgba + ((size_t)y0 * w + x1) * 4;
			const uint8_t *c = rgba + ((size_t)y1 * w + x0) * 4;
			const uint8_t *d = rgba + ((size_t)y1 * w + x1) * 4;
			int red = (a[0] + b[0] + c[0] + d[0] + 2) >> 2;
			int green = (a[1] + b[1] + c[1] + d[1] + 2) >> 2;
			int blue = (a[2] + b[2] + c[2] + d[2] + 2) >> 2;
			int cb = wide ? -26 * red - 87 * green + 112 * blue : -38 * red - 74 * green + 112 * blue;
			int cr = wide ? 112 * red - 102 * green - 10 * blue : 112 * red - 94 * green - 18 * blue;
			int cbv = 128 + ((cb + 128) >> 8), crv = 128 + ((cr + 128) >> 8);
			u[x] = (uint8_t)(cbv < 0 ? 0 : cbv > 255 ? 255 : cbv);
			v[x] = (uint8_t)(crv < 0 ? 0 : crv > 255 ? 255 : crv);
		}
	}
}

static void roci_rec_free(roci_recorder *r) {
	vpx_img_free(&r->image);
	vpx_codec_destroy(&r->codec);
	if (r->file != NULL) {
		fclose(r->file);
	}
	free(r->cues);
	free(r->path);
	free(r);
}

// Opens `path` for a movie of `width` by `height` pixels at `fps` pictures a second. `quality` is 0 to 63, the quantizer the
// encoder holds every picture to (lower is finer and bigger). Gives nil when the file or the encoder cannot be made.
void *roci_record_open(const char *path, int width, int height, int fps, int quality) {
	if (width < 1 || height < 1 || width > 16384 || height > 16384 || fps < 1 || fps > 1000) {
		return NULL;
	}
	roci_recorder *r = (roci_recorder *)calloc(1, sizeof(roci_recorder));
	if (r == NULL) {
		return NULL;
	}
	r->width = width;
	r->height = height;
	r->fps = fps;
	r->cluster_at = -1;
	r->path = (char *)malloc(strlen(path) + 1);
	if (r->path == NULL) {
		free(r);
		return NULL;
	}
	strcpy(r->path, path);
	vpx_codec_enc_cfg_t cfg;
	if (vpx_codec_enc_config_default(vpx_codec_vp9_cx(), &cfg, 0) != VPX_CODEC_OK) {
		free(r->path);
		free(r);
		return NULL;
	}
	cfg.g_w = (unsigned)width;
	cfg.g_h = (unsigned)height;
	cfg.g_timebase.num = 1;
	cfg.g_timebase.den = fps;
	cfg.g_lag_in_frames = 0; // a picture comes out as it goes in
	cfg.g_error_resilient = 0;
	cfg.g_threads = 4;
	cfg.rc_end_usage = VPX_Q;
	cfg.rc_min_quantizer = 0;
	cfg.rc_max_quantizer = 63;
	cfg.kf_min_dist = 0;
	cfg.kf_max_dist = (unsigned)(fps * 2);
	if (vpx_codec_enc_init(&r->codec, vpx_codec_vp9_cx(), &cfg, 0) != VPX_CODEC_OK) {
		free(r->path);
		free(r);
		return NULL;
	}
	vpx_codec_control(&r->codec, VP8E_SET_CPUUSED, 7);
	vpx_codec_control(&r->codec, VP8E_SET_CQ_LEVEL, quality < 0 ? 0 : quality > 63 ? 63 : quality);
	vpx_codec_control(&r->codec, VP9E_SET_ROW_MT, 1);
	vpx_codec_control(&r->codec, VP9E_SET_TILE_COLUMNS, width >= 1280 ? 2 : width >= 640 ? 1 : 0);
	vpx_codec_control(&r->codec, VP9E_SET_COLOR_SPACE, height >= 720 ? 2 : 3);
	vpx_codec_control(&r->codec, VP9E_SET_COLOR_RANGE, 0);
	if (vpx_img_alloc(&r->image, VPX_IMG_FMT_I420, (unsigned)width, (unsigned)height, 16) == NULL) {
		vpx_codec_destroy(&r->codec);
		free(r->path);
		free(r);
		return NULL;
	}
	r->file = fopen(path, "wb");
	if (r->file == NULL) {
		roci_rec_free(r);
		return NULL;
	}
	// the EBML header
	int64_t header = roci_rec_begin(r, 0x1A45DFA3);
	roci_rec_uint(r, 0x4286, 1);
	roci_rec_uint(r, 0x42F7, 1);
	roci_rec_uint(r, 0x42F2, 4);
	roci_rec_uint(r, 0x42F3, 8);
	roci_rec_string(r, 0x4282, "webm");
	roci_rec_uint(r, 0x4287, 4);
	roci_rec_uint(r, 0x4285, 2);
	roci_rec_end(r, header);
	// the segment: a seek head whose positions are written over once the information and the tracks are in place, then those two
	r->segment_size_at = roci_rec_begin(r, 0x18538067);
	r->segment_data = roci_rec_tell(r->file);
	int64_t seek_head_at = roci_rec_tell(r->file);
	int64_t head = roci_rec_begin(r, 0x114D9B74);
	uint32_t ids[3] = {0x1549A966, 0x1654AE6B, 0x1C53BB6B};
	for (int i = 0; i < 3; i++) {
		int64_t seek = roci_rec_begin(r, 0x4DBB);
		roci_rec_id(r, 0x53AB);
		roci_rec_size(r, 4);
		uint8_t id[4] = {(uint8_t)(ids[i] >> 24), (uint8_t)(ids[i] >> 16), (uint8_t)(ids[i] >> 8), (uint8_t)ids[i]};
		roci_rec_bytes(r, id, 4);
		roci_rec_uint8(r, 0x53AC, 0);
		roci_rec_end(r, seek);
	}
	roci_rec_end(r, head);
	int64_t info_position = roci_rec_tell(r->file) - r->segment_data;
	int64_t info = roci_rec_begin(r, 0x1549A966);
	roci_rec_uint(r, 0x2AD7B1, 1000000);
	roci_rec_string(r, 0x4D80, "rocinante");
	roci_rec_string(r, 0x5741, "rocinante");
	roci_rec_id(r, 0x4489);
	roci_rec_size(r, 8);
	r->duration_at = roci_rec_tell(r->file);
	uint8_t zero[8] = {0};
	roci_rec_bytes(r, zero, 8);
	roci_rec_end(r, info);
	int64_t tracks_position = roci_rec_tell(r->file) - r->segment_data;
	int64_t tracks = roci_rec_begin(r, 0x1654AE6B);
	int64_t entry = roci_rec_begin(r, 0xAE);
	roci_rec_uint(r, 0xD7, 1);
	roci_rec_uint(r, 0x73C5, 1);
	roci_rec_uint(r, 0x83, 1);
	roci_rec_uint(r, 0x9C, 0);
	roci_rec_string(r, 0x86, "V_VP9");
	roci_rec_uint(r, 0x23E383, (uint64_t)(1000000000 / fps));
	int64_t video = roci_rec_begin(r, 0xE0);
	roci_rec_uint(r, 0xB0, (uint64_t)width);
	roci_rec_uint(r, 0xBA, (uint64_t)height);
	int64_t colour = roci_rec_begin(r, 0x55B0);
	roci_rec_uint(r, 0x55B1, height >= 720 ? 1 : 6);
	roci_rec_uint(r, 0x55B9, 1);
	roci_rec_uint(r, 0x55BA, height >= 720 ? 1 : 6);
	roci_rec_uint(r, 0x55BB, height >= 720 ? 1 : 6);
	roci_rec_end(r, colour);
	roci_rec_end(r, video);
	roci_rec_end(r, entry);
	roci_rec_end(r, tracks);
	// each Seek is: id (2) + size (8) + [SeekID: id (2) + size (1) + 4 bytes] + [SeekPosition: id (2) + size (1) + 8 bytes], 28 bytes
	// after the head's id (4) and size (8), and the position is its last 8 bytes
	roci_rec_patch8(r, seek_head_at + 12 + 28 * 0 + 28 - 8, (uint64_t)info_position);
	roci_rec_patch8(r, seek_head_at + 12 + 28 * 1 + 28 - 8, (uint64_t)tracks_position);
	r->cues_seek_at = seek_head_at + 12 + 28 * 2 + 28 - 8;
	if (r->failed) {
		roci_rec_free(r);
		return NULL;
	}
	return r;
}

// Gives the recorder one picture of `width * height * 4` bytes. 1 when it was taken.
int roci_record_frame(void *recorder, const uint8_t *rgba) {
	roci_recorder *r = (roci_recorder *)recorder;
	if (r == NULL || r->failed) {
		return 0;
	}
	roci_rec_planes(r, rgba);
	if (vpx_codec_encode(&r->codec, &r->image, r->frames, 1, 0, VPX_DL_REALTIME) != VPX_CODEC_OK) {
		r->failed = 1;
		return 0;
	}
	r->frames++;
	roci_rec_drain(r);
	return r->failed ? 0 : 1;
}

// Ends the movie: what the encoder holds is written, the cues and the sizes are put in and the file is closed. Gives the
// number of pictures in it when it is whole and 0 when it is not (the file is taken away when it has none).
int64_t roci_record_close(void *recorder) {
	roci_recorder *r = (roci_recorder *)recorder;
	if (r == NULL) {
		return 0;
	}
	int64_t frames = r->frames;
	if (!r->failed && frames > 0) {
		if (vpx_codec_encode(&r->codec, NULL, -1, 1, 0, VPX_DL_REALTIME) == VPX_CODEC_OK) {
			roci_rec_drain(r);
		}
		roci_rec_close_cluster(r);
		int64_t cues_at = roci_rec_tell(r->file);
		int64_t cues = roci_rec_begin(r, 0x1C53BB6B);
		for (size_t i = 0; i < r->cue_count; i++) {
			int64_t point = roci_rec_begin(r, 0xBB);
			roci_rec_uint(r, 0xB3, (uint64_t)r->cues[i].ms);
			int64_t positions = roci_rec_begin(r, 0xB7);
			roci_rec_uint(r, 0xF7, 1);
			roci_rec_uint(r, 0xF1, (uint64_t)r->cues[i].position);
			roci_rec_end(r, positions);
			roci_rec_end(r, point);
		}
		roci_rec_end(r, cues);
		roci_rec_patch8(r, r->cues_seek_at, (uint64_t)(cues_at - r->segment_data));
		roci_rec_end(r, r->segment_size_at);
		// the length, in milliseconds as a float: the time of the last picture and one picture more
		double duration = (double)r->last_ms + 1000.0 / r->fps;
		uint64_t bits;
		memcpy(&bits, &duration, 8);
		roci_rec_patch8(r, r->duration_at, bits);
	}
	int whole = !r->failed && frames > 0;
	if (r->file != NULL && fclose(r->file) != 0) {
		whole = 0;
	}
	r->file = NULL;
	if (frames == 0) {
		remove(r->path);
	}
	roci_rec_free(r);
	return whole ? frames : 0;
}

#else
// without the encoder a recording cannot be made: the callers ask roci_video_available first
void *roci_record_open(const char *path, int width, int height, int fps, int quality) {
	(void)path; (void)width; (void)height; (void)fps; (void)quality;
	return NULL;
}
int roci_record_frame(void *recorder, const uint8_t *rgba) {
	(void)recorder; (void)rgba;
	return 0;
}
int64_t roci_record_close(void *recorder) {
	(void)recorder;
	return 0;
}
#endif
