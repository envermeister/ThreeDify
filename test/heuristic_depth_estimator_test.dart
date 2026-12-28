import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:threedify/depth/depth_source.dart';
import 'package:threedify/depth/heuristic_depth_estimator.dart';

const w = 160;
const h = 90;
const frameTime = Duration(milliseconds: 40);

typedef Rgb = (int, int, int);

Uint8List render(Rgb Function(int x, int y) color) {
  final out = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final (r, g, b) = color(x, y);
      final i = (y * w + x) * 4;
      out[i] = r;
      out[i + 1] = g;
      out[i + 2] = b;
      out[i + 3] = 255;
    }
  }
  return out;
}

double mean(DepthMap map, int x0, int y0, int x1, int y1) {
  var sum = 0.0;
  for (var y = y0; y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      sum += map.values[y * w + x];
    }
  }
  return sum / ((x1 - x0) * (y1 - y0));
}

/// A grey texture without repetition, so the motion search has something to
/// hold on to.
int noise(int x, int y, int seed) {
  final v = math.sin(x * 12.9898 + y * 78.233 + seed * 37.719) * 43758.5453;
  return ((v - v.floorToDouble()) * 90).toInt();
}

void main() {
  test('the sky stays far and the ground near', () {
    final frame = render(
      (x, y) => y < 40
          ? (110, 160, 230)
          : (90 + noise(x, y, 1), 80 + noise(x, y, 1), 50),
    );
    final map = HeuristicDepthEstimator().process(frame, w, h, frameTime);
    expect(mean(map, 0, 75, w, 90), greaterThan(mean(map, 0, 0, w, 20) + 90));
  });

  test('an object moving in front of a still background comes closer', () {
    final estimator = HeuristicDepthEstimator();
    late DepthMap map;
    for (var frame = 0; frame < 20; frame++) {
      final left = 20 + frame * 3;
      map = estimator.process(
        render((x, y) {
          final inside = x >= left && x < left + 32 && y >= 24 && y < 56;
          final v = inside
              ? 130 + noise(x - left, y, 2)
              : 40 + noise(x, y, 3) ~/ 2;
          return (v, v, v);
        }),
        w,
        h,
        frameTime,
      );
    }
    const left = 20 + 19 * 3;
    final object = mean(map, left + 8, 30, left + 24, 50);
    final sameRowBackground = mean(map, 125, 30, 155, 50);
    expect(object, greaterThan(sameRowBackground + 25));
  });

  test('detects scene cuts but not ordinary motion', () {
    final estimator = HeuristicDepthEstimator();
    Uint8List sceneA(int shift) => render((x, y) {
      final v = 60 + noise(x + shift, y, 4);
      return (v, v, v ~/ 2);
    });
    final sceneB = render((x, y) => (200, 210, 160 + noise(x, y, 5)));

    expect(estimator.process(sceneA(0), w, h, frameTime).sceneCut, isTrue);
    for (var i = 1; i < 6; i++) {
      expect(estimator.process(sceneA(i), w, h, frameTime).sceneCut, isFalse);
    }
    expect(estimator.process(sceneB, w, h, frameTime).sceneCut, isTrue);
  });

  test('depth does not flicker on a still picture', () {
    final estimator = HeuristicDepthEstimator();
    final random = math.Random(7);
    Uint8List grainy() => render((x, y) {
      final v = 70 + noise(x, y, 6) + random.nextInt(7) - 3;
      return (v, v, v);
    });
    for (var i = 0; i < 30; i++) {
      estimator.process(grainy(), w, h, frameTime);
    }
    final before = estimator.process(grainy(), w, h, frameTime);
    final after = estimator.process(grainy(), w, h, frameTime);
    var worst = 0;
    for (var i = 0; i < before.values.length; i++) {
      worst = math.max(worst, (before.values[i] - after.values[i]).abs());
    }
    expect(worst, lessThanOrEqualTo(3));
  });

  test('black bars do not shift the ground plane', () {
    const bar = 12;
    final map = HeuristicDepthEstimator().process(
      render((x, y) {
        if (y < bar || y >= h - bar) return (0, 0, 0);
        final v = 80 + noise(x, y, 8);
        return (v, v, v);
      }),
      w,
      h,
      frameTime,
    );
    final lastPictureRow = mean(map, 0, h - bar - 1, w, h - bar);
    expect(mean(map, 0, h - 4, w, h), closeTo(lastPictureRow, 0.01));
    expect(mean(map, 0, h - bar - 8, w, h - bar), greaterThan(150));
    expect(mean(map, 0, bar, w, bar + 8), lessThan(110));
  });

  test('an all-black frame and a size change cause no errors', () {
    final estimator = HeuristicDepthEstimator();
    estimator.process(Uint8List(w * h * 4), w, h, frameTime);
    final map = estimator.process(Uint8List(90 * 160 * 4), 90, 160, frameTime);
    expect(map.values.length, 90 * 160);
  });

  test('the time per frame is enough for real time', () {
    final estimator = HeuristicDepthEstimator();
    final frames = [
      for (var s = 0; s < 8; s++)
        render((x, y) {
          final v = 60 + noise(x + s * 2, y, 9);
          return (v, v ~/ 2, v);
        }),
    ];
    for (final f in frames) {
      estimator.process(f, w, h, frameTime);
    }
    final watch = Stopwatch()..start();
    for (var i = 0; i < 80; i++) {
      estimator.process(frames[i % 8], w, h, frameTime);
    }
    final perFrame = watch.elapsedMicroseconds / 80 / 1000;
    // ignore: avoid_print
    print('Depth: ${perFrame.toStringAsFixed(2)} ms per frame');
    expect(perFrame, lessThan(20));
  });
}
