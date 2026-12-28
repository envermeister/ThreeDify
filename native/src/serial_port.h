// USB seri port: Open3DOLED vericisiyle konuşmak için gereken en az işlev.
#ifndef THREEDIFY_SERIAL_PORT_H
#define THREEDIFY_SERIAL_PORT_H

#include <stdint.h>

#ifdef _WIN32
#define SERIAL_EXPORT __declspec(dllexport)
#else
#define SERIAL_EXPORT __attribute__((visibility("default")))
#endif

// Verilen USB kimliğine sahip ilk portun yolunu yazar. Bulunduysa 1 döner.
SERIAL_EXPORT int serial_find(int vendor, int product, char *path, int capacity);

// Portu tek başına kullanmak üzere açar. Açılamazsa -1 döner.
SERIAL_EXPORT int64_t serial_open(const char *path);

// Beklemeden okur. Veri yoksa 0, bağlantı koptuysa -1 döner.
SERIAL_EXPORT int serial_read(int64_t port, uint8_t *buffer, int capacity);

// Tamamı yazıldıysa 1, yazılamadıysa 0 döner.
SERIAL_EXPORT int serial_write(int64_t port, const uint8_t *data, int length);

// Yazılanların gitmesini bekler ve portu kapatır.
SERIAL_EXPORT void serial_close(int64_t port);

#endif
