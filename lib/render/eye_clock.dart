import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Decides which eye active glasses should see at each screen refresh.
///
/// Counts elapsed refreshes rather than drawn frames, so a skipped frame
/// doesn't swap the eyes for good.
class EyeClock extends ChangeNotifier {
  /// Below this rate each eye gets so few refreshes that the flicker is
  /// unpleasant.
  static const minRefreshRate = 100.0;

  Duration? _lastVsync;
  double _refreshRate = 0;
  int _refreshes = 0;

  static bool supports(double refreshRate) => refreshRate >= minRefreshRate;

  bool get alternates => supports(_refreshRate);

  /// 0 left, 1 right. Always the left eye if the screen isn't fast enough.
  int get eye => alternates ? _refreshes ~/ _refreshesPerEye % 2 : 0;

  /// Glasses run at about 120 Hz. On a 240 Hz screen each eye stays for two
  /// refreshes, and the picture has fully settled by the second.
  int get _refreshesPerEye => math.max(1, (_refreshRate / 120).round());

  /// How long one eye stays on the screen.
  Duration get eyeDuration =>
      Duration(microseconds: (1e6 * _refreshesPerEye / _refreshRate).round());

  void advance(Duration vsync, double refreshRate) {
    final last = _lastVsync;
    _lastVsync = vsync;
    _refreshRate = refreshRate;
    if (last != null) {
      final elapsed = (vsync - last).inMicroseconds / 1e6;
      _refreshes += (elapsed * refreshRate).round();
    }
    notifyListeners();
  }
}

/// Marks in the top left corner for the Open3DOLED emitter's light sensor.
///
/// The left square is white while the left eye is shown, the right square while
/// the right eye is. The emitter opens and closes the glasses by them, so the
/// timing always matches the screen. Their size must fit the sensor bar, which
/// is why the screen's real size is needed.
class SyncMarks extends StatelessWidget {
  const SyncMarks({super.key, required this.clock, required this.screenInches});

  final EyeClock clock;
  final double screenInches;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final diagonal = math.sqrt(
      size.width * size.width + size.height * size.height,
    );
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _SyncMarksPainter(clock, diagonal / (screenInches * 25.4)),
        ),
      ),
    );
  }
}

class _SyncMarksPainter extends CustomPainter {
  _SyncMarksPainter(this.clock, this.millimeter) : super(repaint: clock);

  final EyeClock clock;
  final double millimeter;

  static const _background = Rect.fromLTWH(0, 0, 43, 20);
  static const _marks = [
    Rect.fromLTWH(0, 0, 15, 10),
    Rect.fromLTWH(18, 0, 15, 10),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (!clock.alternates) return;
    canvas
      ..scale(millimeter)
      ..drawRect(_background, Paint()..color = const Color(0xFF000000))
      ..drawRect(_marks[clock.eye], Paint()..color = const Color(0xFFFFFFFF));
  }

  @override
  bool shouldRepaint(_SyncMarksPainter old) =>
      old.clock != clock || old.millimeter != millimeter;
}
