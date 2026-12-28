#include <stdlib.h>
#include <string.h>

#include "demux.h"

enum {
  ID_EBML = 0x1A45DFA3,
  ID_SEGMENT = 0x18538067,
  ID_SEEK_HEAD = 0x114D9B74,
  ID_SEEK = 0x4DBB,
  ID_SEEK_ID = 0x53AB,
  ID_SEEK_POSITION = 0x53AC,
  ID_INFO = 0x1549A966,
  ID_TIMESTAMP_SCALE = 0x2AD7B1,
  ID_DURATION = 0x4489,
  ID_TRACKS = 0x1654AE6B,
  ID_TRACK_ENTRY = 0xAE,
  ID_TRACK_NUMBER = 0xD7,
  ID_TRACK_TYPE = 0x83,
  ID_CODEC_ID = 0x86,
  ID_CODEC_PRIVATE = 0x63A2,
  ID_DEFAULT_DURATION = 0x23E383,
  ID_VIDEO = 0xE0,
  ID_STEREO_MODE = 0x53B8,
  ID_BLOCK_ADDITION_MAPPING = 0x41E4,
  ID_BLOCK_ADD_ID_EXTRA_DATA = 0x41ED,
  ID_CONTENT_ENCODINGS = 0x6D80,
  ID_CONTENT_ENCODING = 0x6240,
  ID_CONTENT_COMPRESSION = 0x5034,
  ID_CONTENT_COMP_ALGO = 0x4254,
  ID_CONTENT_COMP_SETTINGS = 0x4255,
  ID_CONTENT_ENCRYPTION = 0x5035,
  ID_CUES = 0x1C53BB6B,
  ID_CUE_POINT = 0xBB,
  ID_CUE_TIME = 0xB3,
  ID_CUE_TRACK_POSITIONS = 0xB7,
  ID_CUE_TRACK = 0xF7,
  ID_CUE_CLUSTER_POSITION = 0xF1,
  ID_CLUSTER = 0x1F43B675,
  ID_TIMESTAMP = 0xE7,
  ID_SIMPLE_BLOCK = 0xA3,
  ID_BLOCK_GROUP = 0xA0,
  ID_BLOCK = 0xA1,
};

#define SIZE_UNKNOWN INT64_MAX
#define MAX_BLOCK_SIZE ((int64_t)64 << 20)
#define MAX_HEADER_SIZE ((int64_t)64 << 20)

typedef struct {
  int64_t time_us;
  int64_t position;
} Cue;

typedef struct {
  Demuxer base;
  Reader reader;
  int64_t segment_start;
  int64_t segment_end;
  int64_t first_cluster;
  int64_t cues_position;
  uint64_t timestamp_scale;
  double raw_duration;
  uint64_t track;
  int nal_length_size;
  Buffer stripped_header;
  int64_t cluster_time;
  Cue *cues;
  size_t cue_count;
  size_t cue_capacity;
  Buffer block;
} Matroska;

// Walks a list of elements in memory.
typedef struct {
  const uint8_t *data;
  size_t size;
  size_t position;
} Span;

static bool span_vint(Span *s, bool keep_marker, uint64_t *value) {
  if (s->position >= s->size) return false;
  uint8_t first = s->data[s->position];
  if (first == 0) return false;
  int length = 1;
  while (!(first & (0x80 >> (length - 1)))) length++;
  if (s->position + (size_t)length > s->size) return false;
  uint64_t v = keep_marker ? first : first & (0xFF >> length);
  bool all_ones = (first & (0xFF >> length)) == (0xFF >> length);
  for (int i = 1; i < length; i++) {
    uint8_t byte = s->data[s->position + (size_t)i];
    all_ones = all_ones && byte == 0xFF;
    v = v << 8 | byte;
  }
  s->position += (size_t)length;
  *value = !keep_marker && all_ones ? (uint64_t)SIZE_UNKNOWN : v;
  return true;
}

static bool span_next(Span *s, uint32_t *id, Span *content) {
  uint64_t raw_id, size;
  if (!span_vint(s, true, &raw_id) || !span_vint(s, false, &size)) return false;
  if (size > s->size - s->position) return false;
  *id = (uint32_t)raw_id;
  *content = (Span){s->data + s->position, (size_t)size, 0};
  s->position += (size_t)size;
  return true;
}

static uint64_t span_uint(const Span *s) {
  uint64_t v = 0;
  for (size_t i = 0; i < s->size && i < 8; i++) v = v << 8 | s->data[i];
  return v;
}

static double span_float(const Span *s) {
  uint64_t bits = span_uint(s);
  if (s->size == 4) {
    uint32_t bits32 = (uint32_t)bits;
    float f;
    memcpy(&f, &bits32, 4);
    return f;
  }
  double d = 0;
  if (s->size == 8) memcpy(&d, &bits, 8);
  return d;
}

// Reads the ID and size of the next element from the file.
static bool next_element(Matroska *m, uint32_t *id, int64_t *size) {
  uint8_t head[12];
  int64_t start = m->reader.position;
  size_t available = reader_read(&m->reader, head, sizeof head);
  Span s = {head, available, 0};
  uint64_t raw_id, raw_size;
  if (!span_vint(&s, true, &raw_id) || raw_id > UINT32_MAX ||
      !span_vint(&s, false, &raw_size)) {
    m->reader.position = start;
    return false;
  }
  *id = (uint32_t)raw_id;
  *size = raw_size > INT64_MAX ? SIZE_UNKNOWN : (int64_t)raw_size;
  m->reader.position = start + (int64_t)s.position;
  return true;
}

static bool read_content(Matroska *m, int64_t size, Buffer *out) {
  if (size < 0 || size > MAX_HEADER_SIZE) return false;
  if (!buffer_reserve(out, (size_t)size + 1)) return false;
  out->size = reader_read(&m->reader, out->data, (size_t)size);
  return out->size == (size_t)size;
}

static int64_t to_us(const Matroska *m, int64_t ticks) {
  return (int64_t)((double)ticks * (double)m->timestamp_scale / 1000.0 + 0.5);
}

// avcC and mvcC records have the same structure: a list of SPS, then of PPS.
static bool add_configuration(AccessUnit *au, const uint8_t *data, size_t size,
                              size_t *consumed) {
  if (size < 7) return false;
  size_t position = 6;
  int sets = data[5] & 0x1F;
  for (int pass = 0; pass < 2; pass++) {
    for (int i = 0; i < sets; i++) {
      if (position + 2 > size) return false;
      size_t length = (size_t)data[position] << 8 | data[position + 1];
      position += 2;
      if (length > size - position) return false;
      if (!access_unit_add_nal(au, data + position, length)) return false;
      position += length;
    }
    if (pass == 0) {
      if (position >= size) return false;
      sets = data[position++];
    }
  }
  if (consumed) *consumed = position;
  return true;
}

static void add_codec_private(Matroska *m, const Span *content) {
  size_t used = 0;
  if (!add_configuration(&m->base.parameter_sets, content->data, content->size,
                         &used)) {
    return;
  }
  m->nal_length_size = (content->data[4] & 3) + 1;
  // Some tools append the dependent eye's record at the end as an "mvcC" box.
  for (size_t i = used; i + 4 < content->size; i++) {
    if (memcmp(content->data + i, "mvcC", 4) == 0) {
      add_configuration(&m->base.parameter_sets, content->data + i + 4,
                        content->size - i - 4, NULL);
      return;
    }
  }
}

// Returns false for unknown compression or encryption.
static bool parse_encodings(Matroska *m, Span encodings) {
  uint32_t id;
  Span encoding, item, setting;
  while (span_next(&encodings, &id, &encoding)) {
    if (id != ID_CONTENT_ENCODING) continue;
    while (span_next(&encoding, &id, &item)) {
      if (id == ID_CONTENT_ENCRYPTION) return false;
      if (id != ID_CONTENT_COMPRESSION) continue;
      uint64_t algorithm = 0;
      m->stripped_header.size = 0;
      while (span_next(&item, &id, &setting)) {
        if (id == ID_CONTENT_COMP_ALGO) algorithm = span_uint(&setting);
        if (id == ID_CONTENT_COMP_SETTINGS) {
          buffer_append(&m->stripped_header, setting.data, setting.size);
        }
      }
      if (algorithm != 3) return false;
    }
  }
  return true;
}

static void parse_track(Matroska *m, Span entry) {
  uint32_t id;
  Span item, inner;
  uint64_t number = 0, type = 0, default_duration = 0;
  int stereo_mode = -1;
  bool is_avc = false;
  Span codec_private = {0}, encodings = {0};
  Span scan = entry;
  while (span_next(&scan, &id, &item)) {
    switch (id) {
      case ID_TRACK_NUMBER: number = span_uint(&item); break;
      case ID_TRACK_TYPE: type = span_uint(&item); break;
      case ID_DEFAULT_DURATION: default_duration = span_uint(&item); break;
      case ID_CODEC_PRIVATE: codec_private = item; break;
      case ID_CONTENT_ENCODINGS: encodings = item; break;
      case ID_CODEC_ID:
        is_avc = item.size >= 15 && memcmp(item.data, "V_MPEG4/ISO/AVC", 15) == 0;
        break;
      case ID_VIDEO:
        while (span_next(&item, &id, &inner)) {
          if (id == ID_STEREO_MODE) stereo_mode = (int)span_uint(&inner);
        }
        break;
      default: break;
    }
  }
  if (type != 1 || !is_avc || m->track != 0 || codec_private.size == 0) return;
  if (!parse_encodings(m, encodings)) return;
  add_codec_private(m, &codec_private);
  if (m->nal_length_size == 0) return;
  m->track = number;
  m->base.stereo_mode = stereo_mode;
  if (default_duration > 0) m->base.fps = 1e9 / (double)default_duration;

  scan = entry;
  while (span_next(&scan, &id, &item)) {
    if (id != ID_BLOCK_ADDITION_MAPPING) continue;
    while (span_next(&item, &id, &inner)) {
      if (id == ID_BLOCK_ADD_ID_EXTRA_DATA) {
        add_configuration(&m->base.parameter_sets, inner.data, inner.size, NULL);
      }
    }
  }
}

static void parse_cues(Matroska *m, Span cues) {
  uint32_t id;
  Span point, item, inner;
  while (span_next(&cues, &id, &point)) {
    if (id != ID_CUE_POINT) continue;
    int64_t time = -1, position = -1;
    while (span_next(&point, &id, &item)) {
      if (id == ID_CUE_TIME) time = (int64_t)span_uint(&item);
      if (id != ID_CUE_TRACK_POSITIONS) continue;
      uint64_t track = 0;
      int64_t cluster = -1;
      while (span_next(&item, &id, &inner)) {
        if (id == ID_CUE_TRACK) track = span_uint(&inner);
        if (id == ID_CUE_CLUSTER_POSITION) cluster = (int64_t)span_uint(&inner);
      }
      if (track == m->track) position = cluster;
    }
    if (time < 0 || position < 0) continue;
    if (m->cue_count == m->cue_capacity) {
      size_t capacity = m->cue_capacity ? m->cue_capacity * 2 : 1024;
      Cue *grown = realloc(m->cues, capacity * sizeof(Cue));
      if (!grown) return;
      m->cues = grown;
      m->cue_capacity = capacity;
    }
    m->cues[m->cue_count++] =
        (Cue){to_us(m, time), m->segment_start + position};
  }
}

static void parse_seek_head(Matroska *m, Span head) {
  uint32_t id;
  Span entry, item;
  while (span_next(&head, &id, &entry)) {
    if (id != ID_SEEK) continue;
    uint64_t target = 0;
    int64_t position = -1;
    while (span_next(&entry, &id, &item)) {
      if (id == ID_SEEK_ID) target = span_uint(&item);
      if (id == ID_SEEK_POSITION) position = (int64_t)span_uint(&item);
    }
    if (target == ID_CUES && position >= 0) {
      m->cues_position = m->segment_start + position;
    }
  }
}

static void parse_info(Matroska *m, Span info) {
  uint32_t id;
  Span item;
  while (span_next(&info, &id, &item)) {
    if (id == ID_TIMESTAMP_SCALE && span_uint(&item) > 0) {
      m->timestamp_scale = span_uint(&item);
    }
    if (id == ID_DURATION) m->raw_duration = span_float(&item);
  }
}

// Finds the first cluster after the given position, which skips damaged areas.
static int64_t find_cluster(Matroska *m, int64_t from) {
  static const uint8_t pattern[4] = {0x1F, 0x43, 0xB6, 0x75};
  uint8_t chunk[4096 + 3];
  size_t kept = 0;
  m->reader.position = from;
  while (!demux_cancelled(&m->base)) {
    size_t got = reader_read(&m->reader, chunk + kept, 4096);
    size_t total = kept + got;
    for (size_t i = 0; i + 4 <= total; i++) {
      if (memcmp(chunk + i, pattern, 4) == 0) {
        return m->reader.position - (int64_t)(total - i);
      }
    }
    if (got == 0) return -1;
    kept = total < 3 ? total : 3;
    memmove(chunk, chunk + total - kept, kept);
  }
  return -1;
}

static bool cluster_time_at(Matroska *m, int64_t position, int64_t *time) {
  uint32_t id;
  int64_t size;
  m->reader.position = position;
  if (!next_element(m, &id, &size) || id != ID_CLUSTER) return false;
  for (int i = 0; i < 4; i++) {
    if (!next_element(m, &id, &size) || size > MAX_BLOCK_SIZE) return false;
    if (id == ID_TIMESTAMP) {
      uint8_t bytes[8];
      if (size > 8 || reader_read(&m->reader, bytes, (size_t)size) != (size_t)size) {
        return false;
      }
      Span s = {bytes, (size_t)size, 0};
      *time = (int64_t)span_uint(&s);
      return true;
    }
    m->reader.position += size;
  }
  return false;
}

static int matroska_read(Demuxer *base, AccessUnit *au) {
  Matroska *m = (Matroska *)base;
  access_unit_clear(au);
  while (!demux_cancelled(base)) {
    int64_t start = m->reader.position;
    if (start >= m->segment_end) return 0;
    uint32_t id;
    int64_t size;
    if (!next_element(m, &id, &size)) {
      int64_t next = find_cluster(m, start + 1);
      if (next < 0) return 0;
      m->reader.position = next;
      continue;
    }
    if (id == ID_CLUSTER || id == ID_BLOCK_GROUP || id == ID_SEGMENT) continue;
    if (size > m->reader.file_size - m->reader.position) {
      int64_t next = find_cluster(m, start + 1);
      if (next < 0) return 0;
      m->reader.position = next;
      continue;
    }
    int64_t end = m->reader.position + size;
    if (id == ID_TIMESTAMP && size <= 8) {
      uint8_t bytes[8];
      reader_read(&m->reader, bytes, (size_t)size);
      Span s = {bytes, (size_t)size, 0};
      m->cluster_time = (int64_t)span_uint(&s);
    } else if ((id == ID_SIMPLE_BLOCK || id == ID_BLOCK) && size <= MAX_BLOCK_SIZE) {
      uint8_t head[12];
      size_t got = reader_read(&m->reader, head,
                               size < (int64_t)sizeof head ? (size_t)size : sizeof head);
      Span s = {head, got, 0};
      uint64_t track;
      bool ours = span_vint(&s, false, &track) && track == m->track &&
                  s.position + 3 <= got && (head[s.position + 2] & 0x06) == 0;
      if (ours) {
        int16_t relative =
            (int16_t)((uint16_t)head[s.position] << 8 | head[s.position + 1]);
        size_t payload = (size_t)size - s.position - 3;
        m->reader.position = end - (int64_t)payload;
        m->block.size = 0;
        if (!buffer_append(&m->block, m->stripped_header.data,
                           m->stripped_header.size) ||
            !buffer_reserve(&m->block, m->block.size + payload)) {
          return 0;
        }
        m->block.size += reader_read(&m->reader, m->block.data + m->block.size, payload);
        m->reader.position = end;

        au->pts_us = to_us(m, m->cluster_time + relative);
        size_t position = 0;
        size_t prefix = (size_t)m->nal_length_size;
        while (position + prefix <= m->block.size) {
          size_t length = 0;
          for (size_t i = 0; i < prefix; i++) {
            length = length << 8 | m->block.data[position + i];
          }
          position += prefix;
          if (length > m->block.size - position) break;
          if (!access_unit_add_nal(au, m->block.data + position, length)) return 0;
          position += length;
        }
        if (au->nal_count > 0) return 1;
        continue;
      }
    }
    m->reader.position = end;
  }
  return 0;
}

static bool matroska_seek(Demuxer *base, int64_t pts_us) {
  Matroska *m = (Matroska *)base;
  m->cluster_time = 0;
  if (m->cue_count > 0) {
    size_t low = 0, high = m->cue_count;
    while (high - low > 1) {
      size_t middle = (low + high) / 2;
      if (m->cues[middle].time_us <= pts_us) low = middle;
      else high = middle;
    }
    m->reader.position =
        m->cues[low].time_us <= pts_us ? m->cues[low].position : m->first_cluster;
    return true;
  }
  // Without an index, does a binary search over the cluster times.
  int64_t low = m->first_cluster, high = m->segment_end;
  while (high - low > ((int64_t)1 << 20) && !demux_cancelled(base)) {
    int64_t cluster = find_cluster(m, low + (high - low) / 2);
    int64_t time;
    if (cluster < 0 || cluster >= high) {
      high = low + (high - low) / 2;
    } else if (cluster_time_at(m, cluster, &time) && to_us(m, time) <= pts_us) {
      low = cluster;
    } else {
      high = low + (high - low) / 2;
    }
  }
  m->reader.position = low;
  return true;
}

static void matroska_close(Demuxer *base) {
  Matroska *m = (Matroska *)base;
  reader_close(&m->reader);
  access_unit_free(&base->parameter_sets);
  buffer_free(&m->stripped_header);
  buffer_free(&m->block);
  free(m->cues);
  free(m);
}

static bool parse_headers(Matroska *m) {
  uint32_t id;
  int64_t size;
  if (!next_element(m, &id, &size) || id != ID_EBML || size > MAX_HEADER_SIZE) {
    return false;
  }
  m->reader.position += size;
  do {
    if (!next_element(m, &id, &size)) return false;
    if (id != ID_SEGMENT) {
      if (size > m->reader.file_size) return false;
      m->reader.position += size;
    }
  } while (id != ID_SEGMENT);
  m->segment_start = m->reader.position;
  m->segment_end = size > m->reader.file_size - m->segment_start
                       ? m->reader.file_size
                       : m->segment_start + size;

  Buffer content = {0};
  Buffer cues = {0};
  while (next_element(m, &id, &size) && id != ID_CLUSTER) {
    if (size > m->reader.file_size - m->reader.position) break;
    int64_t end = m->reader.position + size;
    if (id == ID_INFO || id == ID_TRACKS || id == ID_SEEK_HEAD) {
      if (!read_content(m, size, &content)) break;
      Span s = {content.data, content.size, 0};
      if (id == ID_INFO) parse_info(m, s);
      if (id == ID_SEEK_HEAD) parse_seek_head(m, s);
      if (id == ID_TRACKS) {
        Span entry;
        while (span_next(&s, &id, &entry)) {
          if (id == ID_TRACK_ENTRY) parse_track(m, entry);
        }
      }
    } else if (id == ID_CUES) {
      read_content(m, size, &cues);
    }
    m->reader.position = end;
  }
  buffer_free(&content);
  if (m->track == 0) {
    buffer_free(&cues);
    return false;
  }
  m->first_cluster = find_cluster(m, m->segment_start);
  if (cues.size == 0 && m->cues_position > 0) {
    m->reader.position = m->cues_position;
    if (next_element(m, &id, &size) && id == ID_CUES) read_content(m, size, &cues);
  }
  parse_cues(m, (Span){cues.data, cues.size, 0});
  buffer_free(&cues);
  return m->first_cluster >= 0;
}

Demuxer *demux_open_matroska(const char *path, atomic_bool *cancelled) {
  Matroska *m = calloc(1, sizeof *m);
  if (!m) return NULL;
  m->timestamp_scale = 1000000;
  m->base = (Demuxer){
      .stereo_mode = -1,
      .cancelled = cancelled,
      .read = matroska_read,
      .seek = matroska_seek,
      .close = matroska_close,
  };
  if (!reader_open(&m->reader, path) || !parse_headers(m)) {
    matroska_close(&m->base);
    return NULL;
  }
  int64_t time = 0;
  if (cluster_time_at(m, m->first_cluster, &time)) m->base.start_us = to_us(m, time);
  if (m->raw_duration > 0) {
    m->base.duration_us =
        (int64_t)(m->raw_duration * (double)m->timestamp_scale / 1000.0);
  } else {
    // If no duration is given, the time of the last cluster is used.
    int64_t from = m->segment_end - ((int64_t)32 << 20);
    int64_t cluster = find_cluster(m, from > m->first_cluster ? from : m->first_cluster);
    while (cluster >= 0) {
      if (cluster_time_at(m, cluster, &time)) {
        m->base.duration_us = to_us(m, time) - m->base.start_us;
        m->base.duration_excludes_last = true;
      }
      cluster = find_cluster(m, cluster + 4);
    }
  }
  m->reader.position = m->first_cluster;
  return &m->base;
}
