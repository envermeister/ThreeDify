import 'dart:typed_data';

/// A depth map with one byte per pixel: 0 is farthest, 255 is nearest.
class DepthMap {
  const DepthMap({
    required this.values,
    required this.width,
    required this.height,
    required this.sceneCut,
  });

  final Uint8List values;
  final int width;
  final int height;
  final bool sceneCut;
}

/// Implemented by every method that estimates depth from a single 2D frame.
///
/// Frames arrive in display order, so implementations may keep state over time.
abstract interface class DepthSource {
  /// [rgba] is RGBA8888 data without row padding. [elapsed] is the time since
  /// the previous frame.
  Future<DepthMap> estimate(
    Uint8List rgba,
    int width,
    int height,
    Duration elapsed,
  );

  void dispose();
}
