import 'dart:math' as math;
import 'dart:typed_data';

import '../core/stereo_settings.dart';

/// Art arda gelen karelere bakarak videonun yan yana ya da alt alta 3D olup
/// olmadığına karar verir.
///
/// 3D bir karede iki yarı aynı sahneyi gösterir; aralarında yalnızca küçük yatay
/// kaymalar vardır. Sıradan bir videoda iki yarının ayrıntıları birbirini tutmaz.
class LayoutClassifier {
  static const width = 256;
  static const height = 144;

  static const _matchesNeeded = 4;
  static const _mismatchesNeeded = 8;

  int _sideBySide = 0;
  int _topBottom = 0;
  int _mono = 0;

  /// [width]x[height] boyutlu RGBA kareyi değerlendirir. Yeterince emin
  /// olunduğunda sonucu, aksi halde `null` döner.
  SourceLayout? add(Uint8List rgba) {
    final detail = _highPass(_luma(rgba));
    final sideBySide = _matchRatio(detail, sideBySide: true);
    final topBottom = _matchRatio(detail, sideBySide: false);
    // Karanlık ya da düz karelerden bir şey anlaşılmaz.
    if (sideBySide == null || topBottom == null) return null;

    _sideBySide = _count(_sideBySide, sideBySide);
    _topBottom = _count(_topBottom, topBottom);
    _mono = math.max(sideBySide, topBottom) < 0.4 ? _mono + 1 : 0;
    if (_sideBySide >= _matchesNeeded || _topBottom >= _matchesNeeded) {
      // Tekrarlı desenler ikisine de uyabilir; o zaman karar verilmez.
      if (_sideBySide > 0 && _topBottom > 0) return null;
      return _sideBySide > 0 ? SourceLayout.sideBySide : SourceLayout.topBottom;
    }
    return _mono >= _mismatchesNeeded ? SourceLayout.mono : null;
  }

  static int _count(int previous, double ratio) =>
      ratio > 0.6 ? previous + 1 : 0;

  static Float32List _luma(Uint8List rgba) {
    final luma = Float32List(width * height);
    for (var i = 0, p = 0; i < luma.length; i++, p += 4) {
      luma[i] = 0.25 * rgba[p] + 0.625 * rgba[p + 1] + 0.125 * rgba[p + 2];
    }
    return luma;
  }

  /// Geniş ışık geçişlerini atıp yalnızca ayrıntıyı bırakır.
  static Float32List _highPass(Float32List luma) {
    const radius = 3;
    final rows = Float32List(luma.length);
    final result = Float32List(luma.length);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        var sum = 0.0;
        for (var d = -radius; d <= radius; d++) {
          sum += luma[y * width + (x + d).clamp(0, width - 1)];
        }
        rows[y * width + x] = sum / (2 * radius + 1);
      }
    }
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        var sum = 0.0;
        for (var d = -radius; d <= radius; d++) {
          sum += rows[(y + d).clamp(0, height - 1) * width + x];
        }
        result[y * width + x] = luma[y * width + x] - sum / (2 * radius + 1);
      }
    }
    return result;
  }

  /// Ayrıntı içeren blokların kaçta kaçının diğer yarıda karşılığı var.
  /// Yeterli ayrıntı yoksa `null`.
  static double? _matchRatio(Float32List detail, {required bool sideBySide}) {
    const blockWidth = 16;
    final blockHeight = sideBySide ? 16 : 12;
    final eyeWidth = sideBySide ? width ~/ 2 : width;
    final eyeHeight = sideBySide ? height : height ~/ 2;
    final other = sideBySide ? eyeWidth : eyeHeight * width;
    final reach = eyeWidth ~/ 16;
    final minEnergy = 6.0 * blockWidth * blockHeight;

    var textured = 0;
    var matched = 0;
    for (var by = 0; by + blockHeight <= eyeHeight; by += blockHeight) {
      for (
        var bx = reach;
        bx + blockWidth + reach <= eyeWidth;
        bx += blockWidth
      ) {
        final start = by * width + bx;
        final energy = _energy(detail, start, blockWidth, blockHeight);
        final otherEnergy = _energy(
          detail,
          start + other,
          blockWidth,
          blockHeight,
        );
        if (math.max(energy, otherEnergy) < minEnergy) continue;
        textured++;
        if (energy == 0) continue;
        for (var shift = -reach; shift <= reach; shift++) {
          final target = start + other + shift;
          var product = 0.0;
          var targetEnergy = 0.0;
          for (var y = 0; y < blockHeight; y++) {
            final row = y * width;
            for (var x = 0; x < blockWidth; x++) {
              final b = detail[target + row + x];
              product += detail[start + row + x] * b;
              targetEnergy += b * b;
            }
          }
          if (product > 0 && product * product > 0.5 * energy * targetEnergy) {
            matched++;
            break;
          }
        }
      }
    }
    return textured < 10 ? null : matched / textured;
  }

  static double _energy(Float32List detail, int start, int w, int h) {
    var sum = 0.0;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final v = detail[start + y * width + x];
        sum += v * v;
      }
    }
    return sum;
  }
}
