@TestOn('mac-os || linux')
library;

import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:threedify/emitter/serial_port.dart';

@Native<Int Function(Int)>(symbol: 'posix_openpt', assetId: _process)
external int _openTerminal(int flags);
@Native<Int Function(Int)>(symbol: 'grantpt', assetId: _process)
external int _grant(int terminal);
@Native<Int Function(Int)>(symbol: 'unlockpt', assetId: _process)
external int _unlock(int terminal);
@Native<Pointer<Utf8> Function(Int)>(symbol: 'ptsname', assetId: _process)
external Pointer<Utf8> _name(int terminal);
@Native<IntPtr Function(Int, Pointer<Uint8>, Size)>(
  symbol: 'read',
  assetId: _process,
)
external int _read(int terminal, Pointer<Uint8> buffer, int size);
@Native<IntPtr Function(Int, Pointer<Utf8>, Size)>(
  symbol: 'write',
  assetId: _process,
)
external int _write(int terminal, Pointer<Utf8> data, int size);
@Native<Int Function(Int)>(symbol: 'close', assetId: _process)
external int _close(int terminal);

const _process = 'package:threedify/test/process';
const _readWrite = 2;

void main() {
  test(
    'talks both ways over a pseudo terminal and notices a lost connection',
    () {
      final terminal = _openTerminal(_readWrite);
      expect(_grant(terminal) | _unlock(terminal), 0);
      final path = _name(terminal).toDartString();
      final port = SerialPort.open(path)!;

      expect(port.read(), isEmpty);
      using((arena) {
        const sent = '\x00+o \x80\xff\r\n';
        final bytes = latin1.encode(sent);
        final data = arena<Uint8>(bytes.length)
          ..asTypedList(bytes.length).setAll(0, bytes);
        _write(terminal, data.cast(), bytes.length);
        expect(port.read(), bytes, reason: 'bytes must arrive unchanged');

        expect(port.write('10,1'), isTrue);
        final buffer = arena<Uint8>(16);
        expect(_read(terminal, buffer, 16), 5);
        expect(ascii.decode(buffer.asTypedList(5)), '10,1\n');
      });

      _close(terminal);
      expect(port.read(), isNull);
      port.close();
    },
  );

  test('a missing port does not open, and connected ports can be scanned', () {
    expect(SerialPort.open('/dev/no-such-port'), isNull);
    expect(SerialPort.findEmitter, returnsNormally);
  });
}
