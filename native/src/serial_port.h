// USB serial port: the bare minimum needed to talk to an Open3DOLED emitter.
#ifndef THREEDIFY_SERIAL_PORT_H
#define THREEDIFY_SERIAL_PORT_H

#include <stdint.h>

#ifdef _WIN32
#define SERIAL_EXPORT __declspec(dllexport)
#else
#define SERIAL_EXPORT __attribute__((visibility("default")))
#endif

// Writes the path of the first port with the given USB ID. Returns 1 if found.
SERIAL_EXPORT int serial_find(int vendor, int product, char *path, int capacity);

// Opens the port for exclusive use. Returns -1 if it can't be opened.
SERIAL_EXPORT int64_t serial_open(const char *path);

// Reads without waiting. Returns 0 without data, -1 if the connection is lost.
SERIAL_EXPORT int serial_read(int64_t port, uint8_t *buffer, int capacity);

// Returns 1 if everything was written, 0 if not.
SERIAL_EXPORT int serial_write(int64_t port, const uint8_t *data, int length);

// Waits for written data to go out and closes the port.
SERIAL_EXPORT void serial_close(int64_t port);

#endif
