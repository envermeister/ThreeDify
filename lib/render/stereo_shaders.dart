import 'dart:ui' as ui;

import '../core/stereo_settings.dart';

/// Derlenmiş shader programları. Uygulama açılışında bir kez yüklenir.
class StereoShaders {
  const StereoShaders._(this._downsample, this._refine, this._stereo);

  static Future<StereoShaders> load() async {
    final programs = await Future.wait([
      ui.FragmentProgram.fromAsset('shaders/downsample.frag'),
      ui.FragmentProgram.fromAsset('shaders/depth_refine.frag'),
      ui.FragmentProgram.fromAsset('shaders/stereo.frag'),
    ]);
    return StereoShaders._(programs[0], programs[1], programs[2]);
  }

  final ui.FragmentProgram _downsample;
  final ui.FragmentProgram _refine;
  final ui.FragmentProgram _stereo;

  ui.Image downsample(ui.Image image, int width, int height) {
    final shader = _downsample.fragmentShader()
      ..setFloat(0, width.toDouble())
      ..setFloat(1, height.toDouble())
      ..setImageSampler(0, image, filterQuality: ui.FilterQuality.low);
    return _render(shader, width, height);
  }

  ui.Image refineDepth({
    required ui.Image image,
    required ui.Image lowImage,
    required ui.Image lowDepth,
    required int width,
    required int height,
  }) {
    final shader = _refine.fragmentShader()
      ..setFloat(0, width.toDouble())
      ..setFloat(1, height.toDouble())
      ..setFloat(2, lowDepth.width.toDouble())
      ..setFloat(3, lowDepth.height.toDouble())
      ..setImageSampler(0, image, filterQuality: ui.FilterQuality.low)
      ..setImageSampler(1, lowImage)
      ..setImageSampler(2, lowDepth);
    return _render(shader, width, height);
  }

  static ui.Image _render(ui.FragmentShader shader, int width, int height) {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      ui.Paint()..shader = shader,
    );
    final picture = recorder.endRecording();
    final image = picture.toImageSync(width, height);
    picture.dispose();
    shader.dispose();
    return image;
  }

  /// [size] alanını dolduran, seçili 3D düzenindeki görüntüyü çizer.
  void paintStereo(
    ui.Canvas canvas,
    ui.Size size, {
    required double pixelRatio,
    required ui.Image video,
    required ui.Image depth,
    required double aspectRatio,
    required StereoSettings settings,
    bool showDepth = false,
    int shownEye = 0,
  }) {
    final rect = containRect(size.width / size.height, aspectRatio);
    final source = settings.source;
    // Gözlük ayarı 2D çıkışta anlamsızdır; orada her zaman sol göz gösterilir.
    final swapEyes =
        (settings.swapEyes && settings.format != OutputFormat.flat) !=
        (source.is3D && source.rightEyeFirst);
    final shader = _stereo.fragmentShader();
    final uniforms = <double>[
      size.width,
      size.height,
      pixelRatio,
      rect.left,
      rect.top,
      rect.width,
      rect.height,
      (showDepth ? 5 : settings.format.shaderIndex).toDouble(),
      source.layout.shaderIndex.toDouble(),
      settings.disparity,
      settings.convergence,
      swapEyes ? 1 : 0,
      settings.ghostReduction,
      packedEyeHeight(video.height / video.width),
      video.height.toDouble(),
      shownEye.toDouble(),
    ];
    for (var i = 0; i < uniforms.length; i++) {
      shader.setFloat(i, uniforms[i]);
    }
    shader
      ..setImageSampler(0, video, filterQuality: ui.FilterQuality.low)
      ..setImageSampler(1, depth, filterQuality: ui.FilterQuality.low);
    canvas.drawRect(ui.Offset.zero & size, ui.Paint()..shader = shader);
    shader.dispose();
  }

  /// HDMI "frame packing" düzeninde iki göz arasında siyah satırlar bulunur:
  /// 1080p için 1920x2205 (45 satır), 720p için 1280x1470 (30 satır).
  static double packedEyeHeight(double heightToWidth) {
    const packed = 2205 / 1920;
    return (heightToWidth - packed).abs() < 0.002 ? 1080 / 2205 : 0.5;
  }

  /// [contentAspect] oranlı videoyu [viewAspect] oranlı görünüme kırpmadan
  /// sığdıran, 0-1 aralığındaki dikdörtgen.
  static ui.Rect containRect(double viewAspect, double contentAspect) {
    if (contentAspect > viewAspect) {
      final height = viewAspect / contentAspect;
      return ui.Rect.fromLTWH(0, (1 - height) / 2, 1, height);
    }
    final width = contentAspect / viewAspect;
    return ui.Rect.fromLTWH((1 - width) / 2, 0, width, 1);
  }
}
