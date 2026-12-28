import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../core/stereo_settings.dart';
import '../render/stereo_pipeline.dart';
import '../render/stereo_shaders.dart';
import 'file_name_layout.dart';
import 'layout_classifier.dart';

/// Finds out whether an opened video is 2D or 3D: first from the file name,
/// then from the file's own 3D tag, and if neither helps, by comparing the two
/// halves of the picture.
class SourceDetector {
  SourceDetector({
    required this.player,
    required this.video,
    required this.pipeline,
    required this.onDetected,
  });

  static const _interval = Duration(milliseconds: 200);

  /// 3D videos can start with a 2D logo, so it keeps checking now and then for
  /// a while after deciding on 2D.
  static const _slowdown = 10;
  static const _maxTicks = 600;

  final Player player;
  final VideoController video;
  final StereoPipeline pipeline;
  final ValueChanged<StereoSource> onDetected;

  Timer? _timer;
  LayoutClassifier _classifier = LayoutClassifier();
  bool _busy = false;
  bool _tagChecked = false;
  bool _looksMono = false;
  int _ticks = 0;

  /// [title] is the file name; if it doesn't tell, the picture decides during
  /// playback.
  void start(String title) {
    stop();
    _classifier = LayoutClassifier();
    _tagChecked = false;
    _looksMono = false;
    _ticks = 0;
    final named = layoutFromFileName(title);
    if (named != null) onDetected(named);
    _timer = Timer.periodic(_interval, (_) => _tick(named));
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _tick(StereoSource? named) async {
    final textureId = video.id.value;
    final size = video.rect.value?.size;
    if (_busy || textureId == null || size == null || size.isEmpty) return;
    final timer = _timer;
    _busy = true;
    try {
      if (!_tagChecked) {
        _tagChecked = true;
        final tagged = await _readTag();
        if (_timer != timer) return;
        if (tagged != null) return _finish(tagged);
        if (named != null) return stop();
        if (StereoShaders.packedEyeHeight(size.height / size.width) != 0.5) {
          return _finish(const StereoSource(SourceLayout.topBottom));
        }
      }
      if (!player.state.playing) return;
      if (++_ticks > _maxTicks) return stop();
      if (_looksMono && _ticks % _slowdown != 0) return;

      final pixels = await pipeline.sample(
        textureId,
        size,
        LayoutClassifier.width,
        LayoutClassifier.height,
      );
      if (pixels == null || _timer != timer) return;
      switch (_classifier.add(pixels)) {
        case null:
          break;
        case SourceLayout.mono:
          _classifier = LayoutClassifier();
          if (!_looksMono) onDetected(StereoSource.mono);
          _looksMono = true;
        case final layout:
          _finish(StereoSource(layout));
      }
    } on Object catch (error) {
      debugPrint('3D layout detection failed: $error');
    } finally {
      _busy = false;
    }
  }

  void _finish(StereoSource source) {
    stop();
    onDetected(source);
  }

  /// Matroska StereoMode, MP4 `st3d` and H.264/HEVC frame packing data.
  Future<StereoSource?> _readTag() async {
    final platform = player.platform;
    if (platform is! NativePlayer) return null;
    return switch (await platform.getProperty('video-params/stereo-in')) {
      'sbs2l' => const StereoSource(SourceLayout.sideBySide),
      'sbs2r' => const StereoSource(
        SourceLayout.sideBySide,
        rightEyeFirst: true,
      ),
      'ab2l' => const StereoSource(SourceLayout.topBottom),
      'ab2r' => const StereoSource(SourceLayout.topBottom, rightEyeFirst: true),
      'irl' => const StereoSource(SourceLayout.rowInterleaved),
      'irr' => const StereoSource(
        SourceLayout.rowInterleaved,
        rightEyeFirst: true,
      ),
      _ => null,
    };
  }
}
