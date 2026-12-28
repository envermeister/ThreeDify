// FFmpeg can't decode the second eye of MVC. Here both eyes are decoded
// together, stacked, and served as a virtual Matroska file of uncompressed
// H.264 (I_PCM) frames. mpv opens it like any video, so audio, subtitles,
// seeking and sync stay with mpv.
//
// Every frame has the same size, so the frame number follows directly from the
// file position and only the requested frames are decoded.
#include "mvc_stream.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "../third_party/edge264mvc/edge264mvc.h"
#include "demux.h"

#define URI_PREFIX "mvc3d://"
#define ERROR_LOADING_FAILED (-13)
#define PROBE_ACCESS_UNITS 16
#define CUE_INTERVAL 6
#define CUE_SIZE 31
#define CLUSTER_OVERHEAD 39
#define MACROBLOCK_SIZE 386
#define TICKS_PER_SECOND 1000000
#define MAX_PARAMETER_SEARCH_US 6000000
#define UNITS_AHEAD 8

typedef struct {
  Demuxer *demuxer;
  Edge264MvcDecoder *decoder;
  AccessUnit unit;
  size_t next_nal;
  bool input_ended;
  int units_ahead;   // Units given to the decoder whose frames haven't been taken yet
  bool inband_sets;  // The stream also repeats SPS/PPS within itself

  Edge264MvcFrame current, upcoming;
  bool has_current, has_upcoming;

  double fps;
  int64_t frame_count;
  int64_t frame_index;  // Last request concerning `current`, or -1

  int width, height;                // One eye
  int packed_width, packed_height;  // Multiples of 16, two eyes stacked
  Buffer converted[2][3];

  Buffer header;
  uint8_t *cluster;
  size_t cluster_size;
  int64_t cluster_index;  // The frame in `cluster`, or -1
  int64_t position;
  atomic_bool cancelled;
} MvcStream;

// ---- Writing bits --------------------------------------------------------------

typedef struct {
  uint8_t bytes[128];
  int bits;
} BitWriter;

static void put_bits(BitWriter *w, uint32_t value, int count) {
  for (int i = count - 1; i >= 0; i--, w->bits++) {
    if (value >> i & 1) w->bytes[w->bits / 8] |= (uint8_t)(0x80 >> w->bits % 8);
  }
}

static void put_ue(BitWriter *w, uint32_t value) {
  int length = 0;
  while ((value + 1) >> (length + 1)) length++;
  put_bits(w, 0, length);
  put_bits(w, value + 1, length + 1);
}

static void put_trailing(BitWriter *w) {
  put_bits(w, 1, 1);
  while (w->bits % 8) put_bits(w, 0, 1);
}

// Breaks up 00 00 0x sequences with an escape byte.
static size_t escape_nal(const BitWriter *w, uint8_t *out) {
  size_t size = 0;
  int zeros = 0;
  for (int i = 0; i < w->bits / 8; i++) {
    if (zeros == 2 && w->bytes[i] <= 3) {
      out[size++] = 3;
      zeros = 0;
    }
    zeros = w->bytes[i] == 0 ? zeros + 1 : 0;
    out[size++] = w->bytes[i];
  }
  return size;
}

static size_t build_sps(const MvcStream *s, uint8_t *out) {
  int crop_x = (s->packed_width - s->width) / 2;
  int crop_y = (s->packed_height - s->height * 2) / 2;
  BitWriter w = {0};
  put_bits(&w, 0x67, 8);
  put_bits(&w, 77, 8);  // Main profile
  put_bits(&w, 0, 8);
  put_bits(&w, 52, 8);
  put_ue(&w, 0);
  put_ue(&w, 0);  // frame_num is 4 bits
  put_ue(&w, 2);  // Output order is decoding order
  put_ue(&w, 1);
  put_bits(&w, 0, 1);
  put_ue(&w, (uint32_t)(s->packed_width / 16 - 1));
  put_ue(&w, (uint32_t)(s->packed_height / 16 - 1));
  put_bits(&w, 1, 1);  // frame_mbs_only
  put_bits(&w, 1, 1);
  put_bits(&w, crop_x || crop_y, 1);
  if (crop_x || crop_y) {
    put_ue(&w, 0);
    put_ue(&w, (uint32_t)crop_x);
    put_ue(&w, 0);
    put_ue(&w, (uint32_t)crop_y);
  }
  int colour = s->height > 576 ? 1 : 6;  // BT.709 or BT.601
  put_bits(&w, 1, 1);  // VUI
  put_bits(&w, 0, 2);
  put_bits(&w, 1, 1);
  put_bits(&w, 5, 3);
  put_bits(&w, 0, 1);  // Limited range
  put_bits(&w, 1, 1);
  for (int i = 0; i < 3; i++) put_bits(&w, (uint32_t)colour, 8);
  put_bits(&w, 0, 5);
  put_bits(&w, 1, 1);  // No reordering: frames come out without delay
  put_bits(&w, 1, 1);
  put_ue(&w, 0);
  put_ue(&w, 0);
  put_ue(&w, 11);
  put_ue(&w, 11);
  put_ue(&w, 0);
  put_ue(&w, 1);
  put_trailing(&w);
  return escape_nal(&w, out);
}

static size_t build_pps(uint8_t *out) {
  BitWriter w = {0};
  put_bits(&w, 0x68, 8);
  put_ue(&w, 0);
  put_ue(&w, 0);
  put_bits(&w, 0, 2);  // CAVLC
  put_ue(&w, 0);
  put_ue(&w, 0);
  put_ue(&w, 0);
  put_bits(&w, 0, 3);
  put_ue(&w, 0);
  put_ue(&w, 0);
  put_ue(&w, 0);
  put_bits(&w, 1, 1);  // Deblocking is turned off in the slice header
  put_bits(&w, 0, 2);
  put_trailing(&w);
  return escape_nal(&w, out);
}

// The slice header and the first macroblock type take exactly 32 bits together.
static void build_slice_header(int64_t frame, uint8_t out[4]) {
  BitWriter w = {0};
  put_ue(&w, 0);
  put_ue(&w, 7);
  put_ue(&w, 0);
  put_bits(&w, 0, 4);
  put_ue(&w, frame % 2 ? 1 : 2);  // Consecutive IDRs must differ but have equal length
  put_bits(&w, 0, 2);
  put_ue(&w, 0);
  put_ue(&w, 1);
  put_ue(&w, 25);  // I_PCM
  memcpy(out, w.bytes, 4);
}

// ---- Writing Matroska ----------------------------------------------------------

static void put_bytes(Buffer *b, uint64_t value, int count) {
  uint8_t bytes[8];
  for (int i = 0; i < count; i++) bytes[i] = (uint8_t)(value >> 8 * (count - 1 - i));
  buffer_append(b, bytes, (size_t)count);
}

static void put_id(Buffer *b, uint32_t id) {
  put_bytes(b, id, id > 0xFFFFFF ? 4 : id > 0xFFFF ? 3 : id > 0xFF ? 2 : 1);
}

static void put_size(Buffer *b, uint64_t size) {
  put_bytes(b, size | (uint64_t)1 << 56, 8);
}

static void put_uint(Buffer *b, uint32_t id, uint64_t value) {
  put_id(b, id);
  put_bytes(b, 0x88, 1);
  put_bytes(b, value, 8);
}

static void put_data(Buffer *b, uint32_t id, const void *data, size_t size) {
  put_id(b, id);
  put_size(b, size);
  buffer_append(b, data, size);
}

static int64_t frame_ticks(const MvcStream *s, int64_t frame) {
  return llround((double)frame / s->fps * TICKS_PER_SECOND);
}

static void build_header(MvcStream *s) {
  uint8_t sps[160], pps[160];
  size_t sps_size = build_sps(s, sps), pps_size = build_pps(pps);
  Buffer config = {0};
  const uint8_t config_head[] = {1, sps[1], sps[2], sps[3], 0xFF, 0xE1};
  buffer_append(&config, config_head, sizeof config_head);
  put_bytes(&config, sps_size, 2);
  buffer_append(&config, sps, sps_size);
  put_bytes(&config, 1, 1);
  put_bytes(&config, pps_size, 2);
  buffer_append(&config, pps, pps_size);

  Buffer ebml = {0};
  put_uint(&ebml, 0x4286, 1);
  put_uint(&ebml, 0x42F7, 1);
  put_uint(&ebml, 0x42F2, 4);
  put_uint(&ebml, 0x42F3, 8);
  put_data(&ebml, 0x4282, "matroska", 8);
  put_uint(&ebml, 0x4287, 4);
  put_uint(&ebml, 0x4285, 2);

  Buffer info = {0};
  put_uint(&info, 0x2AD7B1, 1000000000 / TICKS_PER_SECOND);
  double duration = (double)frame_ticks(s, s->frame_count);
  uint64_t duration_bits;
  memcpy(&duration_bits, &duration, 8);
  put_uint(&info, 0x4489, duration_bits);
  put_data(&info, 0x4D80, "ThreeDify", 9);
  put_data(&info, 0x5741, "ThreeDify", 9);

  Buffer video = {0};
  put_uint(&video, 0xB0, (uint64_t)s->width);
  put_uint(&video, 0xBA, (uint64_t)s->height * 2);
  put_uint(&video, 0x53B8, 3);  // Stacked, left eye on top

  Buffer track = {0};
  put_uint(&track, 0xD7, 1);
  put_uint(&track, 0x73C5, 1);
  put_uint(&track, 0x83, 1);
  put_uint(&track, 0x9C, 0);
  put_uint(&track, 0x23E383, (uint64_t)llround(1e9 / s->fps));
  put_data(&track, 0x86, "V_MPEG4/ISO/AVC", 15);
  put_data(&track, 0x63A2, config.data, config.size);
  put_data(&track, 0xE0, video.data, video.size);
  Buffer tracks = {0};
  put_data(&tracks, 0xAE, track.data, track.size);

  int64_t cue_count = (s->frame_count + CUE_INTERVAL - 1) / CUE_INTERVAL;
  uint64_t cues_size = (uint64_t)cue_count * CUE_SIZE;
  uint64_t clusters_start = 12 + info.size + 12 + tracks.size + 12 + cues_size;
  uint64_t segment_size = clusters_start + (uint64_t)s->frame_count * s->cluster_size;

  Buffer *h = &s->header;
  put_data(h, 0x1A45DFA3, ebml.data, ebml.size);
  put_id(h, 0x18538067);
  put_size(h, segment_size);
  put_data(h, 0x1549A966, info.data, info.size);
  put_data(h, 0x1654AE6B, tracks.data, tracks.size);
  put_id(h, 0x1C53BB6B);
  put_size(h, cues_size);
  for (int64_t frame = 0; frame < s->frame_count; frame += CUE_INTERVAL) {
    put_bytes(h, 0xBB, 1);
    put_bytes(h, 0x80 | (CUE_SIZE - 2), 1);
    put_bytes(h, 0xB3, 1);
    put_bytes(h, 0x88, 1);
    put_bytes(h, (uint64_t)frame_ticks(s, frame), 8);
    put_bytes(h, 0xB7, 1);
    put_bytes(h, 0x80 | 17, 1);
    put_bytes(h, 0xF7, 1);
    put_bytes(h, 0x81, 1);
    put_bytes(h, 1, 1);
    put_bytes(h, 0xF1, 1);
    put_bytes(h, 0x88, 1);
    put_bytes(h, clusters_start + (uint64_t)frame * s->cluster_size, 8);
    put_bytes(h, 0xEC, 1);  // Void element: pads the record to a fixed size
    put_bytes(h, 0x82, 1);
    put_bytes(h, 0, 2);
  }
  buffer_free(&config);
  buffer_free(&ebml);
  buffer_free(&info);
  buffer_free(&video);
  buffer_free(&track);
  buffer_free(&tracks);
}

// ---- Decoding -------------------------------------------------------------------

static void send_parameter_sets(MvcStream *s) {
  const AccessUnit *sets = &s->demuxer->parameter_sets;
  for (size_t i = 0; i < sets->nal_count; i++) {
    edge264mvc_send_nal(s->decoder, sets->data.data + sets->nals[i].offset,
                        sets->nals[i].size, 0, 0);
  }
}

static bool has_parameter_sets(const AccessUnit *unit) {
  for (size_t i = 0; i < unit->nal_count; i++) {
    if ((unit->data.data[unit->nals[i].offset] & 0x1F) == 7) return true;
  }
  return false;
}

static void finish_input(MvcStream *s) {
  s->next_nal = s->unit.nal_count = 0;
  s->input_ended = true;
  edge264mvc_send_end(s->decoder);
}

static void read_unit(MvcStream *s) {
  s->next_nal = 0;
  if (s->demuxer->read(s->demuxer, &s->unit) != 1) finish_input(s);
}

// Gives the next NAL unit to the decoder. False if it is full or the stream
// ended.
static bool send_next(MvcStream *s) {
  while (s->next_nal == s->unit.nal_count) {
    if (s->input_ended) return false;
    s->units_ahead++;
    read_unit(s);
  }
  const NalRange *nal = &s->unit.nals[s->next_nal];
  int result = edge264mvc_send_nal(s->decoder, s->unit.data.data + nal->offset, nal->size,
                                   s->unit.pts_us, 0);
  if (result == EDGE264MVC_AGAIN) return false;
  if (result == EDGE264MVC_NOMEM) {
    finish_input(s);
    return false;
  }
  s->next_nal++;
  return true;
}

// Takes the next frame in display order; false if the stream ended.
static bool decode_next(MvcStream *s, Edge264MvcFrame *frame) {
  // Feed ahead so the decoder's threads aren't idle while a frame is packed.
  while (s->units_ahead < UNITS_AHEAD && send_next(s)) {
  }
  while (!atomic_load(&s->cancelled)) {
    int result = edge264mvc_receive_frame(s->decoder, frame);
    if (result == EDGE264MVC_OK) {
      if (s->units_ahead > 0) s->units_ahead--;
      if (frame->views[0].planes[0]) return true;
      edge264mvc_release_frame(s->decoder, frame);
    } else if (result != EDGE264MVC_AGAIN) {
      return false;
    } else {
      send_next(s);
    }
  }
  return false;
}

static void drop_frames(MvcStream *s) {
  if (s->has_current) edge264mvc_release_frame(s->decoder, &s->current);
  if (s->has_upcoming) edge264mvc_release_frame(s->decoder, &s->upcoming);
  s->has_current = s->has_upcoming = false;
  s->frame_index = -1;
}

// False if the starting point doesn't carry its own SPS/PPS: the ones at the
// start of the file may be out of date for that part.
static bool restart_at(MvcStream *s, int64_t pts_us) {
  drop_frames(s);
  edge264mvc_flush(s->decoder);
  s->input_ended = false;
  s->units_ahead = 0;
  s->demuxer->seek(s->demuxer, pts_us);
  send_parameter_sets(s);
  read_unit(s);
  return !s->inband_sets || has_parameter_sets(&s->unit);
}

// Makes `current` the frame that should be on the screen at `target`.
static void advance_to(MvcStream *s, int64_t target) {
  int64_t tolerance = (int64_t)(500000 / s->fps);
  for (;;) {
    if (!s->has_upcoming) {
      s->has_upcoming = decode_next(s, &s->upcoming);
      if (!s->has_upcoming) return;
    }
    if (s->has_current && s->upcoming.views[0].pts > target + tolerance) return;
    if (s->has_current) edge264mvc_release_frame(s->decoder, &s->current);
    s->current = s->upcoming;
    s->has_current = true;
    s->has_upcoming = false;
  }
}

static bool select_frame(MvcStream *s, int64_t index) {
  int64_t target = s->demuxer->start_us + llround((double)index * 1e6 / s->fps);
  int64_t nearby = (int64_t)(s->fps * 2);
  if (s->frame_index >= 0 && index >= s->frame_index &&
      index <= s->frame_index + nearby) {
    advance_to(s, target);
  } else {
    // If the place found starts after the target, try further and further back.
    int64_t tolerance = (int64_t)(500000 / s->fps);
    int64_t margin = index == 0 ? 0 : s->demuxer->seek_margin_us;
    for (;;) {
      int64_t from = target - margin;
      bool reliable = restart_at(s, from);
      bool can_retry = from > s->demuxer->start_us && !atomic_load(&s->cancelled);
      if (!reliable && can_retry) {
        if (margin < MAX_PARAMETER_SEARCH_US) {
          margin += 1000000;
          continue;
        }
        // Parameters exist only at the start of the file; don't search again.
        s->inband_sets = false;
        margin = s->demuxer->seek_margin_us;
        continue;
      }
      advance_to(s, target);
      bool found = s->has_current && s->current.views[0].pts <= target + tolerance;
      if (found || !can_retry) break;
      margin = margin < 2000000 ? 2000000 : margin * 3;
    }
  }
  s->frame_index = s->has_current ? index : -1;
  return s->has_current;
}

// ---- Packing frames ---------------------------------------------------------------

typedef struct {
  const uint8_t *planes[3];
  int strides[3];
} Picture;

// Converts frames other than 8-bit 4:2:0 to that format.
static bool convert_view(MvcStream *s, const Edge264MvcFrame *f, int view, Picture *out) {
  for (int p = 0; p < 3; p++) {
    int width = p ? s->width / 2 : s->width;
    int height = p ? s->height / 2 : s->height;
    Buffer *b = &s->converted[view][p];
    if (!buffer_reserve(b, (size_t)width * (size_t)height)) return false;
    const uint8_t *source = f->views[view].planes[p];
    int stride = p ? f->stride_C : f->stride_Y;
    int depth = p ? f->bit_depth_C : f->bit_depth_Y;
    if (!source || (p && f->width_C == 0)) {
      memset(b->data, 128, (size_t)width * (size_t)height);
    } else {
      int step = p && f->height_C == f->height_Y ? 2 : 1;
      for (int y = 0; y < height; y++) {
        const uint8_t *row = source + (ptrdiff_t)y * step * stride;
        uint8_t *target = b->data + (size_t)y * (size_t)width;
        if (depth > 8) {
          const uint16_t *wide = (const uint16_t *)(const void *)row;
          for (int x = 0; x < width; x++) target[x] = (uint8_t)(wide[x] >> (depth - 8));
        } else {
          memcpy(target, row, (size_t)width);
        }
      }
    }
    out->planes[p] = b->data;
    out->strides[p] = width;
  }
  return true;
}

static bool view_picture(MvcStream *s, const Edge264MvcFrame *f, int view, Picture *out) {
  bool native = f->bit_depth_Y == 8 && f->bit_depth_C == 8 &&
                f->height_C * 2 == f->height_Y && f->width_C * 2 == f->width_Y;
  if (!native) return convert_view(s, f, view, out);
  for (int p = 0; p < 3; p++) {
    out->planes[p] = f->views[view].planes[p];
    out->strides[p] = p ? f->stride_C : f->stride_Y;
  }
  return true;
}

// A zero byte would need an escape sequence and change the frame size, so 1 is
// written instead of 0. In limited range both are darker than black, so the
// difference can't be seen.
static inline void copy_samples(uint8_t *out, const uint8_t *in, int count) {
  for (int i = 0; i < count; i++) out[i] = in[i] > 1 ? in[i] : 1;
}

static uint8_t *put_block(uint8_t *out, const Picture eyes[2], int plane, int x0, int y0,
                          int size, int width, int height) {
  int available = width - x0 < size ? width - x0 : size;
  for (int y = y0; y < y0 + size; y++, out += size) {
    int row = y < height * 2 ? y : height * 2 - 1;
    const Picture *eye = &eyes[row >= height];
    const uint8_t *source = eye->planes[plane] +
                            (ptrdiff_t)(row % height) * eye->strides[plane] + x0;
    if (size == 16 && available == 16) {
      copy_samples(out, source, 16);
    } else if (size == 8 && available == 8) {
      copy_samples(out, source, 8);
    } else {
      copy_samples(out, source, available);
      memset(out + available, out[available - 1], (size_t)(size - available));
    }
  }
  return out;
}

static bool pack_frame(MvcStream *s, int64_t index) {
  const Edge264MvcFrame *f = &s->current;
  if (f->width_Y != s->width || f->height_Y != s->height) return false;
  Picture eyes[2];
  int dependent = f->views[1].planes[0] ? 1 : 0;
  if (!view_picture(s, f, 0, &eyes[0]) || !view_picture(s, f, dependent, &eyes[1])) {
    return false;
  }

  Buffer head = {s->cluster, 0, CLUSTER_OVERHEAD};
  size_t nal_size = s->cluster_size - CLUSTER_OVERHEAD;
  put_id(&head, 0x1F43B675);
  put_size(&head, s->cluster_size - 12);
  put_uint(&head, 0xE7, (uint64_t)frame_ticks(s, index));
  put_id(&head, 0xA3);
  put_size(&head, 4 + 4 + nal_size);
  put_bytes(&head, 0x81000080, 4);  // Track 1, relative time 0, key frame
  put_bytes(&head, nal_size, 4);

  uint8_t *out = s->cluster + CLUSTER_OVERHEAD;
  *out++ = 0x65;
  build_slice_header(index, out);
  out += 4;
  for (int my = 0; my < s->packed_height / 16; my++) {
    for (int mx = 0; mx < s->packed_width / 16; mx++) {
      if (mx || my) {
        *out++ = 0x0D;  // mb_type I_PCM and byte alignment
        *out++ = 0x00;
      }
      out = put_block(out, eyes, 0, mx * 16, my * 16, 16, s->width, s->height);
      out = put_block(out, eyes, 1, mx * 8, my * 8, 8, s->width / 2, s->height / 2);
      out = put_block(out, eyes, 2, mx * 8, my * 8, 8, s->width / 2, s->height / 2);
    }
  }
  *out++ = 0x80;
  return out == s->cluster + s->cluster_size;
}

// ---- Opening and closing ----------------------------------------------------------

static void stream_free(MvcStream *s) {
  if (s->decoder) {
    drop_frames(s);
    edge264mvc_close(&s->decoder);
  }
  if (s->demuxer) s->demuxer->close(s->demuxer);
  access_unit_free(&s->unit);
  for (int v = 0; v < 2; v++) {
    for (int p = 0; p < 3; p++) buffer_free(&s->converted[v][p]);
  }
  buffer_free(&s->header);
  free(s->cluster);
  free(s);
}

static double nearest_standard_rate(double fps) {
  static const double rates[] = {24000.0 / 1001, 24, 25, 30000.0 / 1001, 30,
                                 50, 60000.0 / 1001, 60};
  double best = fps;
  double distance = 0.0004;
  for (size_t i = 0; i < sizeof rates / sizeof *rates; i++) {
    double d = fabs(rates[i] / fps - 1);
    if (d < distance) {
      best = rates[i];
      distance = d;
    }
  }
  return best;
}

// If the file has no frame rate, it is found from the spacing of the first
// frames.
static double measure_rate(MvcStream *s) {
  Edge264MvcFrame frame;
  int64_t first = 0, last = 0;
  int count = 0;
  while (count < 25 && decode_next(s, &frame)) {
    last = frame.views[0].pts;
    if (count++ == 0) first = last;
    edge264mvc_release_frame(s->decoder, &frame);
  }
  restart_at(s, s->demuxer->start_us);
  return last > first ? (count - 1) * 1e6 / (double)(last - first) : 24000.0 / 1001;
}

static MvcStream *stream_create(const char *path) {
  MvcStream *s = calloc(1, sizeof *s);
  if (!s) return NULL;
  s->frame_index = s->cluster_index = -1;
  s->demuxer = demux_open(path, &s->cancelled);
  if (!s->demuxer || edge264mvc_open(&s->decoder, NULL) != EDGE264MVC_OK) goto fail;
  send_parameter_sets(s);
  read_unit(s);
  s->inband_sets = has_parameter_sets(&s->unit);

  double fps = s->demuxer->fps;
  if (fps < 5 || fps > 130) fps = measure_rate(s);
  s->fps = nearest_standard_rate(fps);
  s->frame_count = llround((double)s->demuxer->duration_us * s->fps / 1e6);
  if (s->demuxer->duration_excludes_last) s->frame_count++;
  if (s->frame_count < 1) s->frame_count = 1;

  if (!select_frame(s, 0)) goto fail;
  s->width = s->current.width_Y & ~1;
  s->height = s->current.height_Y & ~1;
  if (s->width != s->current.width_Y || s->height != s->current.height_Y) goto fail;
  s->packed_width = (s->width + 15) & ~15;
  s->packed_height = (s->height * 2 + 15) & ~15;
  size_t macroblocks = (size_t)(s->packed_width / 16) * (size_t)(s->packed_height / 16);
  s->cluster_size = CLUSTER_OVERHEAD + 1 + 4 + macroblocks * MACROBLOCK_SIZE - 2 + 1;
  s->cluster = malloc(s->cluster_size);
  if (!s->cluster) goto fail;
  build_header(s);
  return s;

fail:
  stream_free(s);
  return NULL;
}

static int64_t stream_size(void *cookie) {
  const MvcStream *s = cookie;
  return (int64_t)s->header.size + s->frame_count * (int64_t)s->cluster_size;
}

static bool ensure_cluster(MvcStream *s, int64_t index) {
  if (s->cluster_index == index) return true;
  s->cluster_index = -1;
  if (!select_frame(s, index) || !pack_frame(s, index)) return false;
  s->cluster_index = index;
  return true;
}

static int64_t stream_read(void *cookie, char *buf, uint64_t nbytes) {
  MvcStream *s = cookie;
  int64_t size = stream_size(s);
  if (s->position >= size || nbytes == 0) return 0;
  const uint8_t *source;
  int64_t available;
  if (s->position < (int64_t)s->header.size) {
    source = s->header.data + s->position;
    available = (int64_t)s->header.size - s->position;
  } else {
    int64_t offset = s->position - (int64_t)s->header.size;
    int64_t index = offset / (int64_t)s->cluster_size;
    if (!ensure_cluster(s, index)) return -1;
    offset -= index * (int64_t)s->cluster_size;
    source = s->cluster + offset;
    available = (int64_t)s->cluster_size - offset;
  }
  if (available > (int64_t)nbytes) available = (int64_t)nbytes;
  memcpy(buf, source, (size_t)available);
  s->position += available;
  return available;
}

static int64_t stream_seek(void *cookie, int64_t offset) {
  MvcStream *s = cookie;
  if (offset < 0 || offset > stream_size(s)) return -1;
  s->position = offset;
  return offset;
}

static void stream_close(void *cookie) { stream_free(cookie); }

static void stream_cancel(void *cookie) {
  MvcStream *s = cookie;
  atomic_store(&s->cancelled, true);
}

MVC_API int mvc_stream_open(void *user_data, char *uri, MvcStreamCallbacks *callbacks) {
  (void)user_data;
  size_t prefix = strlen(URI_PREFIX);
  if (strncmp(uri, URI_PREFIX, prefix) != 0) return ERROR_LOADING_FAILED;
  MvcStream *s = stream_create(uri + prefix);
  if (!s) return ERROR_LOADING_FAILED;
  *callbacks = (MvcStreamCallbacks){
      .cookie = s,
      .read_fn = stream_read,
      .seek_fn = stream_seek,
      .size_fn = stream_size,
      .close_fn = stream_close,
      .cancel_fn = stream_cancel,
  };
  return 0;
}

MVC_API int32_t mvc_probe(const char *path, MvcInfo *info) {
  *info = (MvcInfo){.stereo_mode = -1};
  Demuxer *demuxer = demux_open(path, NULL);
  if (!demuxer) return 0;
  info->stereo_mode = demuxer->stereo_mode;
  info->fps = demuxer->fps;
  info->duration = (double)demuxer->duration_us / 1e6;

  // Slices of the dependent eye are NAL units of type 20.
  AccessUnit unit = {0};
  int with_mvc = 0;
  for (int i = 0; i < PROBE_ACCESS_UNITS && with_mvc < 2; i++) {
    if (demuxer->read(demuxer, &unit) != 1) break;
    for (size_t n = 0; n < unit.nal_count; n++) {
      if ((unit.data.data[unit.nals[n].offset] & 0x1F) == 20) {
        with_mvc++;
        break;
      }
    }
  }
  access_unit_free(&unit);
  demuxer->close(demuxer);
  info->has_mvc = with_mvc > 0;
  return 1;
}
