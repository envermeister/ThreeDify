// MVC (Blu-ray 3D) videoyu mpv'nin okuyabileceği sanal bir dosya olarak sunar.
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
  // Matroska StereoMode değeri; dosyada yoksa -1
  int32_t stereo_mode;
  double fps;
  double duration;
} MvcInfo;

// libmpv'nin mpv_stream_cb_info yapısıyla aynı düzendedir (stream_cb.h).
typedef struct {
  void *cookie;
  int64_t (*read_fn)(void *cookie, char *buf, uint64_t nbytes);
  int64_t (*seek_fn)(void *cookie, int64_t offset);
  int64_t (*size_fn)(void *cookie);
  void (*close_fn)(void *cookie);
  void (*cancel_fn)(void *cookie);
} MvcStreamCallbacks;

// Dosyanın başını okuyup ikinci göz var mı bakar. Dosya desteklenmiyorsa 0.
MVC_API int32_t mvc_probe(const char *path, MvcInfo *info);

// mpv_stream_cb_open_ro_fn imzası; adres "mvc3d://<dosya yolu>" biçimindedir.
MVC_API int mvc_stream_open(void *user_data, char *uri, MvcStreamCallbacks *callbacks);

#endif
