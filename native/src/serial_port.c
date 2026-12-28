#include "serial_port.h"

#include <stdio.h>
#include <string.h>

#ifdef _WIN32

#include <windows.h>
#include <setupapi.h>

int serial_find(int vendor, int product, char *path, int capacity) {
  // GUID_DEVCLASS_PORTS
  static const GUID ports = {0x4d36e978, 0xe325, 0x11ce, {0xbf, 0xc1, 0x08, 0x00, 0x2b, 0xe1, 0x03, 0x18}};
  char wanted[32];
  snprintf(wanted, sizeof(wanted), "USB\\VID_%04X&PID_%04X", vendor, product);
  HDEVINFO devices = SetupDiGetClassDevsA(&ports, NULL, NULL, DIGCF_PRESENT);
  if (devices == INVALID_HANDLE_VALUE) return 0;
  int found = 0;
  SP_DEVINFO_DATA device = {.cbSize = sizeof(device)};
  for (DWORD i = 0; !found && SetupDiEnumDeviceInfo(devices, i, &device); i++) {
    char id[256];
    if (!SetupDiGetDeviceInstanceIdA(devices, &device, id, sizeof(id), NULL)) continue;
    if (_strnicmp(id, wanted, strlen(wanted)) != 0) continue;
    HKEY key = SetupDiOpenDevRegKey(devices, &device, DICS_FLAG_GLOBAL, 0, DIREG_DEV, KEY_READ);
    if (key == INVALID_HANDLE_VALUE) continue;
    char name[32] = "";
    DWORD size = sizeof(name) - 1;
    if (RegQueryValueExA(key, "PortName", NULL, NULL, (BYTE *)name, &size) == ERROR_SUCCESS && name[0]) {
      found = snprintf(path, capacity, "%s", name) < capacity;
    }
    RegCloseKey(key);
  }
  SetupDiDestroyDeviceInfoList(devices);
  return found;
}

int64_t serial_open(const char *path) {
  char full[64];
  snprintf(full, sizeof(full), "\\\\.\\%s", path);
  HANDLE port = CreateFileA(full, GENERIC_READ | GENERIC_WRITE, 0, NULL, OPEN_EXISTING, 0, NULL);
  if (port == INVALID_HANDLE_VALUE) return -1;
  // The emitter doesn't reply unless DTR is on.
  DCB mode = {.DCBlength = sizeof(mode)};
  mode.BaudRate = CBR_115200;
  mode.ByteSize = 8;
  mode.fBinary = TRUE;
  mode.fDtrControl = DTR_CONTROL_ENABLE;
  mode.fRtsControl = RTS_CONTROL_ENABLE;
  COMMTIMEOUTS timeouts = {.ReadIntervalTimeout = MAXDWORD, .WriteTotalTimeoutConstant = 100};
  if (!SetCommState(port, &mode) || !SetCommTimeouts(port, &timeouts)) {
    CloseHandle(port);
    return -1;
  }
  return (int64_t)(intptr_t)port;
}

int serial_read(int64_t port, uint8_t *buffer, int capacity) {
  DWORD count = 0;
  return ReadFile((HANDLE)(intptr_t)port, buffer, capacity, &count, NULL) ? (int)count : -1;
}

int serial_write(int64_t port, const uint8_t *data, int length) {
  DWORD count = 0;
  return WriteFile((HANDLE)(intptr_t)port, data, length, &count, NULL) && (int)count == length;
}

void serial_close(int64_t port) {
  FlushFileBuffers((HANDLE)(intptr_t)port);
  CloseHandle((HANDLE)(intptr_t)port);
}

#else

#include <errno.h>
#include <fcntl.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <unistd.h>

#ifdef __APPLE__

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/serial/IOSerialKeys.h>

static int usb_number(io_service_t service, CFStringRef key) {
  int value = -1;
  CFTypeRef number = IORegistryEntrySearchCFProperty(service, kIOServicePlane, key, kCFAllocatorDefault,
                                                     kIORegistryIterateRecursively | kIORegistryIterateParents);
  if (!number) return -1;
  if (CFGetTypeID(number) == CFNumberGetTypeID()) CFNumberGetValue(number, kCFNumberIntType, &value);
  CFRelease(number);
  return value;
}

int serial_find(int vendor, int product, char *path, int capacity) {
  io_iterator_t services;
  CFMutableDictionaryRef matching = IOServiceMatching(kIOSerialBSDServiceValue);
  if (IOServiceGetMatchingServices(MACH_PORT_NULL, matching, &services) != KERN_SUCCESS) return 0;
  int found = 0;
  io_service_t service;
  while ((service = IOIteratorNext(services))) {
    if (!found && usb_number(service, CFSTR("idVendor")) == vendor &&
        usb_number(service, CFSTR("idProduct")) == product) {
      CFTypeRef name = IORegistryEntryCreateCFProperty(service, CFSTR(kIOCalloutDeviceKey), kCFAllocatorDefault, 0);
      if (name) {
        found = CFStringGetCString(name, path, capacity, kCFStringEncodingUTF8);
        CFRelease(name);
      }
    }
    IOObjectRelease(service);
  }
  IOObjectRelease(services);
  return found;
}

#else

#include <dirent.h>

static int usb_number(const char *tty, const char *name) {
  char path[320];
  snprintf(path, sizeof(path), "/sys/class/tty/%s/device/../%s", tty, name);
  FILE *file = fopen(path, "r");
  if (!file) return -1;
  int value = -1;
  if (fscanf(file, "%x", (unsigned *)&value) != 1) value = -1;
  fclose(file);
  return value;
}

int serial_find(int vendor, int product, char *path, int capacity) {
  DIR *ttys = opendir("/sys/class/tty");
  if (!ttys) return 0;
  int found = 0;
  struct dirent *tty;
  while (!found && (tty = readdir(ttys))) {
    if (strncmp(tty->d_name, "ttyACM", 6) != 0) continue;
    if (usb_number(tty->d_name, "idVendor") != vendor || usb_number(tty->d_name, "idProduct") != product) continue;
    found = snprintf(path, capacity, "/dev/%s", tty->d_name) < capacity;
  }
  closedir(ttys);
  return found;
}

#endif

int64_t serial_open(const char *path) {
  int port = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC);
  if (port < 0) return -1;
  struct termios mode;
  if (ioctl(port, TIOCEXCL) != 0 || tcgetattr(port, &mode) != 0) {
    close(port);
    return -1;
  }
  cfmakeraw(&mode);
  mode.c_cflag |= CLOCAL | CREAD;
  // Makes read return EAGAIN without data and 0 when the connection is lost.
  mode.c_cc[VMIN] = 1;
  mode.c_cc[VTIME] = 0;
  cfsetspeed(&mode, B115200);
  if (tcsetattr(port, TCSANOW, &mode) != 0) {
    close(port);
    return -1;
  }
  tcflush(port, TCIOFLUSH);
  return port;
}

int serial_read(int64_t port, uint8_t *buffer, int capacity) {
  ssize_t count = read((int)port, buffer, capacity);
  if (count > 0) return (int)count;
  return count < 0 && (errno == EAGAIN || errno == EINTR) ? 0 : -1;
}

int serial_write(int64_t port, const uint8_t *data, int length) {
  return write((int)port, data, length) == length;
}

void serial_close(int64_t port) {
  tcdrain((int)port);
  close((int)port);
}

#endif
