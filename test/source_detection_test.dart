import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:threedify/core/recents_store.dart';
import 'package:threedify/core/stereo_settings.dart';
import 'package:threedify/render/stereo_shaders.dart';
import 'package:threedify/render/stereo_view.dart';
import 'package:threedify/stereo/file_name_layout.dart';
import 'package:threedify/stereo/layout_classifier.dart';

const _width = LayoutClassifier.width;
const _height = LayoutClassifier.height;

/// A scene of random blobs sliding to the right.
double Function(double x, double y) _scene(int seed) {
  final random = math.Random(seed);
  final spots = [
    for (var i = 0; i < 260; i++)
      (
        x: random.nextDouble() * 1.4 - 0.2,
        y: random.nextDouble(),
        radius: 0.01 + random.nextDouble() * 0.03,
        light: random.nextDouble() * 160 - 80,
        depth: random.nextDouble(),
      ),
  ];
  return (x, y) {
    var value = 110.0;
    for (final s in spots) {
      final dx = (x - s.x) / s.radius;
      final dy = (y - s.y) / s.radius / (16 / 9);
      final d = dx * dx + dy * dy;
      if (d < 6) value += s.light * math.exp(-d);
    }
    return value.clamp(0, 255);
  };
}

Uint8List _frame(double Function(double x, double y) color) {
  final rgba = Uint8List(_width * _height * 4);
  for (var y = 0, p = 0; y < _height; y++) {
    for (var x = 0; x < _width; x++, p += 4) {
      final v = color((x + 0.5) / _width, (y + 0.5) / _height).round();
      rgba[p] = rgba[p + 1] = rgba[p + 2] = v;
      rgba[p + 3] = 255;
    }
  }
  return rgba;
}

SourceLayout? _classify(Uint8List Function(int frame) frames) {
  final classifier = LayoutClassifier();
  for (var i = 0; i < 12; i++) {
    final result = classifier.add(frames(i));
    if (result != null) return result;
  }
  return null;
}

void main() {
  test('recognises 3D tags in file names', () {
    const sideBySide = StereoSource(SourceLayout.sideBySide);
    const topBottom = StereoSource(SourceLayout.topBottom);
    final names = {
      'Avatar.2009.3D.HSBS.1080p.BluRay.x264.mkv': sideBySide,
      'Gravity.2013.1080p.3D.Half-SBS.x264.mkv': sideBySide,
      'Film (3D Full SBS).mkv': sideBySide,
      'Uzay 3D Side by Side.mp4': sideBySide,
      'Pi.2012.3D.H-OU.1080p.mkv': topBottom,
      'Hugo.3D.HTAB.mkv': topBottom,
      'bbb_3D_abl.mp4': topBottom,
      'film 3d top-bottom.mkv': topBottom,
      'Konser.3D.HSBS.RL.mkv': const StereoSource(
        SourceLayout.sideBySide,
        rightEyeFirst: true,
      ),
      // A channel name, ordinary words and 3D files with an unclear layout.
      'SBS Inkigayo 2024 E01.mkv': null,
      'Guitar tab lesson.mp4': null,
      'Un film ou deux.mkv': null,
      'Avatar.3D.1080p.mkv': null,
      'tatil.mov': null,
    };
    names.forEach(
      (name, expected) =>
          expect(layoutFromFileName(name), expected, reason: name),
    );
  });

  test(
    'recognises side by side and top and bottom frames from the picture',
    () {
      Uint8List stereo(int i, {required bool sideBySide}) {
        final scene = _scene(i ~/ 3);
        return _frame((x, y) {
          final along = sideBySide ? x : y;
          final right = along >= 0.5;
          final inside = along * 2 - (right ? 1 : 0);
          final shift = right ? 0.02 : 0.0;
          return sideBySide
              ? scene(inside + shift, y)
              : scene(x + shift, inside);
        });
      }

      expect(
        _classify((i) => stereo(i, sideBySide: true)),
        SourceLayout.sideBySide,
      );
      expect(
        _classify((i) => stereo(i, sideBySide: false)),
        SourceLayout.topBottom,
      );
    },
  );

  test('2D video stays 2D and empty frames decide nothing', () {
    expect(_classify((i) => _frame(_scene(100 + i ~/ 3))), SourceLayout.mono);
    expect(_classify((_) => _frame((_, _) => 0)), isNull);
    expect(_classify((_) => _frame((x, y) => 40 + 100 * x)), isNull);
    // A repeating pattern with identical halves fits both layouts.
    expect(
      _classify(
        (_) => _frame(
          (x, y) =>
              128 +
              90 * math.sin(x * 32 * math.pi) * math.sin(y * 24 * math.pi),
        ),
      ),
      isNull,
    );
  });

  test('eye ratio in 3D frames with an unusual ratio or a gap', () {
    const wide = 16 / 9;
    double eye(double width, double height, SourceLayout layout) =>
        eyeAspectRatio(width / height, layout);
    // Half side by side file with the ratio stated for one eye
    expect(eye(960, 1080, SourceLayout.sideBySide), closeTo(wide, 1e-9));
    expect(eye(1920, 540, SourceLayout.topBottom), closeTo(wide, 1e-9));
    // Cinema ratio, full resolution per eye
    expect(eye(3840, 800, SourceLayout.sideBySide), closeTo(2.4, 1e-9));
    // HDMI frame packing
    expect(eye(1920, 2205, SourceLayout.topBottom), closeTo(wide, 1e-9));
    expect(eye(1280, 1470, SourceLayout.topBottom), closeTo(wide, 1e-9));
    expect(StereoShaders.packedEyeHeight(2160 / 1920), 0.5);
  });

  test('a 3D video watched in 2D is still split', () {
    const flat = StereoSettings(format: OutputFormat.flat);
    expect(flat.needsPipeline, isFalse);
    expect(
      flat
          .copyWith(source: const StereoSource(SourceLayout.sideBySide))
          .needsPipeline,
      isTrue,
    );
  });

  test('a layout chosen by hand is remembered for that video', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    const uri = 'https://a.com/film.mp4';
    const chosen = StereoSource(SourceLayout.topBottom, rightEyeFirst: true);
    RecentsStore(prefs)
      ..add(RecentItem.fromUri(uri))
      ..updateSource(uri, chosen)
      ..updatePosition(
        uri,
        const Duration(seconds: 60),
        const Duration(seconds: 600),
      );

    final reopened = RecentsStore(prefs);
    expect(reopened.sourceOf(uri), chosen);
    expect(reopened.value.single.position, const Duration(seconds: 60));
    reopened.updateSource(uri, null);
    expect(RecentsStore(prefs).sourceOf(uri), isNull);
  });
}
