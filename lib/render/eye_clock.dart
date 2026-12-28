import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Aktif gözlükte her ekran yenilemesinde hangi gözün gösterileceğini belirler.
///
/// Sıra çizilen karelere değil geçen yenilemelere göre sayılır. Bu yüzden atlanan
/// bir kare gözleri kalıcı olarak yer değiştirmez.
class EyeClock extends ChangeNotifier {
  /// Daha yavaş ekranda göz başına düşen yenileme rahatsız edici biçimde titrer.
  static const minRefreshRate = 100.0;

  Duration? _lastVsync;
  double _refreshRate = 0;
  int _refreshes = 0;

  static bool supports(double refreshRate) => refreshRate >= minRefreshRate;

  bool get alternates => supports(_refreshRate);

  /// 0 sol, 1 sağ. Ekran yeterince hızlı değilse hep sol göz.
  int get eye => alternates ? _refreshes ~/ _refreshesPerEye % 2 : 0;

  /// Gözlükler yaklaşık 120 Hz ile çalışır; 240 Hz ekranda her göz iki yenileme
  /// durur, ikincisinde görüntü tamamen oturmuş olur.
  int get _refreshesPerEye => math.max(1, (_refreshRate / 120).round());

  /// Bir gözün ekranda kaldığı süre.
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

/// Open3DOLED vericisinin ışık sensörü için sol üst köşedeki işaretler.
///
/// Sol göz gösterilirken soldaki, sağ göz gösterilirken sağdaki kare beyazdır.
/// Verici gözlüğü buna göre açıp kapattığından zamanlama ekranla hep uyuşur.
/// Ölçüler sensör çubuğuna uymalıdır; bu yüzden ekranın gerçek boyutu gerekir.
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
