// MVC (Blu-ray 3D) akışındaki iki gözün video paketlerini okuyan ayrıştırıcılar.
#ifndef THREEDIFY_DEMUX_H
#define THREEDIFY_DEMUX_H

#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

// ---- Büyüyebilen bellek ------------------------------------------------------

typedef struct {
  uint8_t *data;
  size_t size;
  size_t capacity;
} Buffer;

bool buffer_reserve(Buffer *b, size_t capacity);
bool buffer_append(Buffer *b, const void *data, size_t size);
void buffer_free(Buffer *b);

// ---- Tamponlu dosya okuma ----------------------------------------------------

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

// ---- Ortak arayüz ------------------------------------------------------------

typedef struct {
  size_t offset;
  size_t size;
} NalRange;

// Aynı ana ait bütün NAL birimleri: önce temel göz, sonra bağımlı göz.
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
  double fps;           // Dosyada yazmıyorsa 0
  int64_t start_us;     // mpv'nin sıfır kabul ettiği an
  int64_t duration_us;  // Bilinmiyorsa 0
  bool duration_excludes_last;  // Süre, son karenin başlangıcına kadar
  int stereo_mode;      // Matroska StereoMode; yoksa -1
  int64_t seek_margin_us;
  AccessUnit parameter_sets;
  atomic_bool *cancelled;

  // 1: okundu, 0: dosya bitti
  int (*read)(Demuxer *, AccessUnit *);
  // Hedefte ya da öncesinde çözmeye başlanabilecek bir yere gider.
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
