#include <stdlib.h>
#include <string.h>

#include "demux.h"

#define TS_PACKET 188
#define STREAM_TYPE_AVC 0x1B
#define STREAM_TYPE_MVC 0x20
#define NO_PTS INT64_MIN
#define MAX_QUEUED_BYTES ((size_t)192 << 20)
#define OPEN_SCAN_BYTES ((int64_t)64 << 20)

typedef struct Packet {
  struct Packet *next;
  int64_t pts;
  size_t size;
  uint8_t data[];
} Packet;

typedef struct {
  int pid;
  bool active;
  int64_t pts;
  Buffer data;
  Packet *head;
  Packet *tail;
} Stream;

// In an SSIF file the base and dependent eyes alternate in large blocks;
// packets of the same moment wait in a queue and are paired by PTS.
typedef struct {
  Demuxer base;
  Reader reader;
  int packet_size;
  int64_t first_packet;
  int pmt_pid;
  Stream streams[2];
  size_t queued_bytes;
  int64_t reference_pts;
  bool ended;
  bool resync;  // After a seek: waiting for the first GOP start with both eyes
} Transport;

static void stream_clear(Transport *t, Stream *s) {
  while (s->head) {
    Packet *next = s->head->next;
    t->queued_bytes -= s->head->size;
    free(s->head);
    s->head = next;
  }
  s->tail = NULL;
  s->active = false;
  s->data.size = 0;
}

static void stream_pop(Transport *t, Stream *s) {
  Packet *packet = s->head;
  s->head = packet->next;
  if (!s->head) s->tail = NULL;
  t->queued_bytes -= packet->size;
  free(packet);
}

static void stream_finish(Transport *t, Stream *s) {
  if (s->active && s->data.size > 0 && s->pts != NO_PTS) {
    Packet *packet = malloc(sizeof *packet + s->data.size);
    if (packet) {
      packet->next = NULL;
      packet->pts = s->pts;
      packet->size = s->data.size;
      memcpy(packet->data, s->data.data, s->data.size);
      if (s->tail) s->tail->next = packet;
      else s->head = packet;
      s->tail = packet;
      t->queued_bytes += packet->size;
    }
  }
  s->active = false;
  s->data.size = 0;
}

// Stays continuous even when the 33-bit counter overflows.
static int64_t unwrap(const Transport *t, int64_t pts) {
  if (t->reference_pts == NO_PTS) return pts;
  int64_t difference = (pts - t->reference_pts) & (((int64_t)1 << 33) - 1);
  if (difference >= (int64_t)1 << 32) difference -= (int64_t)1 << 33;
  return t->reference_pts + difference;
}

static int64_t ticks_to_us(int64_t ticks) { return ticks * 100 / 9; }

static int64_t parse_pes_pts(const uint8_t *p, size_t size, size_t *header) {
  if (size < 9 || p[0] || p[1] || p[2] != 1) return NO_PTS;
  *header = 9 + (size_t)p[8];
  if (!(p[7] & 0x80) || size < 14) return NO_PTS;
  return (int64_t)(p[9] >> 1 & 7) << 30 | (int64_t)p[10] << 22 |
         (int64_t)(p[11] >> 1) << 15 | (int64_t)p[12] << 7 | p[13] >> 1;
}

static void parse_section(Transport *t, int pid, const uint8_t *p, size_t size) {
  if (size < 1 || (size_t)p[0] + 1 > size) return;
  size -= (size_t)p[0] + 1;
  p += (size_t)p[0] + 1;
  if (size < 12) return;
  size_t length = ((size_t)(p[1] & 0x0F) << 8 | p[2]) + 3;
  if (length > size) length = size;
  if (length < 16) return;
  size_t end = length - 4;
  if (pid == 0 && p[0] == 0) {
    for (size_t i = 8; i + 4 <= end; i += 4) {
      int program = p[i] << 8 | p[i + 1];
      if (program != 0) {
        t->pmt_pid = (p[i + 2] & 0x1F) << 8 | p[i + 3];
        return;
      }
    }
  } else if (pid == t->pmt_pid && p[0] == 2) {
    size_t i = 12 + ((size_t)(p[10] & 0x0F) << 8 | p[11]);
    while (i + 5 <= end) {
      int type = p[i];
      int stream = (p[i + 1] & 0x1F) << 8 | p[i + 2];
      if (type == STREAM_TYPE_AVC && t->streams[0].pid < 0) t->streams[0].pid = stream;
      if (type == STREAM_TYPE_MVC && t->streams[1].pid < 0) t->streams[1].pid = stream;
      i += 5 + ((size_t)(p[i + 3] & 0x0F) << 8 | p[i + 4]);
    }
  }
}

typedef struct {
  int pid;
  bool starts_unit;
  const uint8_t *payload;
  size_t size;
} TsPacket;

static bool next_packet(Transport *t, uint8_t *raw, TsPacket *out) {
  size_t extra = t->packet_size == 192 ? 4 : 0;
  for (;;) {
    if (demux_cancelled(&t->base)) return false;
    if (reader_read(&t->reader, raw, (size_t)t->packet_size) != (size_t)t->packet_size) {
      return false;
    }
    const uint8_t *p = raw + extra;
    if (p[0] != 0x47) {
      // Sync lost: move one byte forward and try again.
      t->reader.position -= t->packet_size - 1;
      continue;
    }
    size_t offset = 4;
    if (p[3] & 0x20) offset += 1 + (size_t)p[4];
    if (!(p[3] & 0x10) || offset >= TS_PACKET) continue;
    out->pid = (p[1] & 0x1F) << 8 | p[2];
    out->starts_unit = p[1] & 0x40;
    out->payload = p + offset;
    out->size = TS_PACKET - offset;
    return true;
  }
}

static bool pump(Transport *t) {
  uint8_t raw[204];
  TsPacket packet;
  if (!next_packet(t, raw, &packet)) return false;
  if (packet.pid == 0 || packet.pid == t->pmt_pid) {
    if (packet.starts_unit) {
      parse_section(t, packet.pid, packet.payload, packet.size);
    }
    return true;
  }
  for (int i = 0; i < 2; i++) {
    Stream *s = &t->streams[i];
    if (s->pid != packet.pid) continue;
    if (packet.starts_unit) {
      stream_finish(t, s);
      size_t header = 0;
      int64_t pts = parse_pes_pts(packet.payload, packet.size, &header);
      if (header == 0 || header > packet.size) return true;
      s->active = true;
      s->pts = pts == NO_PTS ? NO_PTS : unwrap(t, pts);
      buffer_append(&s->data, packet.payload + header, packet.size - header);
    } else if (s->active) {
      buffer_append(&s->data, packet.payload, packet.size);
    }
  }
  return true;
}

static Packet *find_match(const Stream *dependent, int64_t pts) {
  for (Packet *p = dependent->head; p; p = p->next) {
    if (p->pts == pts) return p;
  }
  return NULL;
}

// On Blu-ray every GOP starts with an SPS.
static bool starts_gop(const Packet *p) {
  for (size_t i = 0; i + 4 <= p->size && i < 512; i++) {
    if (p->data[i] == 0 && p->data[i + 1] == 0 && p->data[i + 2] == 1 &&
        (p->data[i + 3] & 0x1F) == 7) {
      return true;
    }
  }
  return false;
}

static int transport_read(Demuxer *base, AccessUnit *au) {
  Transport *t = (Transport *)base;
  Stream *main = &t->streams[0], *dependent = &t->streams[1];
  access_unit_clear(au);
  for (;;) {
    if (main->head) {
      Packet *match = NULL;
      bool ready = dependent->pid < 0 || t->ended || t->queued_bytes > MAX_QUEUED_BYTES;
      if (dependent->pid >= 0) {
        match = find_match(dependent, main->head->pts);
        // If the dependent eye is over a second ahead, its pair will never
        // come.
        bool passed = dependent->tail && dependent->tail->pts > main->head->pts + 90000;
        ready = ready || match || passed;
      }
      if (ready && t->resync) {
        if (!starts_gop(main->head) || (dependent->pid >= 0 && !match)) {
          stream_pop(t, main);
          continue;
        }
        t->resync = false;
      }
      if (ready) {
        au->pts_us = ticks_to_us(main->head->pts);
        access_unit_add_annexb(au, main->head->data, main->head->size);
        stream_pop(t, main);
        if (match) {
          access_unit_add_annexb(au, match->data, match->size);
          while (dependent->head != match) stream_pop(t, dependent);
          stream_pop(t, dependent);
        }
        if (au->nal_count > 0) return 1;
        continue;
      }
    } else if (t->ended) {
      return 0;
    }
    if (!pump(t)) {
      if (demux_cancelled(base)) return 0;
      stream_finish(t, main);
      stream_finish(t, dependent);
      t->ended = true;
    }
  }
}

static void restart_at(Transport *t, int64_t position) {
  for (int i = 0; i < 2; i++) stream_clear(t, &t->streams[i]);
  t->ended = false;
  t->resync = position > t->first_packet;
  int64_t packets = (position - t->first_packet) / t->packet_size;
  t->reader.position = t->first_packet + (packets > 0 ? packets : 0) * t->packet_size;
}

// The base eye's first PTS after the given position.
static int64_t pts_after(Transport *t, int64_t position, int64_t limit) {
  uint8_t raw[204];
  TsPacket packet;
  restart_at(t, position);
  while (t->reader.position < limit && next_packet(t, raw, &packet)) {
    if (packet.pid != t->streams[0].pid || !packet.starts_unit) continue;
    size_t header;
    int64_t pts = parse_pes_pts(packet.payload, packet.size, &header);
    if (pts != NO_PTS) return unwrap(t, pts);
  }
  return NO_PTS;
}

static bool transport_seek(Demuxer *base, int64_t pts_us) {
  Transport *t = (Transport *)base;
  int64_t low = t->first_packet, high = t->reader.file_size;
  if (pts_us <= base->start_us) high = low;
  while (high - low > ((int64_t)1 << 20) && !demux_cancelled(base)) {
    int64_t middle = low + (high - low) / 2;
    int64_t pts = pts_after(t, middle, high);
    if (pts != NO_PTS && ticks_to_us(pts) <= pts_us) low = middle;
    else high = middle;
  }
  restart_at(t, low);
  return true;
}

static void transport_close(Demuxer *base) {
  Transport *t = (Transport *)base;
  for (int i = 0; i < 2; i++) {
    stream_clear(t, &t->streams[i]);
    buffer_free(&t->streams[i].data);
  }
  reader_close(&t->reader);
  access_unit_free(&base->parameter_sets);
  free(t);
}

static bool detect_packets(Transport *t) {
  static const int sizes[] = {192, 188, 204};
  uint8_t head[8192];
  size_t got = reader_read(&t->reader, head, sizeof head);
  for (int k = 0; k < 3; k++) {
    int size = sizes[k];
    for (int offset = 0; offset < size; offset++) {
      int hits = 0;
      for (size_t i = (size_t)offset; i < got; i += (size_t)size) {
        if (head[i] != 0x47) break;
        hits++;
      }
      if (hits >= 16) {
        t->packet_size = size;
        t->first_packet = offset - (size == 192 ? 4 : 0);
        return t->first_packet >= 0;
      }
    }
  }
  return false;
}

static int64_t last_pts(Transport *t) {
  // An SSIF may end with the dependent eye only; look further and further back.
  for (int64_t span = (int64_t)4 << 20; ; span *= 4) {
    int64_t from = t->reader.file_size - span;
    bool whole = from <= t->first_packet;
    int64_t latest = NO_PTS, previous = NO_PTS;
    uint8_t raw[204];
    TsPacket packet;
    restart_at(t, whole ? t->first_packet : from);
    while (next_packet(t, raw, &packet)) {
      if (packet.pid != t->streams[0].pid || !packet.starts_unit) continue;
      size_t header;
      int64_t pts = parse_pes_pts(packet.payload, packet.size, &header);
      if (pts == NO_PTS) continue;
      pts = unwrap(t, pts);
      // Don't let a damaged timestamp stretch the duration by hours.
      bool plausible = previous != NO_PTS && llabs(pts - previous) < 10 * 90000;
      previous = pts;
      if (plausible && (latest == NO_PTS || pts > latest)) latest = pts;
    }
    if (latest != NO_PTS || whole || span >= (int64_t)256 << 20) return latest;
  }
}

Demuxer *demux_open_transport_stream(const char *path, atomic_bool *cancelled) {
  Transport *t = calloc(1, sizeof *t);
  if (!t) return NULL;
  t->base = (Demuxer){
      .stereo_mode = -1,
      .seek_margin_us = 2500000,
      .duration_excludes_last = true,
      .cancelled = cancelled,
      .read = transport_read,
      .seek = transport_seek,
      .close = transport_close,
  };
  t->pmt_pid = -1;
  t->reference_pts = NO_PTS;
  t->streams[0].pid = t->streams[1].pid = -1;
  if (!reader_open(&t->reader, path) || !detect_packets(t)) goto fail;

  // The list of streams and the earliest PTS, where mpv starts its clock.
  t->reader.position = t->first_packet;
  uint8_t raw[204];
  TsPacket packet;
  int64_t first_video = -1;
  int64_t earliest = NO_PTS;
  while (t->reader.position < OPEN_SCAN_BYTES && next_packet(t, raw, &packet)) {
    if (packet.pid == 0 || packet.pid == t->pmt_pid) {
      if (packet.starts_unit) parse_section(t, packet.pid, packet.payload, packet.size);
      continue;
    }
    if (packet.starts_unit) {
      size_t header;
      int64_t pts = parse_pes_pts(packet.payload, packet.size, &header);
      if (pts != NO_PTS) {
        if (t->reference_pts == NO_PTS) t->reference_pts = pts;
        pts = unwrap(t, pts);
        if (earliest == NO_PTS || pts < earliest) earliest = pts;
        if (packet.pid == t->streams[0].pid && first_video < 0) {
          first_video = t->reader.position;
        }
      }
    }
    // An SSIF starts with the dependent eye; if it hasn't appeared by now, it
    // most likely doesn't exist.
    int64_t margin = (int64_t)(t->streams[1].pid >= 0 ? 2 : 8) << 20;
    if (first_video >= 0 && t->reader.position > first_video + margin) break;
  }
  if (t->streams[0].pid < 0 || earliest == NO_PTS) goto fail;
  t->base.start_us = ticks_to_us(earliest);
  int64_t last = last_pts(t);
  if (last != NO_PTS) t->base.duration_us = ticks_to_us(last - earliest);
  restart_at(t, t->first_packet);
  return &t->base;

fail:
  transport_close(&t->base);
  return NULL;
}
