// Serves MVC (Blu-ray 3D) video as a virtual file that mpv can read.
#ifndef THREEDIFY_MVC_STREAM_H
#define THREEDIFY_MVC_STREAM_H

#include <stdint.h>

#ifdef _WIN32
#define MVC_API __declspec(dllexport)
#else
#define MVC_API __attribute__((visibility("default")))
#endif

typedef struct {
  int32_t has_mvc;
  // The Matroska StereoMode value, or -1 if the file has none
  int32_t stereo_mode;
  double fps;
  double duration;
} MvcInfo;

// Has the same layout as libmpv's mpv_stream_cb_info (stream_cb.h).
typedef struct {
  void *cookie;
  int64_t (*read_fn)(void *cookie, char *buf, uint64_t nbytes);
  int64_t (*seek_fn)(void *cookie, int64_t offset);
  int64_t (*size_fn)(void *cookie);
  void (*close_fn)(void *cookie);
  void (*cancel_fn)(void *cookie);
} MvcStreamCallbacks;

// Reads the start of the file and looks for a second eye. 0 if unsupported.
MVC_API int32_t mvc_probe(const char *path, MvcInfo *info);

// Matches mpv_stream_cb_open_ro_fn; the address is "mvc3d://<file path>".
MVC_API int mvc_stream_open(void *user_data, char *uri, MvcStreamCallbacks *callbacks);

#endif
