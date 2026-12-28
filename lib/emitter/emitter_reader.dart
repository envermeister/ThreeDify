import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Vericinin ışık sensöründen tek okuma.
@immutable
class SensorSample {
  const SensorSample({
    required this.time,
    required this.left,
    required this.right,
    this.triggeredEye,
  });

  /// Vericinin saati (µs); 32 bittir ve başa sarar.
  final int time;

  /// İşaretlerin parlaklığı, 0-255.
  final int left;
  final int right;

  /// Bu okumada gözlüğe gönderilen göz (0 sol, 1 sağ).
  final int? triggeredEye;
}

/// Vericiden gelen baytları metin satırlarına ve sensör okumalarına ayırır.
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

  /// Her baytın en üst biti dolgudur, kalan 7 bit veri taşır.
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

/// Sensörün yarım saniyede gördüklerinin özeti.
@immutable
class SensorReport {
  const SensorReport({
    required this.leftPeak,
    required this.rightPeak,
    required this.darkest,
    required this.rate,
  });

  /// İşaretlerin ulaştığı en yüksek parlaklık, 0-255.
  final int leftPeak;
  final int rightPeak;

  /// Siyahken geride kalan ışık, beyaza oranla (0-1). Ekranın yavaşlığını gösterir.
  final double darkest;

  /// Gözlüğün saniyedeki göz değişimi; iki göz de düzenli görülmüyorsa 0.
  final double rate;
}

/// Okumaları yarım saniyelik özetlere toplar.
class SensorMeter {
  static const _window = 500000;
  static const _fewestTriggers = 5;

  int? _start;
  var _low = [255, 255];
  var _high = [0, 0];
  final _triggers = [<int>[], <int>[]];

  /// Süre dolduğunda özeti döndürür, dolmadıysa `null`.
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

  /// Ortanca aralık kullanılır: bilgisayar okumaya geciktiğinde verici arada
  /// kalan tetiklerin bir kısmını bildiremez, bu bir kayma değildir.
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
