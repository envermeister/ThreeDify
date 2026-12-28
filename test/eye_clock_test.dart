import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:threedify/render/eye_clock.dart';

/// [refreshes] numaralı ekran yenilemelerinde çizilen kareler için gösterilen
/// gözler.
List<int> eyesAt(
  Iterable<int> refreshes, {
  double reported = 120,
  double actual = 120,
  double jitter = 0,
}) {
  final clock = EyeClock();
  final random = math.Random(1);
  final eyes = <int>[];
  for (final n in refreshes) {
    final offset = (random.nextDouble() - 0.5) * jitter;
    clock.advance(
      Duration(microseconds: ((n + offset) * 1e6 / actual).round()),
      reported,
    );
    eyes.add(clock.eye);
  }
  clock.dispose();
  return eyes;
}

void main() {
  test('her yenilemede göz değişir', () {
    expect(eyesAt([0, 1, 2, 3, 4]), [0, 1, 0, 1, 0]);
  });

  test('atlanan kareler gözlerin sırasını kaydırmaz', () {
    const drawn = [0, 1, 3, 4, 7, 8, 9, 12];
    expect(eyesAt(drawn), [for (final n in drawn) n % 2]);
  });

  test('zaman damgası oynasa ve hız tam 120 olmasa da sıra bozulmaz', () {
    // Bir saatlik oynatma.
    const count = 120 * 3600;
    final eyes = eyesAt(Iterable.generate(count), actual: 119.88, jitter: 0.3);
    expect([for (var n = 0; n < count; n++) n % 2], eyes);
  });

  test('240 Hz ekranda her göz iki yenileme kalır', () {
    expect(eyesAt([0, 1, 2, 3, 4, 5], reported: 240, actual: 240), [
      0,
      0,
      1,
      1,
      0,
      0,
    ]);
  });

  test('yavaş ekranda gözler hiç değişmez', () {
    expect(eyesAt([0, 1, 2, 3], reported: 60, actual: 60), [0, 0, 0, 0]);
  });
}
