import 'package:flutter/material.dart';

import '../app.dart';
import '../render/eye_clock.dart';

/// Shows in slow motion whether the screen is fast enough for active glasses.
/// The middle square turns black and white with each eye; the still squares
/// beside it are the darkest and brightest shades it should reach.
class SpeedTestPainter extends CustomPainter {
  SpeedTestPainter(this.clock) : super(repaint: clock);

  final EyeClock clock;

  /// 10% and 90% of the light: at most a tenth leaks to the other eye.
  static const _darkEnough = Color(0xFF595959);
  static const _brightEnough = Color(0xFFF3F3F3);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = AppColors.background);
    final side = size.shortestSide * 0.24;
    final top = size.height * 0.16;
    void square(double centerX, Color color, String label) {
      final rect = Rect.fromLTWH(centerX - side / 2, top, side, side);
      canvas.drawRect(rect, Paint()..color = color);
      final text = TextPainter(
        text: TextSpan(
          text: label,
          style: const TextStyle(fontSize: 15, color: AppColors.muted),
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: side * 1.3);
      text
        ..paint(canvas, Offset(centerX - text.width / 2, rect.bottom + 12))
        ..dispose();
    }

    final center = size.width / 2;
    square(center - side * 1.4, _darkEnough, 'Must get this dark');
    square(
      center,
      clock.eye == 0 ? const Color(0xFF000000) : const Color(0xFFFFFFFF),
      'Film this one',
    );
    square(center + side * 1.4, _brightEnough, 'Must get this bright');
  }

  @override
  bool shouldRepaint(SpeedTestPainter old) => old.clock != clock;
}
