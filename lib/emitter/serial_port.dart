import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

@Native<Int Function(Int, Int, Pointer<Utf8>, Int)>(symbol: 'serial_find')
external int _find(int vendor, int product, Pointer<Utf8> path, int capacity);

@Native<Int64 Function(Pointer<Utf8>)>(symbol: 'serial_open')
external int _open(Pointer<Utf8> path);

@Native<Int Function(Int64, Pointer<Uint8>, Int)>(symbol: 'serial_read')
external int _read(int port, Pointer<Uint8> buffer, int capacity);

@Native<Int Function(Int64, Pointer<Uint8>, Int)>(symbol: 'serial_write')
external int _write(int port, Pointer<Uint8> data, int length);

@Native<Void Function(Int64)>(symbol: 'serial_close')
external void _close(int port);

/// The USB serial port the emitter is connected to
/// (`native/src/serial_port.c`).
class SerialPort {
  SerialPort._(this._port);

  /// USB ID of the SparkFun Pro Micro board in the emitter.
  static const _vendor = 0x1b4f;
  static const _product = 0x9206;
  static const _capacity = 8192;

  final int _port;
  final Pointer<Uint8> _buffer = malloc<Uint8>(_capacity);

  /// Path of the connected emitter, or `null` if there is none.
  static String? findEmitter() => using((arena) {
    const capacity = 256;
    final path = arena<Uint8>(capacity).cast<Utf8>();
    return _find(_vendor, _product, path, capacity) != 0
        ? path.toDartString()
        : null;
  });

  /// Opens the port; returns `null` if another app is using it.
  static SerialPort? open(String path) => using((arena) {
    final port = _open(path.toNativeUtf8(allocator: arena));
    return port < 0 ? null : SerialPort._(port);
  });

  /// Takes the pending data; returns `null` if the connection is lost.
  Uint8List? read() {
    final count = _read(_port, _buffer, _capacity);
    return count < 0 ? null : Uint8List.fromList(_buffer.asTypedList(count));
  }

  /// Sends [command] as a line; returns `false` if it can't be sent.
  bool write(String command) {
    final bytes = ascii.encode('$command\n');
    _buffer.asTypedList(bytes.length).setAll(0, bytes);
    return _write(_port, _buffer, bytes.length) != 0;
  }

  void close() {
    _close(_port);
    malloc.free(_buffer);
  }
}
