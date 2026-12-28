import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:threedify/core/stereo_settings.dart';
import 'package:threedify/emitter/emitter.dart';
import 'package:threedify/emitter/emitter_settings.dart';
import 'package:threedify/emitter/serial_port.dart';
import 'package:threedify/render/eye_clock.dart';

/// A port that replies like the emitter's firmware.
class FakeEmitter implements SerialPort {
  FakeEmitter({this.firmware = 22});

  final int firmware;

  /// Factory settings; 200 instead of 128 is the user's own setting.
  List<int> parameters = [
    6, 500, 7000, 30, 6500, 10, 200, 0, 0, 1, 0, 0, 0, 32, 0, 0, 0, //
  ];
  final received = <String>[];
  final _outgoing = BytesBuilder();
  bool answers = true;
  bool unplugged = false;
  bool closed = false;

  void sends(List<int> bytes) => _outgoing.add(bytes);

  /// The emitter's `+o` line: 10 bytes, each with its top bit set.
  void sendsSample(int time, int left, int right, {int? triggered}) => sends([
    ...ascii.encode('+o '),
    0x80,
    0x80 | (triggered != null ? 0x02 : 0) | (triggered == 0 ? 0x04 : 0),
    0x80,
    0x80 | right >> 2,
    0x80 | left >> 3 | (right << 5 & 0x60),
    0x80 | (time >> 28 & 0x0f) | (left << 4 & 0x70),
    0x80 | (time >> 21 & 0x7f),
    0x80 | (time >> 14 & 0x7f),
    0x80 | (time >> 7 & 0x7f),
    0x80 | (time & 0x7f),
    ...ascii.encode('\r\n'),
  ]);

  @override
  Uint8List? read() => unplugged ? null : _outgoing.takeBytes();

  @override
  bool write(String command) {
    if (unplugged) return false;
    received.add(command);
    if (!answers) return true;
    final values = command.split(',').map(int.parse).toList();
    if (values.first == 0) {
      parameters.setAll(0, values.skip(1));
      sends(
        ascii.encode('parameters $firmware,${parameters.join(',')}\r\nOK\r\n'),
      );
    }
    return true;
  }

  @override
  void close() => closed = true;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late StereoSettingsStore store;
  FakeEmitter? plugged;

  Future<Emitter> start(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    store = StereoSettingsStore(
      await SharedPreferences.getInstance(),
      defaults: const StereoSettings(format: OutputFormat.frameSequential),
    );
    final emitter = Emitter(
      store,
      find: () => plugged == null ? null : 'port',
      open: (_) => plugged,
    );
    await tester.pump(const Duration(milliseconds: 50));
    return emitter;
  }

  EyeClock clockAt(int refresh, {double rate = 120}) => EyeClock()
    ..advance(Duration.zero, rate)
    ..advance(Duration(microseconds: (refresh * 1e6 / rate).round()), rate);

  setUp(() => plugged = null);

  testWidgets(
    'connects when the emitter is plugged in and searches again when it is removed',
    (tester) async {
      final emitter = await start(tester);
      expect(emitter.status, EmitterStatus.searching);

      final first = plugged = FakeEmitter();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 50));
      expect(emitter.status, EmitterStatus.connected);
      expect(emitter.settings!.glasses, GlassesType.panasonicKit);

      first.unplugged = true;
      plugged = null;
      await tester.pump(const Duration(milliseconds: 50));
      expect(first.closed, isTrue);
      expect(emitter.status, EmitterStatus.searching);

      plugged = FakeEmitter();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 50));
      expect(emitter.status, EmitterStatus.connected);
      emitter.dispose();
    },
  );

  testWidgets('never touches the port in other layouts', (tester) async {
    final port = plugged = FakeEmitter();
    final emitter = await start(tester);
    store.value = store.value.copyWith(format: OutputFormat.anaglyph);
    expect(emitter.status, EmitterStatus.off);
    expect(port.closed, isTrue);
    final count = port.received.length;
    await tester.pump(const Duration(seconds: 5));
    expect(port.received, hasLength(count));
    emitter.dispose();
  });

  testWidgets('repeats a question missed during startup', (tester) async {
    final port = plugged = FakeEmitter()..answers = false;
    final emitter = await start(tester);
    expect(emitter.status, EmitterStatus.connecting);
    port.answers = true;
    await tester.pump(const Duration(seconds: 3));
    expect(emitter.status, EmitterStatus.connected);
    emitter.dispose();
  });

  testWidgets('old firmware is not used', (tester) async {
    plugged = FakeEmitter(firmware: 18);
    final emitter = await start(tester);
    expect(emitter.status, EmitterStatus.outdated);
    emitter.update(openDelay: 100);
    expect(plugged!.received, ['10,0', '0']);
    emitter.dispose();
  });

  testWidgets('reports the refresh rate and keeps other fine-tuning', (
    tester,
  ) async {
    final port = plugged = FakeEmitter();
    final emitter = await start(tester);
    emitter
      ..follow(clockAt(0))
      ..follow(clockAt(1));
    expect(port.received.where((c) => c.startsWith('0,')), hasLength(1));
    expect(
      port.received.last,
      '0,6,500,7000,30,6666,10,200,0,0,0,1,0,0,32,1,8333,0',
    );
    // On a 240 Hz screen each eye stays for two refreshes.
    await tester.pump(const Duration(milliseconds: 50));
    emitter.follow(clockAt(0, rate: 240));
    expect(emitter.settings!.frameTime, 8333);
    emitter.dispose();
  });

  testWidgets(
    'a dragged setting does not pile up; the last value is sent and saved once',
    (tester) async {
      final port = plugged = FakeEmitter();
      final emitter = await start(tester);
      port.received.clear();
      for (var delay = 0; delay <= 1000; delay += 10) {
        emitter.update(openDelay: delay);
      }
      expect(emitter.settings!.openDelay, 1000);
      await tester.pump(const Duration(milliseconds: 100));
      expect(port.received, hasLength(2));
      expect(port.parameters[1], 1000);
      expect(emitter.settings!.openDelay, 1000);
      emitter
        ..save()
        ..save();
      expect(port.received.where((c) => c == '8'), hasLength(1));
      emitter.dispose();
    },
  );

  testWidgets('USB sync sends each eye change once', (tester) async {
    final port = plugged = FakeEmitter();
    final emitter = await start(tester);
    emitter.follow(clockAt(0));
    expect(emitter.replacesMarks, isFalse);
    emitter.update(syncsOverUsb: true);
    expect(emitter.replacesMarks, isTrue);
    await tester.pump(const Duration(milliseconds: 50));
    port.received.clear();
    for (final refresh in [0, 1, 2, 4, 5]) {
      emitter.follow(clockAt(refresh));
    }
    expect(port.received, ['9,0', '9,1', '9,0', '9,1']);
    emitter.dispose();
  });

  testWidgets('the sensor status follows from the readings', (tester) async {
    final port = plugged = FakeEmitter();
    final emitter = await start(tester);
    emitter
      ..follow(clockAt(0))
      ..monitoring = true;
    await tester.pump(const Duration(milliseconds: 50));
    expect(port.received.last, '10,1');

    // The clock wraps around in the middle of the test.
    var time = 0xffffffff - 300000;
    Future<SensorStatus> watch({
      int left = 200,
      int right = 200,
      int dark = 4,
      bool triggers = true,
    }) async {
      for (var n = 0; n <= 1400; n++) {
        final eye = n ~/ 10 % 2;
        port.sendsSample(
          time & 0xffffffff,
          eye == 0 ? left : dark,
          eye == 1 ? right : dark,
          triggered: triggers && n % 10 == 0 ? eye : null,
        );
        time += 833;
      }
      await tester.pump(const Duration(milliseconds: 50));
      return emitter.sensorStatus;
    }

    expect(await watch(), SensorStatus.synced);
    expect(emitter.sensor!.rate, closeTo(120, 1));
    expect(emitter.sensor!.leftPeak, 200);
    expect(emitter.sensor!.darkest, 0.02);
    expect(await watch(dark: 100), SensorStatus.slowScreen);
    expect(await watch(triggers: false), SensorStatus.unsteady);
    expect(await watch(right: 4, triggers: false), SensorStatus.onlyLeft);
    expect(await watch(left: 4, triggers: false), SensorStatus.onlyRight);
    expect(
      await watch(left: 4, right: 4, triggers: false),
      SensorStatus.noLight,
    );

    emitter.monitoring = false;
    expect(port.received.last, '10,0');
    expect(emitter.sensorStatus, SensorStatus.waiting);
    emitter.dispose();
  });

  test('a reply glued to a cut-off line is still read', () {
    const values = '6,500,7000,30,6500,10,128,0,0,0,0,0,0,32,0,0,1';
    final settings = EmitterSettings.parse(
      '+stats general reading_counter:36000parameters 22,$values',
    )!;
    expect(settings.firmware, 22);
    expect(settings.syncsOverUsb, isTrue);
    expect(settings.command, '0,$values');
    expect(EmitterSettings.parse('OK'), isNull);
    expect(EmitterSettings.parse('parameters 22,6,500'), isNull);
  });
}
