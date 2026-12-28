import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/platform_info.dart';
import '../core/stereo_settings.dart';
import '../render/eye_clock.dart';
import 'emitter_reader.dart';
import 'emitter_settings.dart';
import 'serial_port.dart';

enum EmitterStatus {
  /// Active glasses aren't in use.
  off,
  searching,

  /// Plugged in but can't be opened: another app has it, or access is denied.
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

/// An Open3DOLED emitter connected over USB.
///
/// Finds the emitter and connects to it while the active shutter layout is
/// selected. The emitter stores its own settings, so the app doesn't save them
/// and reads them on connecting.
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

  /// The question is repeated if no reply arrives in this many reads (2 s).
  static const _answerPatience = 200;

  /// The screen is slow if the black mark doesn't get darker than this share of
  /// the white one.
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

  /// Reads since the question that is awaiting a reply, or `null` if none is.
  int? _readsSinceRequest;
  bool _changedWhileWaiting = false;
  bool _unsaved = false;
  bool _monitoring = false;
  bool _streaming = false;
  int? _frameTime;
  int? _sentEye;

  EmitterStatus get status => _status;

  /// The emitter's settings; may be `null` unless [EmitterStatus.connected].
  EmitterSettings? get settings => _settings;

  /// What the sensor sees; only updated while [monitoring] is on.
  SensorReport? get sensor => _sensor;

  bool get isConnected => _status == EmitterStatus.connected;

  /// The eye order is sent over USB, so no marks are needed on the screen.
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

  /// Streams the sensor readings. It keeps the emitter busy, so it is only
  /// turned on during setup.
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

  /// Writes changed settings to the emitter permanently.
  void save() {
    if (!isConnected || !_unsaved) return;
    _unsaved = false;
    _send('8');
  }

  /// Reports which eye the picture belongs to at every screen refresh.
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
    // One read may not hold all pending data while the sensor is streaming.
    for (var i = 0; i < _readsPerPoll; i++) {
      final bytes = _port?.read();
      if (bytes == null) return _lost();
      if (bytes.isEmpty) break;
      _reader.add(bytes);
    }
    // A freshly plugged emitter may miss the first question while starting up.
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

  /// No new command is sent before the reply arrives, so that they don't pile
  /// up while a slider is dragged; the last value goes out after the reply.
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
