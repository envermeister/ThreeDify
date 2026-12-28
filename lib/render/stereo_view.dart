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

/// Oynatılan videoyu seçili 3D düzeninde gösterir. Satırların gözlerle
/// eşleşmesi için pencerenin tamamını kaplamalıdır.
class StereoView extends StatefulWidget {
  const StereoView({
    super.key,
    required this.session,
    required this.eyeClock,
    this.showDepth = false,
  });

  final PlayerSession session;

  /// Her ekran yenilemesinde bu görünüm ilerletir.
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

  /// İlk 3D kare hazır.
  final _ready = ValueNotifier(false);

  /// 3D videoda derinlik hesaplanmadığı için gösterilecek harita da yoktur.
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
      // 3D yeniden açılınca o andan kalma eski kare görünmesin.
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

  /// Ekranda gösterilebilecekten büyük kare yakalamak yalnızca bellek harcar.
  ui.Size _captureSize(ui.Size video, SourceLayout source) {
    // Ölçekleme satır aralıklı videoda iki gözü birbirine karıştırır.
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
                // Derinlik hazır olana kadar ekran kararmasın diye 2D kalır.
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

/// Tek gözün göreceği en-boy oranı. 3D dosyalar göz başına yarım ya da tam
/// çözünürlüklü olabilir, bazıları da oranı tek göz için yazar; hangisi olduğu
/// sonucun olağan bir film oranı olmasından anlaşılır.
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

/// Durağan bir 3D görüntüyü [StereoView] ile aynı yoldan çizer.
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
