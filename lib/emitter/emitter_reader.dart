import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// A single reading from the emitter's light sensor.
@immutable
class SensorSample {
  const SensorSample({
    required this.time,
    required this.left,
    required this.right,
    this.triggeredEye,
  });

  /// The emitter's clock (µs); it is 32 bits wide and wraps around.
  final int time;

  /// Brightness of the marks, 0-255.
  final int left;
  final int right;

  /// The eye sent to the glasses in this reading (0 left, 1 right).
  final int? triggeredEye;
}

/// Splits the bytes from the emitter into text lines and sensor readings.
class EmitterReader {
  EmitterReader({required this.onLine, required this.onSample});

  final ValueChanged<String> onLine;
  final ValueChanged<SensorSample> onSample;

  static const _lineFeed = 0x0a;
  static const _carriageReturn = 0x0d;
  static const _maxLine = 1024;
  static const _sampleHeader = [0x2b, 0x6f, 0x20]; // "+o "
  static const _sampleLength = 13;

  final _line = <int>[];

  void add(Uint8List bytes) {
    for (final byte in bytes) {
      if (byte == _lineFeed) {
        _finishLine();
        _line.clear();
      } else if (byte != _carriageReturn && _line.length < _maxLine) {
        _line.add(byte);
      }
    }
  }

  void _finishLine() {
    if (_line.length >= _sampleHeader.length &&
        listEquals(_line.sublist(0, _sampleHeader.length), _sampleHeader)) {
      if (_line.length == _sampleLength) onSample(_decode(_line));
    } else {
      onLine(latin1.decode(_line));
    }
  }

  /// The top bit of every byte is padding; the other 7 bits carry data.
  static SensorSample _decode(List<int> line) {
    int bits(int byte, int mask) => line[_sampleHeader.length + byte] & mask;
    final triggered = bits(1, 0x02) != 0;
    return SensorSample(
      time:
          bits(5, 0x0f) << 28 |
          bits(6, 0x7f) << 21 |
          bits(7, 0x7f) << 14 |
          bits(8, 0x7f) << 7 |
          bits(9, 0x7f),
      left: bits(4, 0x1f) << 3 | bits(5, 0x70) >> 4,
      right: bits(3, 0x3f) << 2 | bits(4, 0x60) >> 5,
      triggeredEye: triggered ? (bits(1, 0x04) != 0 ? 0 : 1) : null,
    );
  }
}

/// A summary of what the sensor saw in half a second.
@immutable
class SensorReport {
  const SensorReport({
    required this.leftPeak,
    required this.rightPeak,
    required this.darkest,
    required this.rate,
  });

  /// The highest brightness the marks reached, 0-255.
  final int leftPeak;
  final int rightPeak;

  /// Light left while black, relative to white (0-1). Shows how slow the screen
  /// is.
  final double darkest;

  /// Eye changes per second on the glasses; 0 if both eyes aren't seen
  /// steadily.
  final double rate;
}

/// Collects readings into half-second summaries.
class SensorMeter {
  static const _window = 500000;
  static const _fewestTriggers = 5;

  int? _start;
  var _low = [255, 255];
  var _high = [0, 0];
  final _triggers = [<int>[], <int>[]];

  /// Returns the summary once the time is up, `null` before that.
  SensorReport? add(SensorSample sample) {
    final elapsed = (sample.time - (_start ??= sample.time)) & 0xffffffff;
    for (final (eye, level) in [sample.left, sample.right].indexed) {
      _low[eye] = math.min(_low[eye], level);
      _high[eye] = math.max(_high[eye], level);
    }
    if (sample.triggeredEye case final eye?) _triggers[eye].add(elapsed);
    if (elapsed < _window) return null;

    double remaining(int eye) => _high[eye] == 0 ? 0 : _low[eye] / _high[eye];
    final report = SensorReport(
      leftPeak: _high[0],
      rightPeak: _high[1],
      darkest: math.max(remaining(0), remaining(1)),
      rate: _rate(),
    );
    reset();
    return report;
  }

  /// Uses the median interval: when the computer reads late, the emitter can't
  /// report some of the triggers in between, and that isn't a drift.
  double _rate() {
    if (_triggers.any((times) => times.length < _fewestTriggers)) return 0;
    final times = [..._triggers[0], ..._triggers[1]]..sort();
    final gaps = [
      for (var i = 1; i < times.length; i++) times[i] - times[i - 1],
    ]..sort();
    return 1e6 / math.max(1, gaps[gaps.length ~/ 2]);
  }

  void reset() {
    _start = null;
    _low = [255, 255];
    _high = [0, 0];
    for (final times in _triggers) {
      times.clear();
    }
  }
}
