// Command line tool to test the native MVC layer without the app.
//   mvc_tool probe <file>           prints information
//   mvc_tool dump <file> <output>   writes the virtual Matroska file to disk
//   mvc_tool seek <file>            compares random reads with sequential ones
//   mvc_tool bench <file>           measures decoding speed
//   mvc_tool order <stream.264>     prints the access units in display order
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "../src/demux.h"
#include "../src/mvc_stream.h"
#include "../third_party/edge264mvc/edge264mvc.h"

static double now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

static MvcStreamCallbacks open_stream(const char *path) {
  char uri[4096];
  snprintf(uri, sizeof uri, "mvc3d://%s", path);
  MvcStreamCallbacks cb = {0};
  double start = now();
  if (mvc_stream_open(NULL, uri, &cb) != 0) {
    fprintf(stderr, "cannot open: %s\n", path);
    exit(1);
  }
  fprintf(stderr, "opened in %.0f ms, virtual size %.1f MB\n", (now() - start) * 1e3,
          (double)cb.size_fn(cb.cookie) / 1e6);
  return cb;
}

static void read_all(MvcStreamCallbacks *cb, int64_t offset, uint8_t *out, size_t size) {
  if (cb->seek_fn(cb->cookie, offset) != offset) exit(2);
  while (size > 0) {
    int64_t got = cb->read_fn(cb->cookie, (char *)out, size);
    if (got <= 0) {
      fprintf(stderr, "read error at %lld\n", (long long)offset);
      exit(2);
    }
    out += got;
    size -= (size_t)got;
  }
}

static uint64_t hash(const uint8_t *data, size_t size) {
  uint64_t h = 1469598103934665603u;
  for (size_t i = 0; i + 8 <= size; i += 8) {
    uint64_t word;
    memcpy(&word, data + i, 8);
    h = (h ^ word) * 1099511628211u;
    h ^= h >> 29;
  }
  return h;
}

static int command_order(const char *path) {
  FILE *f = fopen(path, "rb");
  fseek(f, 0, SEEK_END);
  size_t size = (size_t)ftell(f);
  rewind(f);
  uint8_t *data = malloc(size);
  if (fread(data, 1, size, f) != size) return 1;
  Edge264MvcDecoder *dec;
  edge264mvc_open(&dec, NULL);
  int64_t unit = -1;
  Edge264MvcFrame frame;
  size_t position = edge264mvc_find_start_code(data, size);
  while (position < size) {
    size_t start = position + 3;
    size_t next = start + edge264mvc_find_start_code(data + start, size - start);
    int type = data[start] & 0x1F;
    if ((type == 1 || type == 5) && data[start + 1] & 0x80) unit++;
    while (edge264mvc_send_nal(dec, data + start, next - start, unit, 0) == EDGE264MVC_AGAIN) {
      while (edge264mvc_receive_frame(dec, &frame) == EDGE264MVC_OK) {
        printf("%lld\n", (long long)frame.views[0].pts);
        edge264mvc_release_frame(dec, &frame);
      }
    }
    position = next;
  }
  edge264mvc_send_end(dec);
  while (edge264mvc_receive_frame(dec, &frame) == EDGE264MVC_OK) {
    printf("%lld\n", (long long)frame.views[0].pts);
    edge264mvc_release_frame(dec, &frame);
  }
  edge264mvc_close(&dec);
  free(data);
  return 0;
}

int main(int argc, char **argv) {
  if (argc < 3) return 1;
  if (strcmp(argv[1], "order") == 0) return command_order(argv[2]);
  if (strcmp(argv[1], "probe") == 0) {
    MvcInfo info;
    double start = now();
    int ok = mvc_probe(argv[2], &info);
    printf("supported=%d mvc=%d stereo_mode=%d fps=%.3f duration=%.2f (%.0f ms)\n", ok,
           info.has_mvc, info.stereo_mode, info.fps, info.duration, (now() - start) * 1e3);
    return 0;
  }
  MvcStreamCallbacks cb = open_stream(argv[2]);
  int64_t size = cb.size_fn(cb.cookie);
  size_t chunk = 1 << 20;
  uint8_t *buffer = malloc(chunk);
  if (strcmp(argv[1], "dump") == 0 || strcmp(argv[1], "bench") == 0) {
    FILE *out = argc > 3 ? fopen(argv[3], "wb") : NULL;
    double start = now();
    int64_t got, total = 0;
    while ((got = cb.read_fn(cb.cookie, (char *)buffer, chunk)) > 0) {
      if (out) fwrite(buffer, 1, (size_t)got, out);
      total += got;
    }
    if (out) fclose(out);
    printf("read %lld / %lld bytes, %.2f s\n", (long long)total, (long long)size,
           now() - start);
    if (total != size) return 2;
  } else if (strcmp(argv[1], "seek") == 0) {
    int64_t blocks = size / (int64_t)chunk;
    uint64_t *expected = malloc((size_t)blocks * sizeof *expected);
    for (int64_t i = 0; i < blocks; i++) {
      read_all(&cb, i * (int64_t)chunk, buffer, chunk);
      expected[i] = hash(buffer, chunk);
    }
    srand(42);
    double start = now(), slowest = 0;
    int rounds = 60, wrong = 0;
    for (int i = 0; i < rounds; i++) {
      int64_t block = (int64_t)((double)rand() / RAND_MAX * (double)(blocks - 1));
      double before = now();
      read_all(&cb, block * (int64_t)chunk, buffer, chunk);
      if (now() - before > slowest) slowest = now() - before;
      if (hash(buffer, chunk) != expected[block]) {
        fprintf(stderr, "mismatch at %.2f%% of the file\n", 100.0 * (double)block / (double)blocks);
        wrong++;
      }
    }
    printf("%d random reads, %d different, average %.0f ms, slowest %.0f ms\n", rounds,
           wrong, (now() - start) * 1e3 / rounds, slowest * 1e3);
    free(expected);
    if (wrong) return 3;
  }
  free(buffer);
  cb.close_fn(cb.cookie);
  return 0;
}
