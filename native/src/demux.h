// Parsers that read the video packets of both eyes in an MVC (Blu-ray 3D)
// stream.
#ifndef THREEDIFY_DEMUX_H
#define THREEDIFY_DEMUX_H

#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

// ---- Growable memory ---------------------------------------------------------

typedef struct {
  uint8_t *data;
  size_t size;
  size_t capacity;
} Buffer;

bool buffer_reserve(Buffer *b, size_t capacity);
bool buffer_append(Buffer *b, const void *data, size_t size);
void buffer_free(Buffer *b);

// ---- Buffered file reading ---------------------------------------------------

typedef struct {
  FILE *file;
  uint8_t *buffer;
  int64_t buffer_start;
  size_t buffer_size;
  int64_t position;
  int64_t file_size;
} Reader;

bool reader_open(Reader *r, const char *path);
void reader_close(Reader *r);
size_t reader_read(Reader *r, void *target, size_t size);

// ---- Shared interface --------------------------------------------------------

typedef struct {
  size_t offset;
  size_t size;
} NalRange;

// All NAL units of one moment: the base eye first, then the dependent eye.
typedef struct {
  int64_t pts_us;
  Buffer data;
  NalRange *nals;
  size_t nal_count;
  size_t nal_capacity;
} AccessUnit;

void access_unit_clear(AccessUnit *au);
void access_unit_free(AccessUnit *au);
bool access_unit_add_nal(AccessUnit *au, const uint8_t *nal, size_t size);
bool access_unit_add_annexb(AccessUnit *au, const uint8_t *data, size_t size);

typedef struct Demuxer Demuxer;
struct Demuxer {
  double fps;           // 0 if the file doesn't say
  int64_t start_us;     // The moment mpv treats as zero
  int64_t duration_us;  // 0 if unknown
  bool duration_excludes_last;  // Duration runs up to the start of the last frame
  int stereo_mode;      // Matroska StereoMode, or -1 if missing
  int64_t seek_margin_us;
  AccessUnit parameter_sets;
  atomic_bool *cancelled;

  // 1: read, 0: end of file
  int (*read)(Demuxer *, AccessUnit *);
  // Moves to a place at or before the target where decoding can start.
  bool (*seek)(Demuxer *, int64_t pts_us);
  void (*close)(Demuxer *);
};

Demuxer *demux_open_matroska(const char *path, atomic_bool *cancelled);
Demuxer *demux_open_transport_stream(const char *path, atomic_bool *cancelled);
Demuxer *demux_open(const char *path, atomic_bool *cancelled);

static inline bool demux_cancelled(const Demuxer *d) {
  return d->cancelled && atomic_load(d->cancelled);
}

#endif
