import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../app.dart';

/// Draws a test card with the left eye's picture on the left and the right
/// eye's on the right.
///
/// "LEFT" exists only in the left eye and "RIGHT" only in the right eye. The
/// three circles are drawn with different eye offsets, so they sit at different
/// distances when 3D works.
ui.Image renderTestPattern({int eyeWidth = 1920, int eyeHeight = 1080}) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final size = Size(eyeWidth.toDouble(), eyeHeight.toDouble());
  for (final isLeft in [true, false]) {
    canvas
      ..save()
      ..translate(isLeft ? 0 : size.width, 0)
      ..clipRect(Offset.zero & size);
    _paintEye(canvas, size, isLeft: isLeft);
    canvas.restore();
  }
  final picture = recorder.endRecording();
  final image = picture.toImageSync(eyeWidth * 2, eyeHeight);
  picture.dispose();
  return image;
}

void _paintEye(Canvas canvas, Size size, {required bool isLeft}) {
  final unit = size.height / 100;
  canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF20252C));

  final grid = Paint()
    ..color = const Color(0xFF39414B)
    ..strokeWidth = unit * 0.3;
  for (var x = 0.0; x <= size.width; x += size.width / 16) {
    canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
  }
  for (var y = 0.0; y <= size.height; y += size.height / 9) {
    canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
  }

  _paintText(
    canvas,
    isLeft ? 'LEFT' : 'RIGHT',
    Offset(size.width * (isLeft ? 0.22 : 0.78), size.height * 0.27),
    unit * 17,
    isLeft ? AppColors.leftEye : AppColors.rightEye,
  );

  const circles = [
    (0.25, 'behind', -0.012),
    (0.50, 'screen', 0.0),
    (0.75, 'in front', 0.012),
  ];
  for (final (x, label, disparity) in circles) {
    final shift = (isLeft ? 0.5 : -0.5) * disparity * size.width;
    final center = Offset(size.width * x + shift, size.height * 0.6);
    canvas.drawCircle(center, unit * 11, Paint()..color = AppColors.text);
    _paintText(canvas, label, center, unit * 4.4, AppColors.background);
  }
}

void _paintText(
  Canvas canvas,
  String text,
  Offset center,
  double fontSize,
  Color color,
) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        fontSize: fontSize,
        fontWeight: FontWeight.w800,
        color: color,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  painter.paint(canvas, center - Offset(painter.width / 2, painter.height / 2));
  painter.dispose();
}
