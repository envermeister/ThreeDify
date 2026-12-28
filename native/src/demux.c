#define _FILE_OFFSET_BITS 64

#include "demux.h"

#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#include <windows.h>
#define seek_file _fseeki64
#define tell_file _ftelli64
#else
#define seek_file fseeko
#define tell_file ftello
#endif

#define READER_BUFFER_SIZE ((size_t)1 << 20)

bool buffer_reserve(Buffer *b, size_t capacity) {
  if (capacity <= b->capacity) return true;
  size_t grown = b->capacity ? b->capacity : 4096;
  while (grown < capacity) grown *= 2;
  uint8_t *data = realloc(b->data, grown);
  if (!data) return false;
  b->data = data;
  b->capacity = grown;
  return true;
}

bool buffer_append(Buffer *b, const void *data, size_t size) {
  if (size == 0) return true;
  if (!buffer_reserve(b, b->size + size)) return false;
  memcpy(b->data + b->size, data, size);
  b->size += size;
  return true;
}

void buffer_free(Buffer *b) {
  free(b->data);
  *b = (Buffer){0};
}

static FILE *open_utf8(const char *path) {
#ifdef _WIN32
  int length = MultiByteToWideChar(CP_UTF8, 0, path, -1, NULL, 0);
  wchar_t *wide = malloc(sizeof(wchar_t) * (size_t)length);
  if (!wide) return NULL;
  MultiByteToWideChar(CP_UTF8, 0, path, -1, wide, length);
  FILE *file = _wfopen(wide, L"rb");
  free(wide);
  return file;
#else
  return fopen(path, "rb");
#endif
}

bool reader_open(Reader *r, const char *path) {
  *r = (Reader){0};
  r->file = open_utf8(path);
  if (!r->file) return false;
  setvbuf(r->file, NULL, _IONBF, 0);
  r->buffer = malloc(READER_BUFFER_SIZE);
  if (!r->buffer || seek_file(r->file, 0, SEEK_END) != 0) {
    reader_close(r);
    return false;
  }
  r->file_size = tell_file(r->file);
  return r->file_size > 0;
}

void reader_close(Reader *r) {
  if (r->file) fclose(r->file);
  free(r->buffer);
  *r = (Reader){0};
}

size_t reader_read(Reader *r, void *target, size_t size) {
  uint8_t *out = target;
  size_t done = 0;
  while (done < size) {
    int64_t inside = r->position - r->buffer_start;
    if (inside < 0 || inside >= (int64_t)r->buffer_size) {
      if (r->position < 0 || r->position >= r->file_size) break;
      if (seek_file(r->file, r->position, SEEK_SET) != 0) break;
      r->buffer_start = r->position;
      r->buffer_size = fread(r->buffer, 1, READER_BUFFER_SIZE, r->file);
      if (r->buffer_size == 0) break;
      inside = 0;
    }
    size_t chunk = r->buffer_size - (size_t)inside;
    if (chunk > size - done) chunk = size - done;
    memcpy(out + done, r->buffer + inside, chunk);
    done += chunk;
    r->position += (int64_t)chunk;
  }
  return done;
}

void access_unit_clear(AccessUnit *au) {
  au->data.size = 0;
  au->nal_count = 0;
  au->pts_us = 0;
}

void access_unit_free(AccessUnit *au) {
  buffer_free(&au->data);
  free(au->nals);
  *au = (AccessUnit){0};
}

bool access_unit_add_nal(AccessUnit *au, const uint8_t *nal, size_t size) {
  if (size == 0) return true;
  if (au->nal_count == au->nal_capacity) {
    size_t capacity = au->nal_capacity ? au->nal_capacity * 2 : 32;
    NalRange *nals = realloc(au->nals, capacity * sizeof(NalRange));
    if (!nals) return false;
    au->nals = nals;
    au->nal_capacity = capacity;
  }
  size_t offset = au->data.size;
  if (!buffer_append(&au->data, nal, size)) return false;
  au->nals[au->nal_count++] = (NalRange){offset, size};
  return true;
}

static size_t find_start_code(const uint8_t *data, size_t from, size_t size) {
  for (size_t i = from; i + 3 <= size; i++) {
    const uint8_t *zero = memchr(data + i, 0, size - i - 2);
    if (!zero) return size;
    i = (size_t)(zero - data);
    if (data[i + 1] == 0 && data[i + 2] == 1) return i;
  }
  return size;
}

bool access_unit_add_annexb(AccessUnit *au, const uint8_t *data, size_t size) {
  size_t start = find_start_code(data, 0, size);
  while (start < size) {
    size_t begin = start + 3;
    size_t next = find_start_code(data, begin, size);
    size_t end = next;
    while (end > begin && data[end - 1] == 0) end--;
    if (!access_unit_add_nal(au, data + begin, end - begin)) return false;
    start = next;
  }
  return true;
}

Demuxer *demux_open(const char *path, atomic_bool *cancelled) {
  Demuxer *d = demux_open_matroska(path, cancelled);
  return d ? d : demux_open_transport_stream(path, cancelled);
}
