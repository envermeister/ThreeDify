import 'package:flutter/foundation.dart';

/// Glasses the emitter knows; [id] is their number on the emitter.
enum GlassesType {
  panasonicKit(6, 'Panasonic (Open3DOLED kit)'),
  panasonic(5, 'Panasonic'),
  sony(4, 'Sony'),
  sharp(3, 'Sharp'),
  samsung(0, 'Samsung (2007)'),
  nvidia(2, 'NVIDIA 3D Vision'),
  xpand(1, 'XpanD'),
  dlpLink(7, 'DLP-Link');

  const GlassesType(this.id, this.label);

  final int id;
  final String label;
}

/// The settings the emitter reports in its `parameters` line.
///
/// Values ThreeDify doesn't manage, such as the detection thresholds, are sent
/// back unchanged, so fine-tuning done on the emitter is kept.
@immutable
class EmitterSettings {
  const EmitterSettings._(this._values);

  /// The field order hasn't changed since this version.
  static const oldestFirmware = 21;

  static final _report = RegExp(r'parameters (\d+(?:,\d+)*)$');

  static const _firmware = 0;
  static const _glasses = 1;
  static const _openDelay = 2;
  static const _openTime = 3;
  static const _blockDelay = 5;
  static const _minimumLight = 6;
  static const _reportDuplicates = 9;
  static const _reportStatistics = 10;
  static const _ignoreDuplicates = 11;
  static const _averageTiming = 15;
  static const _frameTime = 16;
  static const _syncSource = 17;

  static const _syncFromSensor = 0;
  static const _syncFromUsb = 1;

  final List<int> _values;

  /// Returns `null` if the line isn't the emitter's reply. The reply may be
  /// glued to the end of another line that was cut short.
  static EmitterSettings? parse(String line) {
    final report = _report.firstMatch(line);
    if (report == null) return null;
    final values = report[1]!.split(',').map(int.parse).toList();
    final settings = EmitterSettings._(List.unmodifiable(values));
    return settings.isSupported && values.length <= _syncSource
        ? null
        : settings;
  }

  int get firmware => _values[_firmware];
  bool get isSupported => firmware >= oldestFirmware;

  GlassesType? get glasses =>
      GlassesType.values.where((g) => g.id == _values[_glasses]).firstOrNull;

  /// Time from an eye appearing on the screen to the lens opening (µs).
  int get openDelay => _values[_openDelay];

  /// How long the lens stays open (µs).
  int get openTime => _values[_openTime];

  /// How long one eye stays on the screen (µs); 0 if not reported yet.
  int get frameTime => _values[_frameTime];

  /// The lowest value the sensor counts as light (0-255).
  int get minimumLight => _values[_minimumLight];

  /// The eye order comes from USB instead of the sensor.
  bool get syncsOverUsb => _values[_syncSource] == _syncFromUsb;

  String get command => '0,${_values.skip(1).join(',')}';

  EmitterSettings copyWith({
    GlassesType? glasses,
    int? openDelay,
    int? openTime,
    bool? syncsOverUsb,
  }) => _with({
    _glasses: ?glasses?.id,
    _openDelay: ?openDelay,
    _openTime: ?openTime,
    if (syncsOverUsb != null)
      _syncSource: syncsOverUsb ? _syncFromUsb : _syncFromSensor,
  });

  /// Settings that fit the screen's refresh rate. The emitter averages out
  /// jitter between eyes and doesn't confuse the glasses when it sees the same
  /// eye's mark twice.
  EmitterSettings forFrameTime(int frameTime) => _with({
    _frameTime: frameTime,
    _blockDelay: frameTime * 4 ~/ 5,
    _averageTiming: 1,
    _ignoreDuplicates: 1,
    _reportDuplicates: 0,
    _reportStatistics: 0,
    if (!syncsOverUsb) _syncSource: _syncFromSensor,
  });

  EmitterSettings _with(Map<int, int> changes) => EmitterSettings._(
    List.unmodifiable([
      for (final (i, value) in _values.indexed) changes[i] ?? value,
    ]),
  );

  @override
  bool operator ==(Object other) =>
      other is EmitterSettings && listEquals(other._values, _values);

  @override
  int get hashCode => Object.hashAll(_values);
}
