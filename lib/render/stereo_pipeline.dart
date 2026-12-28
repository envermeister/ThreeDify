import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../depth/depth_source.dart';
import 'stereo_shaders.dart';

/// Captures the video texture frame by frame, has its depth estimated and pairs
/// the two for drawing.
///
/// Depth is ready a few screen refreshes later, so the picture is delayed by
/// [displayDelay]; audio must be delayed by the same amount.
class StereoPipeline extends ChangeNotifier {
  StereoPipeline({required this.shaders, required this.depthSource});

  static const displayDelay = Duration(milliseconds: 50);

  static const _minCaptureInterval = Duration(milliseconds: 12);
  static const _pausedCaptureInterval = Duration(milliseconds: 120);
  static const _minAnalysisInterval = Duration(milliseconds: 30);
  static const _maxAnalysesInFlight = 2;
  static const _analysisLongSide = 160;
  static const _refinedLongSide = 960;

  final StereoShaders shaders;
  final DepthSource depthSource;

  final _frames = ListQueue<_CapturedFrame>();
  final _depths = ListQueue<_FrameDepth>();
  Duration _lastCapture = Duration.zero;
  Duration _lastAnalysis = Duration.zero;
  int _analysesInFlight = 0;
  int _generation = 0;
  bool _disposed = false;

  ui.Image? _video;
  ui.Image? _depth;

  /// The frame to draw and its depth, or `null` until both are ready.
  ({ui.Image video, ui.Image depth})? get current {
    final video = _video;
    final depth = _depth;
    return video == null || depth == null ? null : (video: video, depth: depth);
  }

  /// Number of completed depth estimates.
  int get analyzedFrames => _analyzedFrames;
  int _analyzedFrames = 0;

  /// Called at every screen refresh.
  void tick(
    Duration now, {
    required int textureId,
    required ui.Size captureSize,
    required bool playing,
    required bool needsDepth,
  }) {
    if (_disposed || captureSize.isEmpty) return;
    final interval = playing ? _minCaptureInterval : _pausedCaptureInterval;
    if (_frames.isEmpty || now - _lastCapture >= interval) {
      _lastCapture = now;
      final frame = _CapturedFrame(now, _capture(textureId, captureSize));
      _frames.add(frame);
      if (needsDepth) _maybeAnalyze(frame);
    }
    _present(now, needsDepth: needsDepth);
  }

  /// The current frame as downscaled RGBA, regardless of what is on the screen.
  Future<Uint8List?> sample(
    int textureId,
    ui.Size videoSize,
    int width,
    int height,
  ) async {
    final scale = math.min(1.0, 1920 / videoSize.longestSide);
    final frame = _capture(
      textureId,
      ui.Size(
        (videoSize.width * scale).roundToDouble(),
        (videoSize.height * scale).roundToDouble(),
      ),
    );
    final small = shaders.downsample(frame, width, height);
    try {
      return (await small.toByteData())?.buffer.asUint8List();
    } finally {
      frame.dispose();
      small.dispose();
    }
  }

  /// Keeps old frames from showing when a new video opens.
  void reset() {
    _generation++;
    for (final frame in _frames) {
      frame.image.dispose();
    }
    _frames.clear();
    for (final depth in _depths) {
      depth.image.dispose();
    }
    _depths.clear();
    _video = null;
    _depth = null;
    _lastAnalysis = Duration.zero;
    if (!_disposed) notifyListeners();
  }

  ui.Image _capture(int textureId, ui.Size size) {
    final builder = ui.SceneBuilder()
      ..addTexture(
        textureId,
        width: size.width,
        height: size.height,
        filterQuality: ui.FilterQuality.low,
      );
    final scene = builder.build();
    final image = scene.toImageSync(size.width.toInt(), size.height.toInt());
    scene.dispose();
    return image;
  }

  void _maybeAnalyze(_CapturedFrame frame) {
    if (_analysesInFlight >= _maxAnalysesInFlight) return;
    if (_depths.isNotEmpty &&
        frame.time - _lastAnalysis < _minAnalysisInterval) {
      return;
    }
    final elapsed = frame.time - _lastAnalysis;
    _lastAnalysis = frame.time;
    _analysesInFlight++;
    unawaited(
      _analyze(frame.time, frame.image.clone(), elapsed, _generation)
          .catchError((Object error, StackTrace stack) {
            if (_disposed) return;
            FlutterError.reportError(
              FlutterErrorDetails(
                exception: error,
                stack: stack,
                library: 'threedify',
                context: ErrorDescription('while estimating depth'),
              ),
            );
          })
          .whenComplete(() => _analysesInFlight--),
    );
  }

  Future<void> _analyze(
    Duration time,
    ui.Image frame,
    Duration elapsed,
    int generation,
  ) async {
    ui.Image? small;
    ui.Image? lowDepth;
    try {
      final (width, height) = _fit(frame, _analysisLongSide);
      small = shaders.downsample(frame, width, height);
      final pixels = await small.toByteData();
      if (pixels == null || _disposed || generation != _generation) return;

      final map = await depthSource.estimate(
        pixels.buffer.asUint8List(pixels.offsetInBytes, pixels.lengthInBytes),
        width,
        height,
        elapsed,
      );
      if (_disposed || generation != _generation) return;
      lowDepth = await _upload(map);
      if (_disposed || generation != _generation) return;

      final (refinedWidth, refinedHeight) = _fit(frame, _refinedLongSide);
      final refined = shaders.refineDepth(
        image: frame,
        lowImage: small,
        lowDepth: lowDepth,
        width: refinedWidth,
        height: refinedHeight,
      );
      _depths.add(_FrameDepth(time, refined));
      _analyzedFrames++;
    } finally {
      frame.dispose();
      small?.dispose();
      lowDepth?.dispose();
    }
  }

  static Future<ui.Image> _upload(DepthMap map) {
    final rgba = Uint8List(map.values.length * 4);
    for (var i = 0, p = 0; i < map.values.length; i++, p += 4) {
      final v = map.values[i];
      rgba[p] = v;
      rgba[p + 1] = v;
      rgba[p + 2] = v;
      rgba[p + 3] = 255;
    }
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      rgba,
      map.width,
      map.height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }

  void _present(Duration now, {required bool needsDepth}) {
    final target = now - displayDelay;
    while (_frames.length > 1 && _frames.elementAt(1).time <= target) {
      _frames.removeFirst().image.dispose();
    }
    final shown = _frames.first;

    // Keep the latest depth that isn't newer than the frame shown.
    while (_depths.length > 1 && _depths.elementAt(1).time <= shown.time) {
      _depths.removeFirst().image.dispose();
    }

    _video = shown.image;
    _depth = needsDepth
        ? (_depths.isEmpty ? null : _depths.first.image)
        : shown.image;
    notifyListeners();
  }

  static (int, int) _fit(ui.Image image, int longSide) {
    final scale = longSide / math.max(image.width, image.height);
    if (scale >= 1) return (image.width, image.height);
    return (
      math.max(16, (image.width * scale).round()),
      math.max(16, (image.height * scale).round()),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    reset();
    depthSource.dispose();
    super.dispose();
  }
}

class _CapturedFrame {
  _CapturedFrame(this.time, this.image);

  final Duration time;
  final ui.Image image;
}

class _FrameDepth {
  _FrameDepth(this.time, this.image);

  final Duration time;
  final ui.Image image;
}
