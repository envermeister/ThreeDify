import 'package:flutter/foundation.dart';

/// Vericinin tanıdığı gözlükler; [id] vericideki numarasıdır.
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

/// Vericinin `parameters` satırında bildirdiği ayarlar.
///
/// ThreeDify'ın yönetmediği değerler (algılama eşikleri gibi) olduğu gibi geri
/// gönderilir; böylece vericide yapılmış ince ayarlar bozulmaz.
@immutable
class EmitterSettings {
  const EmitterSettings._(this._values);

  /// Alan sırası bu sürümden beri aynıdır.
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

  /// Vericinin yanıtı değilse `null` döner. Yanıt, yarım kalmış bir başka satırın
  /// sonuna yapışık gelebilir.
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

  /// Göz ekranda belirdikten sonra camın açılmasına kadar geçen süre (µs).
  int get openDelay => _values[_openDelay];

  /// Camın açık kaldığı süre (µs).
  int get openTime => _values[_openTime];

  /// Bir gözün ekranda kaldığı süre (µs); henüz bildirilmediyse 0.
  int get frameTime => _values[_frameTime];

  /// Sensörün ışık saydığı en düşük değer (0-255).
  int get minimumLight => _values[_minimumLight];

  /// Göz sırası sensörden değil USB'den gelir.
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

  /// Ekranın hızına uyan ayarlar. Verici aradaki oynamaları ortalayarak eler ve
  /// aynı gözün işaretini ikinci kez gördüğünde gözlüğü şaşırtmaz.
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
