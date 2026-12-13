// SPDX-License-Identifier: 0BSD
//
// The sound of a WebM or Matroska movie (`.webm`, `.mkv`) whose audio track is Opus, as a decoding backend for miniaudio
// (included by roci_sound.c after roci_opus.h, whose decoder it uses). The file is read whole, the container is walked as one
// flat run of elements (as roci_video.h walks it for the picture, which also copes with sizes left unknown), and the blocks of
// the first Opus audio track are listed as packets beside the track's OpusHead (its CodecPrivate); roci_opus_start does the
// rest, so seeking, the pre-skip and surround layouts are the Ogg Opus decoder's. A file with no Opus track (no sound, Vorbis,
// AAC) is refused at once, so the next decoder gets its turn. A block that holds several packets (lacing) is left out: no
// encoder in use writes Opus that way.

#define ROCI_EBML_MAGIC 0x1A45DFA3u

static int roci_wa_id(const unsigned char *d, size_t n, size_t *at, unsigned *id) {
	if (*at >= n) {
		return 0;
	}
	int len = 1;
	unsigned char first = d[*at];
	while (len <= 4 && !(first & (0x80 >> (len - 1)))) {
		len++;
	}
	if (len > 4 || *at + (size_t)len > n) {
		return 0;
	}
	unsigned v = 0;
	for (int i = 0; i < len; i++) {
		v = (v << 8) | d[*at + i];
	}
	*at += (size_t)len;
	*id = v;
	return 1;
}

// A size, or a number of bytes of a block's track number: 1 to 8 bytes with the length in the first. An unknown size is all ones.
static int roci_wa_size(const unsigned char *d, size_t n, size_t *at, unsigned long long *size) {
	if (*at >= n) {
		return 0;
	}
	int len = 1;
	unsigned char first = d[*at];
	while (len <= 8 && !(first & (0x80 >> (len - 1)))) {
		len++;
	}
	if (len > 8 || *at + (size_t)len > n) {
		return 0;
	}
	unsigned long long v = first & (0xff >> len);
	int ones = (v == (unsigned long long)(0xff >> len));
	for (int i = 1; i < len; i++) {
		v = (v << 8) | d[*at + i];
		ones = ones && d[*at + i] == 0xff;
	}
	*at += (size_t)len;
	*size = ones ? ~0ULL : v;
	return 1;
}

static unsigned long long roci_wa_number(const unsigned char *p, size_t n) {
	unsigned long long v = 0;
	for (size_t i = 0; i < n && i < 8; i++) {
		v = (v << 8) | p[i];
	}
	return v;
}

// Walks `file`, giving the OpusHead of the first Opus audio track in `header` (a copy, in `a->data` after the packets) and
// the packets of that track in `a`. False when there is no such track or no packet.
static int roci_wa_parse(roci_opus *a, const unsigned char *file, size_t size, unsigned char **header, size_t *header_size,
	const ma_allocation_callbacks *allocation) {
	size_t capacity = 256;
	a->packets = (roci_opus_packet *)ma_malloc(capacity * sizeof(roci_opus_packet), allocation);
	a->data = (unsigned char *)ma_malloc(size > 0 ? size : 1, allocation);
	if (a->packets == NULL || a->data == NULL) {
		return 0;
	}
	size_t used = 0;
	size_t at = 0;
	unsigned id;
	unsigned long long length;
	unsigned long long track_number = 0, track_type = 0, wanted = 0;
	int track_opus = 0;
	const unsigned char *track_private = NULL;
	size_t track_private_size = 0;
	const unsigned char *head = NULL;
	size_t head_size = 0;
	while (roci_wa_id(file, size, &at, &id) && roci_wa_size(file, size, &at, &length)) {
		switch (id) {
		// containers, entered rather than skipped; the end of a track entry is where the next element is not part of it
		case 0x18538067: // Segment
		case 0x1F43B675: // Cluster
		case 0xAE:       // TrackEntry
			if (wanted == 0 && track_type == 2 && track_opus && track_number != 0) {
				wanted = track_number;
				head = track_private;
				head_size = track_private_size;
			}
			track_number = track_type = 0;
			track_opus = 0;
			track_private = NULL;
			track_private_size = 0;
			continue;
		case 0x1654AE6B: // Tracks
		case 0xA0:       // BlockGroup
		case 0xE1:       // Audio
			continue;
		default:
			break;
		}
		if (length == ~0ULL || length > size - at) {
			break;
		}
		const unsigned char *p = file + at;
		switch (id) {
		case 0xD7:
			track_number = roci_wa_number(p, (size_t)length);
			break;
		case 0x83:
			track_type = roci_wa_number(p, (size_t)length);
			break;
		case 0x86:
			track_opus = length == 6 && memcmp(p, "A_OPUS", 6) == 0;
			break;
		case 0x63A2:
			track_private = p;
			track_private_size = (size_t)length;
			break;
		case 0xA3: // SimpleBlock
		case 0xA1: { // Block
			size_t q = 0;
			unsigned long long number;
			if (wanted == 0 || !roci_wa_size(p, (size_t)length, &q, &number) || number != wanted || q + 3 > length) {
				break;
			}
			unsigned char flags = p[q + 2];
			q += 3;
			if (flags & 0x06) {
				break; // laced
			}
			if (a->packet_count == capacity) {
				capacity *= 2;
				roci_opus_packet *bigger = (roci_opus_packet *)ma_realloc(a->packets, capacity * sizeof(roci_opus_packet), allocation);
				if (bigger == NULL) {
					return 0;
				}
				a->packets = bigger;
			}
			size_t bytes = (size_t)length - q;
			memcpy(a->data + used, p + q, bytes);
			roci_opus_packet *packet = &a->packets[a->packet_count++];
			packet->offset = (ma_uint32)used;
			packet->size = (ma_uint32)bytes;
			used += bytes;
			break;
		}
		default:
			break;
		}
		at += (size_t)length;
	}
	if (head == NULL || a->packet_count == 0 || used + head_size > size) {
		return 0;
	}
	// the header goes after the packets, in the space the file's own size left over
	memcpy(a->data + used, head, head_size);
	*header = a->data + used;
	*header_size = head_size;
	return 1;
}

static ma_result roci_web_audio_init(void *user_data, ma_read_proc on_read, ma_seek_proc on_seek, ma_tell_proc on_tell, void *source_user,
	const ma_decoding_backend_config *config, const ma_allocation_callbacks *allocation, ma_data_source **out) {
	(void)user_data;
	(void)on_seek;
	(void)on_tell;
	(void)config;
	unsigned char magic[4];
	size_t got = 0;
	if (on_read(source_user, magic, sizeof(magic), &got) != MA_SUCCESS || got != sizeof(magic) ||
		roci_wa_number(magic, 4) != ROCI_EBML_MAGIC) {
		return MA_INVALID_FILE;
	}
	if (on_seek(source_user, 0, ma_seek_origin_start) != MA_SUCCESS) {
		return MA_BAD_SEEK;
	}
	size_t size = 0;
	unsigned char *file = roci_opus_slurp(on_read, source_user, &size, allocation);
	if (file == NULL) {
		return MA_OUT_OF_MEMORY;
	}
	roci_opus *a = (roci_opus *)ma_calloc(sizeof(roci_opus), allocation);
	if (a == NULL) {
		ma_free(file, allocation);
		return MA_OUT_OF_MEMORY;
	}
	unsigned char *header = NULL;
	size_t header_size = 0;
	int parsed = roci_wa_parse(a, file, size, &header, &header_size, allocation);
	ma_free(file, allocation);
	if (!parsed) {
		roci_opus_free(a, allocation);
		return MA_INVALID_FILE;
	}
	return roci_opus_start(a, header, header_size, 0, allocation, out);
}

static ma_decoding_backend_vtable roci_web_audio_backend = {
	roci_web_audio_init, NULL, NULL, NULL, roci_opus_uninit
};
