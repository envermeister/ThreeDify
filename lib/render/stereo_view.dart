import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../core/platform_info.dart';
import '../core/stereo_settings.dart';
import '../player/player_session.dart';
import 'eye_clock.dart';
import 'stereo_pipeline.dart';
import 'stereo_shaders.dart';

/// Shows the playing video in the selected 3D layout. It must cover the whole
/// window so that rows match the eyes.
class StereoView extends StatefulWidget {
  const StereoView({
    super.key,
    required this.session,
    required this.eyeClock,
    this.showDepth = false,
  });

  final PlayerSession session;

  /// Advanced by this view at every screen refresh.
  final EyeClock eyeClock;
  final bool showDepth;

  @override
  State<StereoView> createState() => _StereoViewState();
}

class _StereoViewState extends State<StereoView>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);
  ui.Size _physicalSize = ui.Size.zero;

  PlayerSession get _session => widget.session;

  /// The first 3D frame is ready.
  final _ready = ValueNotifier(false);

  /// No depth is estimated for 3D videos, so there is no map to show either.
  bool _showsDepth(StereoSettings settings) =>
      widget.showDepth && !settings.source.is3D;

  bool _usesPipeline(StereoSettings settings) =>
      settings.needsPipeline || _showsDepth(settings);

  @override
  void initState() {
    super.initState();
    _ticker.start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _ready.dispose();
    super.dispose();
  }

  void _onTick(Duration _) {
    final settings = _session.settings.value;
    final textureId = _session.video.id.value;
    final rect = _session.video.rect.value;
    if (textureId == null || rect == null || rect.isEmpty) return;
    if (!_usesPipeline(settings)) {
      // Drop the last frame so it doesn't flash up when 3D is turned on again.
      if (_ready.value) _session.pipeline.reset();
      _ready.value = false;
      return;
    }
    if (_physicalSize.isEmpty) return;
    if (!_session.canDraw) return;
    final now = SchedulerBinding.instance.currentSystemFrameTimeStamp;
    if (settings.format == OutputFormat.frameSequential) {
      widget.eyeClock.advance(now, View.of(context).display.refreshRate);
    }
    _session.pipeline.tick(
      now,
      textureId: textureId,
      captureSize: _captureSize(rect.size, settings.source.layout),
      playing: _session.player.state.playing,
      needsDepth: !settings.source.is3D,
    );
    _ready.value = _session.pipeline.current != null;
  }

  /// Capturing frames larger than the screen can show only wastes memory.
  ui.Size _captureSize(ui.Size video, SourceLayout source) {
    // Scaling would mix the two eyes of a row interleaved video.
    if (source == SourceLayout.rowInterleaved) return video;
    final limit = isDesktop
        ? _physicalSize.longestSide
        : math.min(_physicalSize.longestSide, 1920);
    final eyes = source == SourceLayout.mono ? 1 : 2;
    final scale = math.min(1.0, limit * eyes / video.longestSide);
    return ui.Size(
      (video.width * scale).roundToDouble(),
      (video.height * scale).roundToDouble(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        _physicalSize = constraints.biggest * pixelRatio;
        return ValueListenableBuilder(
          valueListenable: _session.settings,
          builder: (context, settings, _) {
            if (!_usesPipeline(settings)) return _FlatVideo(session: _session);
            return Stack(
              fit: StackFit.expand,
              children: [
                // Stay in 2D until depth is ready, so the screen doesn't go
                // black.
                if (!settings.source.is3D)
                  ValueListenableBuilder(
                    valueListenable: _ready,
                    builder: (context, ready, _) => ready
                        ? const SizedBox()
                        : _FlatVideo(session: _session),
                  ),
                CustomPaint(
                  painter: _StereoPainter(
                    pipeline: _session.pipeline,
                    videoRect: _session.video.rect,
                    settings: settings,
                    eyeClock: widget.eyeClock,
                    pixelRatio: pixelRatio,
                    showDepth: _showsDepth(settings),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _FlatVideo extends StatelessWidget {
  const _FlatVideo({required this.session});

  final PlayerSession session;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([session.video.id, session.video.rect]),
      builder: (context, _) {
        final id = session.video.id.value;
        final rect = session.video.rect.value;
        if (id == null || rect == null || rect.isEmpty) {
          return const SizedBox.expand();
        }
        return Center(
          child: AspectRatio(
            aspectRatio: rect.width / rect.height,
            child: Texture(textureId: id),
          ),
        );
      },
    );
  }
}

class _StereoPainter extends CustomPainter {
  _StereoPainter({
    required this.pipeline,
    required this.videoRect,
    required this.settings,
    required this.eyeClock,
    required this.pixelRatio,
    required this.showDepth,
  }) : super(repaint: pipeline);

  final StereoPipeline pipeline;
  final ValueNotifier<Rect?> videoRect;
  final StereoSettings settings;
  final EyeClock eyeClock;
  final double pixelRatio;
  final bool showDepth;

  @override
  void paint(Canvas canvas, Size size) {
    final current = pipeline.current;
    final rect = videoRect.value;
    if (current == null || rect == null || rect.isEmpty) return;
    pipeline.shaders.paintStereo(
      canvas,
      size,
      pixelRatio: pixelRatio,
      video: current.video,
      depth: current.depth,
      aspectRatio: eyeAspectRatio(
        rect.width / rect.height,
        settings.source.layout,
      ),
      settings: settings,
      showDepth: showDepth,
      shownEye: eyeClock.eye,
    );
  }

  @override
  bool shouldRepaint(_StereoPainter old) =>
      old.settings != settings ||
      old.pixelRatio != pixelRatio ||
      old.showDepth != showDepth ||
      old.eyeClock != eyeClock ||
      old.pipeline != pipeline;
}

/// The aspect ratio a single eye should see. 3D files may hold half or full
/// resolution per eye, and some state the ratio for one eye; the right one is
/// whichever gives a usual film ratio.
double eyeAspectRatio(double frameAspect, SourceLayout source) {
  return switch (source) {
    SourceLayout.sideBySide when frameAspect > 2.7 => frameAspect / 2,
    SourceLayout.sideBySide when frameAspect < 1.1 => frameAspect * 2,
    SourceLayout.topBottom when frameAspect < 1.25 =>
      frameAspect / StereoShaders.packedEyeHeight(1 / frameAspect),
    SourceLayout.topBottom when frameAspect > 3.2 => frameAspect / 2,
    _ => frameAspect,
  };
}

/// Draws a still 3D picture the same way as [StereoView].
class StereoImagePainter extends CustomPainter {
  const StereoImagePainter({
    required this.shaders,
    required this.image,
    required this.aspectRatio,
    required this.settings,
    required this.eyeClock,
    required this.pixelRatio,
  }) : super(repaint: eyeClock);

  final StereoShaders shaders;
  final ui.Image image;
  final double aspectRatio;
  final StereoSettings settings;
  final EyeClock eyeClock;
  final double pixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    shaders.paintStereo(
      canvas,
      size,
      pixelRatio: pixelRatio,
      video: image,
      depth: image,
      aspectRatio: aspectRatio,
      settings: settings,
      shownEye: eyeClock.eye,
    );
  }

  @override
  bool shouldRepaint(StereoImagePainter old) =>
      old.settings != settings ||
      old.image != image ||
      old.eyeClock != eyeClock ||
      old.pixelRatio != pixelRatio;
}
