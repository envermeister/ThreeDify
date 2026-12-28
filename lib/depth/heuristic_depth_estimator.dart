import 'dart:math' as math;
import 'dart:typed_data';

import 'depth_source.dart';

/// Estimates approximate depth from the cues in a single-camera picture.
///
/// Combines ground plane, motion parallax, sharpness, skin and warm colours,
/// and sky, fits the result to object edges (guided filter), and smooths it
/// over time to prevent flicker.
class HeuristicDepthEstimator {
  static const _blockSize = 8;
  static const _searchX = 7;
  static const _searchY = 4;
  static const _histogramBins = 32;

  int _width = 0;
  int _height = 0;
  bool _hasHistory = false;

  Float32List _luma = Float32List(0);
  Float32List _previousLuma = Float32List(0);
  Float32List _cb = Float32List(0);
  Float32List _cr = Float32List(0);
  Float32List _detail = Float32List(0);
  Float32List _skin = Float32List(0);
  Float32List _raw = Float32List(0);
  Float32List _filtered = Float32List(0);
  Float32List _depth = Float32List(0);
  Float32List _scratchA = Float32List(0);
  Float32List _scratchB = Float32List(0);
  Float32List _scratchC = Float32List(0);
  Float32List _scratchD = Float32List(0);
  Float32List _scratchTmp = Float32List(0);

  int _blocksX = 0;
  int _blocksY = 0;
  Float32List _motion = Float32List(0);
  Int8List _vectorX = Int8List(0);
  Int8List _vectorY = Int8List(0);
  Uint8List _reliable = Uint8List(0);

  Float32List _histogram = Float32List(_histogramBins * 3);
  Float32List _previousHistogram = Float32List(_histogramBins * 3);

  int _bar = 0;
  int _pendingBarFrames = 0;
  double _low = 0;
  double _high = 1;

  DepthMap process(Uint8List rgba, int width, int height, Duration elapsed) {
    assert(rgba.length >= width * height * 4);
    if (width != _width || height != _height) _allocate(width, height);

    final dt = (elapsed.inMicroseconds / 1e6).clamp(0.001, 0.5);
    _convert(rgba);
    final sceneCut = !_hasHistory || _isSceneCut();
    if (sceneCut) {
      _motion.fillRange(0, _motion.length, 0);
    } else {
      _updateMotion(dt);
    }
    _updateBars(sceneCut);
    _computeDetail();
    _computeSkin();
    _combineCues();
    _guidedFilter(_raw, _filtered, radius: 8, epsilon: 0.004);
    _normalize(sceneCut, dt);
    _smoothOverTime(sceneCut, dt);
    final result = _export();

    final luma = _previousLuma;
    _previousLuma = _luma;
    _luma = luma;
    final histogram = _previousHistogram;
    _previousHistogram = _histogram;
    _histogram = histogram;
    _hasHistory = true;

    return DepthMap(
      values: result,
      width: width,
      height: height,
      sceneCut: sceneCut,
    );
  }

  void _allocate(int width, int height) {
    _width = width;
    _height = height;
    _hasHistory = false;
    _bar = 0;
    _pendingBarFrames = 0;
    final n = width * height;
    _luma = Float32List(n);
    _previousLuma = Float32List(n);
    _cb = Float32List(n);
    _cr = Float32List(n);
    _detail = Float32List(n);
    _skin = Float32List(n);
    _raw = Float32List(n);
    _filtered = Float32List(n);
    _depth = Float32List(n);
    _scratchA = Float32List(n);
    _scratchB = Float32List(n);
    _scratchC = Float32List(n);
    _scratchD = Float32List(n);
    _scratchTmp = Float32List(n);
    _blocksX = math.max(1, width ~/ _blockSize);
    _blocksY = math.max(1, height ~/ _blockSize);
    final blocks = _blocksX * _blocksY;
    _motion = Float32List(blocks);
    _vectorX = Int8List(blocks);
    _vectorY = Int8List(blocks);
    _reliable = Uint8List(blocks);
  }

  void _convert(Uint8List rgba) {
    final n = _width * _height;
    _histogram.fillRange(0, _histogram.length, 0);
    final weight = 1 / n;
    for (var i = 0, p = 0; i < n; i++, p += 4) {
      final r = rgba[p] / 255;
      final g = rgba[p + 1] / 255;
      final b = rgba[p + 2] / 255;
      final y = 0.2126 * r + 0.7152 * g + 0.0722 * b;
      final cb = (b - y) * 0.5389;
      final cr = (r - y) * 0.6350;
      _luma[i] = y;
      _cb[i] = cb;
      _cr[i] = cr;
      _histogram[_bin(y)] += weight;
      _histogram[_histogramBins + _bin(cb + 0.5)] += weight;
      _histogram[2 * _histogramBins + _bin(cr + 0.5)] += weight;
    }
  }

  static int _bin(double v) =>
      (v * _histogramBins).toInt().clamp(0, _histogramBins - 1);

  bool _isSceneCut() {
    var histogramDistance = 0.0;
    for (var i = 0; i < _histogram.length; i++) {
      histogramDistance += (_histogram[i] - _previousHistogram[i]).abs();
    }
    histogramDistance /= 6;

    var difference = 0.0;
    final n = _luma.length;
    for (var i = 0; i < n; i += 2) {
      difference += (_luma[i] - _previousLuma[i]).abs();
    }
    difference /= n / 2;

    return (histogramDistance > 0.3 && difference > 0.08) || difference > 0.28;
  }

  void _updateMotion(double dt) {
    final vxs = <int>[];
    final vys = <int>[];
    for (var by = 0; by < _blocksY; by++) {
      for (var bx = 0; bx < _blocksX; bx++) {
        final block = by * _blocksX + bx;
        _matchBlock(block, bx * _blockSize, by * _blockSize);
        if (_reliable[block] == 1) {
          vxs.add(_vectorX[block]);
          vys.add(_vectorY[block]);
        }
      }
    }

    final decay = math.exp(-dt / 1.2);
    if (vxs.length < 4) {
      for (var i = 0; i < _motion.length; i++) {
        _motion[i] *= decay;
      }
      return;
    }

    vxs.sort();
    vys.sort();
    final globalX = vxs[vxs.length ~/ 2].toDouble();
    final globalY = vys[vys.length ~/ 2].toDouble();
    final globalSpeed = math.sqrt(globalX * globalX + globalY * globalY);

    for (var i = 0; i < _motion.length; i++) {
      var cue = 0.0;
      if (_reliable[i] == 1) {
        final rx = _vectorX[i] - globalX;
        final ry = _vectorY[i] - globalY;
        if (globalSpeed >= 1) {
          // When the camera pans, near objects move faster than the background.
          cue = (rx * globalX + ry * globalY) / globalSpeed / 3;
        } else {
          cue = math.sqrt(rx * rx + ry * ry) / 2.5;
        }
      }
      _motion[i] = math.max(_motion[i] * decay, cue.clamp(0.0, 1.0));
    }
  }

  void _matchBlock(int block, int x0, int y0) {
    var mean = 0.0;
    var still = 0.0;
    for (var y = y0; y < y0 + _blockSize; y++) {
      for (var x = x0; x < x0 + _blockSize; x++) {
        final i = y * _width + x;
        mean += _luma[i];
        still += (_luma[i] - _previousLuma[i]).abs();
      }
    }
    mean /= _blockSize * _blockSize;
    var texture = 0.0;
    for (var y = y0; y < y0 + _blockSize; y++) {
      for (var x = x0; x < x0 + _blockSize; x++) {
        texture += (_luma[y * _width + x] - mean).abs();
      }
    }

    _vectorX[block] = 0;
    _vectorY[block] = 0;
    _reliable[block] = texture > 1.2 ? 1 : 0;
    if (_reliable[block] == 0 || still < 0.5) return;

    var best = still;
    var bestX = 0;
    var bestY = 0;
    for (var dy = -_searchY; dy <= _searchY; dy++) {
      if (y0 - dy < 0 || y0 - dy + _blockSize > _height) continue;
      for (var dx = -_searchX; dx <= _searchX; dx++) {
        if (x0 - dx < 0 || x0 - dx + _blockSize > _width) continue;
        var sad = 0.02 * (dx.abs() + dy.abs());
        for (var y = 0; y < _blockSize && sad < best; y++) {
          final current = (y0 + y) * _width + x0;
          final previous = (y0 + y - dy) * _width + x0 - dx;
          for (var x = 0; x < _blockSize; x++) {
            sad += (_luma[current + x] - _previousLuma[previous + x]).abs();
          }
        }
        if (sad < best) {
          best = sad;
          bestX = dx;
          bestY = dy;
        }
      }
    }

    if (best < still * 0.7) {
      _vectorX[block] = bestX;
      _vectorY[block] = bestY;
    } else {
      _reliable[block] = 0;
    }
  }

  /// Finds the black cinema bars at the top and bottom. Bars shrink at once but
  /// only grow if they persist, so that dark scenes aren't taken for bars.
  void _updateBars(bool sceneCut) {
    final limit = _height ~/ 4;
    var top = 0;
    while (top < limit && _rowIsBlack(top)) {
      top++;
    }
    var bottom = 0;
    while (bottom < limit && _rowIsBlack(_height - 1 - bottom)) {
      bottom++;
    }
    final detected = top == limit || (top - bottom).abs() > 2
        ? 0
        : math.min(top, bottom);
    if (detected < _bar) {
      _bar = detected;
      _pendingBarFrames = 0;
    } else if (detected > _bar) {
      if (!_hasHistory || ++_pendingBarFrames > 20) {
        _bar = detected;
        _pendingBarFrames = 0;
      }
    } else {
      _pendingBarFrames = 0;
    }
  }

  bool _rowIsBlack(int row) {
    final start = row * _width;
    for (var i = start; i < start + _width; i++) {
      if (_luma[i] > 0.05) return false;
    }
    return true;
  }

  void _computeDetail() {
    _boxBlur(_luma, _scratchA, 1);
    for (var i = 0; i < _detail.length; i++) {
      _scratchB[i] = (_luma[i] - _scratchA[i]).abs();
    }
    _boxBlur(_scratchB, _detail, 5);
    final scale = 1 / math.max(_percentile(_detail, 0.95, 0.25), 0.006);
    for (var i = 0; i < _detail.length; i++) {
      _detail[i] = math.min(1, _detail[i] * scale);
    }
  }

  void _computeSkin() {
    for (var i = 0; i < _skin.length; i++) {
      final cr = (_cr[i] - 0.085) / 0.06;
      final cb = (_cb[i] + 0.075) / 0.06;
      final match = math.max(0.0, 1 - (cr * cr + cb * cb) / 2.2);
      _scratchA[i] = _luma[i] > 0.15 ? match : 0;
    }
    _boxBlur(_scratchA, _skin, 3);
  }

  void _combineCues() {
    final activeHeight = math.max(1, _height - 2 * _bar);
    for (var y = 0; y < _height; y++) {
      final t = ((y - _bar + 0.5) / activeHeight).clamp(0.0, 1.0);
      final skyBand = (1 - t / 0.6).clamp(0.0, 1.0);
      final blockY = ((y + 0.5) / _blockSize - 0.5).clamp(0.0, _blocksY - 1.0);
      final by0 = blockY.toInt();
      final by1 = math.min(by0 + 1, _blocksY - 1);
      final fy = blockY - by0;
      final centerY = (t - 0.62) / 0.45;
      for (var x = 0; x < _width; x++) {
        final i = y * _width + x;
        final centerX = ((x + 0.5) / _width - 0.5) / 0.32;
        final center = math.exp(-(centerX * centerX + centerY * centerY));

        final blockX = ((x + 0.5) / _blockSize - 0.5).clamp(
          0.0,
          _blocksX - 1.0,
        );
        final bx0 = blockX.toInt();
        final bx1 = math.min(bx0 + 1, _blocksX - 1);
        final fx = blockX - bx0;
        final motion =
            (_motion[by0 * _blocksX + bx0] * (1 - fx) +
                    _motion[by0 * _blocksX + bx1] * fx) *
                (1 - fy) +
            (_motion[by1 * _blocksX + bx0] * (1 - fx) +
                    _motion[by1 * _blocksX + bx1] * fx) *
                fy;

        final warmth = (0.5 + (_cr[i] - _cb[i]) * 1.6).clamp(0.0, 1.0);
        final skyColor = math.max(
          (_cb[i] * 9).clamp(0.0, 1.0),
          ((_luma[i] - 0.7) * 4).clamp(0.0, 1.0),
        );
        final sky = skyBand * skyColor * (1 - _detail[i]);

        _raw[i] =
            0.40 * t +
            0.12 * center +
            0.08 * warmth +
            0.16 * _skin[i] +
            0.12 * _detail[i] +
            0.30 * motion -
            0.20 * sky;
      }
    }
  }

  void _normalize(bool sceneCut, double dt) {
    final low = _percentile(_filtered, 0.03, 1.4, offset: 0.3);
    final high = _percentile(_filtered, 0.97, 1.4, offset: 0.3);
    if (sceneCut) {
      _low = low;
      _high = high;
    } else {
      final rate = 1 - math.exp(-dt / 0.6);
      _low += (low - _low) * rate;
      _high += (high - _high) * rate;
    }
    final middle = (_low + _high) / 2;
    final scale = 0.9 / math.max(_high - _low, 0.25);
    for (var i = 0; i < _filtered.length; i++) {
      _filtered[i] = (0.5 + (_filtered[i] - middle) * scale).clamp(0.0, 1.0);
    }
  }

  void _smoothOverTime(bool sceneCut, double dt) {
    if (sceneCut) {
      _depth.setAll(0, _filtered);
      return;
    }
    for (var i = 0; i < _luma.length; i++) {
      _scratchA[i] = (_luma[i] - _previousLuma[i]).abs();
    }
    _boxBlur(_scratchA, _scratchB, 2);
    final slow = 1 - math.exp(-dt / 0.30);
    final fast = 1 - math.exp(-dt / 0.05);
    for (var i = 0; i < _depth.length; i++) {
      final change = math.min(1.0, _scratchB[i] * 12);
      final rate = slow + (fast - slow) * change;
      _depth[i] += (_filtered[i] - _depth[i]) * rate;
    }
  }

  Uint8List _export() {
    final out = Uint8List(_depth.length);
    for (var y = 0; y < _height; y++) {
      final source = y.clamp(_bar, _height - 1 - _bar) * _width;
      final target = y * _width;
      for (var x = 0; x < _width; x++) {
        out[target + x] = (_depth[source + x] * 255).round().clamp(0, 255);
      }
    }
    return out;
  }

  double _percentile(
    Float32List values,
    double fraction,
    double range, {
    double offset = 0,
  }) {
    const bins = 256;
    final counts = Uint32List(bins);
    final scale = bins / range;
    for (final v in values) {
      counts[((v + offset) * scale).toInt().clamp(0, bins - 1)]++;
    }
    final target = values.length * fraction;
    var sum = 0;
    for (var i = 0; i < bins; i++) {
      sum += counts[i];
      if (sum >= target) return (i + 0.5) / scale - offset;
    }
    return range - offset;
  }

  void _guidedFilter(
    Float32List input,
    Float32List output, {
    required int radius,
    required double epsilon,
  }) {
    final n = input.length;
    final meanGuide = _scratchA;
    final meanInput = _scratchB;
    final a = _scratchC;
    final b = _scratchD;
    _boxBlur(_luma, meanGuide, radius);
    _boxBlur(input, meanInput, radius);
    for (var i = 0; i < n; i++) {
      output[i] = _luma[i] * input[i];
    }
    _boxBlur(output, a, radius);
    for (var i = 0; i < n; i++) {
      output[i] = _luma[i] * _luma[i];
    }
    _boxBlur(output, b, radius);
    for (var i = 0; i < n; i++) {
      final variance = b[i] - meanGuide[i] * meanGuide[i];
      final covariance = a[i] - meanGuide[i] * meanInput[i];
      final slope = covariance / (variance + epsilon);
      a[i] = slope;
      b[i] = meanInput[i] - slope * meanGuide[i];
    }
    _boxBlur(a, meanGuide, radius);
    _boxBlur(b, meanInput, radius);
    for (var i = 0; i < n; i++) {
      output[i] = meanGuide[i] * _luma[i] + meanInput[i];
    }
  }

  void _boxBlur(Float32List input, Float32List output, int radius) {
    final tmp = _scratchTmp;
    for (var y = 0; y < _height; y++) {
      final row = y * _width;
      var sum = 0.0;
      var count = 0;
      for (var x = 0; x <= math.min(radius, _width - 1); x++) {
        sum += input[row + x];
        count++;
      }
      for (var x = 0; x < _width; x++) {
        tmp[row + x] = sum / count;
        final enter = x + radius + 1;
        final leave = x - radius;
        if (enter < _width) {
          sum += input[row + enter];
          count++;
        }
        if (leave >= 0) {
          sum -= input[row + leave];
          count--;
        }
      }
    }
    for (var x = 0; x < _width; x++) {
      var sum = 0.0;
      var count = 0;
      for (var y = 0; y <= math.min(radius, _height - 1); y++) {
        sum += tmp[y * _width + x];
        count++;
      }
      for (var y = 0; y < _height; y++) {
        output[y * _width + x] = sum / count;
        final enter = y + radius + 1;
        final leave = y - radius;
        if (enter < _height) {
          sum += tmp[enter * _width + x];
          count++;
        }
        if (leave >= 0) {
          sum -= tmp[leave * _width + x];
          count--;
        }
      }
    }
  }
}
