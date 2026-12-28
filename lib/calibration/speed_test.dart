import 'package:flutter/material.dart';

import '../app.dart';
import '../render/eye_clock.dart';

/// Ekranın aktif gözlük için yeterince hızlı olup olmadığını ağır çekimde
/// gösterir. Ortadaki kare her göz değişiminde siyah ve beyaz olur; yanlardaki
/// durağan kareler geçişin ulaşması gereken en koyu ve en açık tonlardır.
class SpeedTestPainter extends CustomPainter {
  SpeedTestPainter(this.clock) : super(repaint: clock);

  final EyeClock clock;

  /// Işığın %10'u ve %90'ı: diğer göze en fazla onda biri sızar.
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
