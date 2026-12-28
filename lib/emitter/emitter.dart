import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/platform_info.dart';
import '../core/stereo_settings.dart';
import '../render/eye_clock.dart';
import 'emitter_reader.dart';
import 'emitter_settings.dart';
import 'serial_port.dart';

enum EmitterStatus {
  /// Aktif gözlük kullanılmıyor.
  off,
  searching,

  /// Takılı ama açılamıyor: başka uygulama kullanıyor ya da izin yok.
  blocked,
  connecting,
  outdated,
  connected,
}

enum SensorStatus {
  waiting,
  noLight,
  onlyLeft,
  onlyRight,
  unsteady,
  slowScreen,
  synced,
}

/// USB ile bağlı Open3DOLED vericisi.
///
/// Aktif gözlük düzeni seçiliyken vericiyi kendiliğinden bulur ve bağlanır. Verici
/// kendi ayarlarını sakladığı için uygulama ayrıca kaydetmez, bağlanınca okur.
class Emitter extends ChangeNotifier {
  Emitter(
    this._store, {
    this._find = SerialPort.findEmitter,
    this._open = SerialPort.open,
  }) {
    _store.addListener(_onFormat);
    _onFormat();
  }

  static const _searchInterval = Duration(seconds: 1);
  static const _readsPerPoll = 8;
  static const _readInterval = Duration(milliseconds: 10);

  /// Bu kadar okumada (2 sn) yanıt gelmezse soru yinelenir.
  static const _answerPatience = 200;

  /// Siyah işaret beyazın bu oranından karanlık olmuyorsa ekran yavaştır.
  static const _slowScreen = 0.3;

  final StereoSettingsStore _store;
  final String? Function() _find;
  final SerialPort? Function(String path) _open;

  late final _reader = EmitterReader(onLine: _onLine, onSample: _onSample);
  final _meter = SensorMeter();

  Timer? _timer;
  SerialPort? _port;
  EmitterStatus _status = EmitterStatus.off;
  EmitterSettings? _settings;
  SensorReport? _sensor;

  /// Yanıtı beklenen sorudan beri yapılan okumalar; beklenen yoksa `null`.
  int? _readsSinceRequest;
  bool _changedWhileWaiting = false;
  bool _unsaved = false;
  bool _monitoring = false;
  bool _streaming = false;
  int? _frameTime;
  int? _sentEye;

  EmitterStatus get status => _status;

  /// Vericinin ayarları; [EmitterStatus.connected] değilken `null` olabilir.
  EmitterSettings? get settings => _settings;

  /// Sensörün gördükleri; yalnızca [monitoring] açıkken güncellenir.
  SensorReport? get sensor => _sensor;

  bool get isConnected => _status == EmitterStatus.connected;

  /// Göz sırası USB'den gittiği için ekranda işaret gerekmez.
  bool get replacesMarks => isConnected && _settings!.syncsOverUsb;

  SensorStatus get sensorStatus {
    final sensor = _sensor;
    final settings = _settings;
    if (sensor == null || settings == null) return SensorStatus.waiting;
    final left = sensor.leftPeak >= settings.minimumLight;
    final right = sensor.rightPeak >= settings.minimumLight;
    if (!left && !right) return SensorStatus.noLight;
    if (!right) return SensorStatus.onlyLeft;
    if (!left) return SensorStatus.onlyRight;
    if ((sensor.rate * settings.frameTime / 1e6 - 1).abs() > 0.1) {
      return SensorStatus.unsteady;
    }
    return sensor.darkest > _slowScreen
        ? SensorStatus.slowScreen
        : SensorStatus.synced;
  }

  /// Sensör okumalarını sürekli gönderir. Vericiyi oyaladığı için yalnızca kurulum
  /// sırasında açılır.
  set monitoring(bool value) {
    _monitoring = value;
    _updateStreaming();
  }

  void update({
    GlassesType? glasses,
    int? openDelay,
    int? openTime,
    bool? syncsOverUsb,
  }) {
    if (!isConnected) return;
    _unsaved = true;
    _apply(
      _settings!.copyWith(
        glasses: glasses,
        openDelay: openDelay,
        openTime: openTime,
        syncsOverUsb: syncsOverUsb,
      ),
    );
  }

  /// Değişen ayarları vericiye kalıcı olarak yazar.
  void save() {
    if (!isConnected || !_unsaved) return;
    _unsaved = false;
    _send('8');
  }

  /// Her ekran yenilemesinde, görüntünün hangi göze ait olduğunu bildirir.
  void follow(EyeClock clock) {
    final settings = _settings;
    if (!isConnected || settings == null || !clock.alternates) return;
    final frameTime = clock.eyeDuration.inMicroseconds;
    if (_frameTime != frameTime) {
      _frameTime = frameTime;
      final adapted = settings.forFrameTime(frameTime);
      if (adapted != settings) _apply(adapted);
    }
    if (settings.syncsOverUsb && clock.eye != _sentEye) {
      _sentEye = clock.eye;
      _send('9,${clock.eye}');
    }
  }

  void _onFormat() {
    final wanted =
        isDesktop && _store.value.format == OutputFormat.frameSequential;
    if (wanted == (_status != EmitterStatus.off)) return;
    if (wanted) {
      _search();
    } else {
      _disconnect();
      _setStatus(EmitterStatus.off);
    }
  }

  void _search() {
    _timer = Timer.periodic(_searchInterval, (_) => _tryConnect());
    _tryConnect();
  }

  void _tryConnect() {
    final path = _find();
    if (path == null) return _setStatus(EmitterStatus.searching);
    final port = _open(path);
    if (port == null) return _setStatus(EmitterStatus.blocked);
    _port = port;
    _timer?.cancel();
    _timer = Timer.periodic(_readInterval, (_) => _poll());
    _setStatus(EmitterStatus.connecting);
    _send('10,0');
    _request('0');
  }

  void _disconnect() {
    save();
    if (_streaming) _send('10,0');
    _timer?.cancel();
    _port?.close();
    _port = null;
    _settings = null;
    _sensor = null;
    _streaming = false;
    _unsaved = false;
    _changedWhileWaiting = false;
    _frameTime = null;
    _sentEye = null;
    _readsSinceRequest = null;
  }

  void _lost() {
    if (_port == null) return;
    _unsaved = false;
    _streaming = false;
    _disconnect();
    _search();
  }

  void _poll() {
    // Sensör akarken bekleyen veri tek okumaya sığmayabilir.
    for (var i = 0; i < _readsPerPoll; i++) {
      final bytes = _port?.read();
      if (bytes == null) return _lost();
      if (bytes.isEmpty) break;
      _reader.add(bytes);
    }
    // Verici yeni takıldıysa ilk soruyu açılırken kaçırmış olabilir.
    final reads = _readsSinceRequest;
    if (reads == null) return;
    _readsSinceRequest = reads + 1;
    if (reads >= _answerPatience) _request(_settings?.command ?? '0');
  }

  void _send(String command) {
    final port = _port;
    if (port != null && !port.write(command)) scheduleMicrotask(_lost);
  }

  void _request(String command) {
    _readsSinceRequest = 0;
    _changedWhileWaiting = false;
    _send(command);
  }

  /// Kaydırıcı sürüklenirken komutlar birikmesin diye yanıt gelmeden yenisi
  /// gönderilmez; son değer yanıttan sonra gider.
  void _apply(EmitterSettings settings) {
    _settings = settings;
    if (_readsSinceRequest != null) {
      _changedWhileWaiting = true;
    } else {
      _request(settings.command);
    }
    _updateStreaming();
    notifyListeners();
  }

  void _onLine(String line) {
    final settings = EmitterSettings.parse(line);
    if (settings == null) return;
    _readsSinceRequest = null;
    if (!settings.isSupported) {
      _settings = settings;
      return _setStatus(EmitterStatus.outdated);
    }
    if (_changedWhileWaiting) return _request(_settings!.command);
    _settings = settings;
    _status = EmitterStatus.connected;
    _updateStreaming();
    notifyListeners();
  }

  void _onSample(SensorSample sample) {
    if (!_streaming) return;
    final report = _meter.add(sample);
    if (report == null) return;
    _sensor = report;
    notifyListeners();
  }

  void _updateStreaming() {
    final wanted = _monitoring && isConnected && !_settings!.syncsOverUsb;
    if (wanted == _streaming) return;
    _streaming = wanted;
    _sensor = null;
    _meter.reset();
    _send(wanted ? '10,1' : '10,0');
  }

  void _setStatus(EmitterStatus status) {
    if (status == _status) return;
    _status = status;
    notifyListeners();
  }

  @override
  void dispose() {
    _store.removeListener(_onFormat);
    _disconnect();
    super.dispose();
  }
}
