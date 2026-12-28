// Produces the frames of the walkthrough in the README. Run it through
// tool/make_walkthrough.sh, not directly.
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:threedify/app.dart';
import 'package:threedify/core/recents_store.dart';
import 'package:threedify/core/stereo_settings.dart';
import 'package:threedify/player/panel.dart';
import 'package:window_manager/window_manager.dart';

import 'support.dart';

const _enabled = bool.fromEnvironment('WALKTHROUGH');
const _size = Size(1120, 760);

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  MediaKit.ensureInitialized();

  testWidgets('walkthrough', (tester) async {
    await windowManager.ensureInitialized();
    await windowManager.setSize(const Size(1180, 860));
    final app = await services(const StereoSettings(format: OutputFormat.flat));
    app.recents.add(RecentItem.fromUri(video));
    final film = _Film(tester);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: RepaintBoundary(
            key: film.key,
            child: SizedBox.fromSize(
              size: _size,
              child: Column(
                children: [
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ThreeDifyApp(services: app),
                        _Cursor(position: film.cursor, pressed: film.pressed),
                      ],
                    ),
                  ),
                  _Caption(text: film.caption),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester, const Duration(seconds: 1));
    await film.start();

    film.caption.value = 'Open any video';
    await film.roll(1200);
    await film.click(find.text(RecentItem.fromUri(video).title));
    await film.roll(1500);

    film.caption.value = 'An ordinary 2D video…';
    await film.roll(1800);
    // Hidden controls come back when the mouse moves.
    await film.wander(const Offset(560, 260));
    await film.click(find.text('3D off').hitTestable());
    await film.roll(500);
    film.caption.value = '…becomes 3D while it plays';
    await film.click(find.text('Anaglyph'));
    await film.roll(1500);

    film.caption.value = 'Set the depth to your taste';
    final strength = find.descendant(
      of: find.widgetWithText(PanelSlider, '3D strength'),
      matching: find.byType(Slider),
    );
    final slider = tester.getRect(strength);
    await film.drag(
      slider.centerLeft + Offset(slider.width * 0.5, 0),
      slider.centerLeft + Offset(slider.width * 0.92, 0),
    );
    await film.roll(500);
    await film.press(LogicalKeyboardKey.escape);
    await film.roll(2000);

    film.caption.value = 'Depth is estimated live, on your device';
    await film.press(LogicalKeyboardKey.keyD);
    await film.roll(2600);
    await film.press(LogicalKeyboardKey.keyD);

    film.caption.value = 'Sent the way your 3D screen expects it';
    app.settings.value = app.settings.value.copyWith(
      format: OutputFormat.sideBySide,
    );
    await film.roll(1800);
    app.settings.value = app.settings.value.copyWith(
      format: OutputFormat.topBottom,
    );
    await film.roll(1800);
    app.settings.value = app.settings.value.copyWith(
      format: OutputFormat.anaglyph,
    );
    await film.press(LogicalKeyboardKey.escape);
    await film.roll(900);

    film.caption.value = 'A test card checks your screen and glasses';
    final test = find.text('Set up and test 3D screen');
    await tester.ensureVisible(test);
    await film.click(test);
    await film.roll(2500);
    await film.finish();
    await tester.tap(find.text('Done'));
    await settle(tester, const Duration(seconds: 1));

    // The same frame in 2D, as depth and in 3D.
    film.cursor.value = const Offset(-50, -50);
    app.recents.remove(video);
    app.settings.value = app.settings.value.copyWith(format: OutputFormat.flat);
    app.recents.add(RecentItem.fromUri(video));
    await settle(tester, const Duration(milliseconds: 500));
    await tester.tap(find.text(RecentItem.fromUri(video).title));
    await settle(tester, const Duration(milliseconds: 13500));
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    Future<void> still(String name) async {
      await settle(tester, const Duration(seconds: 5));
      await snapshot(tester, film.key, 1, 'still_$name');
    }

    await still('2d');
    app.settings.value = app.settings.value.copyWith(
      format: OutputFormat.anaglyph,
    );
    await still('3d');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await still('depth');

    await tester.pumpWidget(const SizedBox());
    await settle(tester, const Duration(seconds: 1));
  }, skip: !_enabled);
}

/// Records frames with their real durations while the app is being used.
class _Film {
  _Film(this._tester);

  final WidgetTester _tester;
  final key = GlobalKey();
  final caption = ValueNotifier('');
  final cursor = ValueNotifier(const Offset(700, 420));
  final pressed = ValueNotifier(false);

  static const _frame = Duration(milliseconds: 100);

  final _watch = Stopwatch();
  final _list = StringBuffer('ffconcat version 1.0\n');
  late final TestGesture _mouse;
  var _count = 0;
  Duration? _last;

  Offset get _origin => _tester.getTopLeft(find.byKey(key));

  Future<void> start() async {
    _mouse = await _tester.createGesture(kind: PointerDeviceKind.mouse);
    await _mouse.addPointer(location: _origin + cursor.value);
    _watch.start();
  }

  Future<void> _shoot() async {
    final now = _watch.elapsed;
    if (_last case final last?) _writeDuration(now - last);
    _last = now;
    final name = 'frame_${'${_count++}'.padLeft(4, '0')}';
    await _tester.pump();
    await snapshot(_tester, key, 1, name);
    _list.writeln('file $name.png');
    final rest = _frame - (_watch.elapsed - now);
    if (rest > Duration.zero) await settle(_tester, rest);
  }

  void _writeDuration(Duration duration) =>
      _list.writeln('duration ${duration.inMicroseconds / 1e6}');

  Future<void> roll(int milliseconds) async {
    final end = _watch.elapsed + Duration(milliseconds: milliseconds);
    while (_watch.elapsed < end) {
      await _shoot();
    }
  }

  Future<void> wander(Offset target) async {
    final from = cursor.value;
    const steps = 6;
    for (var i = 1; i <= steps; i++) {
      final t = Curves.easeInOut.transform(i / steps);
      cursor.value = Offset.lerp(from, target, t)!;
      await _mouse.moveTo(_origin + cursor.value);
      await _shoot();
    }
  }

  Future<void> click(Finder finder) async {
    await wander(_tester.getCenter(finder.first) - _origin);
    pressed.value = true;
    await _shoot();
    await _mouse.down(_origin + cursor.value);
    await _mouse.up();
    await _shoot();
    pressed.value = false;
  }

  Future<void> drag(Offset from, Offset to) async {
    await wander(from - _origin);
    pressed.value = true;
    await _mouse.down(from);
    await wander(to - _origin);
    await _mouse.up();
    pressed.value = false;
  }

  Future<void> press(LogicalKeyboardKey key) => _tester.sendKeyEvent(key);

  Future<void> finish() async {
    _writeDuration(_frame);
    await File('$output/frames.txt').writeAsString('$_list');
  }
}

class _Caption extends StatelessWidget {
  const _Caption({required this.text});

  final ValueNotifier<String> text;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 64,
      width: double.infinity,
      alignment: Alignment.center,
      color: AppColors.surface,
      child: ValueListenableBuilder(
        valueListenable: text,
        builder: (context, value, _) => Text(
          value,
          style: const TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w600,
            color: AppColors.text,
          ),
        ),
      ),
    );
  }
}

class _Cursor extends StatelessWidget {
  const _Cursor({required this.position, required this.pressed});

  final ValueNotifier<Offset> position;
  final ValueNotifier<bool> pressed;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: CustomPaint(painter: _CursorPainter(position, pressed)),
  );
}

class _CursorPainter extends CustomPainter {
  _CursorPainter(this.position, this.pressed)
    : super(repaint: Listenable.merge([position, pressed]));

  final ValueNotifier<Offset> position;
  final ValueNotifier<bool> pressed;

  @override
  void paint(Canvas canvas, Size size) {
    final tip = position.value;
    if (pressed.value) {
      canvas.drawCircle(
        tip,
        18,
        Paint()..color = AppColors.rightEye.withValues(alpha: 0.45),
      );
    }
    final arrow = Path()
      ..moveTo(tip.dx, tip.dy)
      ..relativeLineTo(0, 20)
      ..relativeLineTo(4.8, -4.4)
      ..relativeLineTo(3.2, 7.4)
      ..relativeLineTo(3.4, -1.5)
      ..relativeLineTo(-3.2, -7.2)
      ..relativeLineTo(6.4, -0.4)
      ..close();
    canvas
      ..drawPath(arrow, Paint()..color = const Color(0xFF000000))
      ..drawPath(
        arrow,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = const Color(0xFFFFFFFF),
      );
  }

  @override
  bool shouldRepaint(_CursorPainter old) => false;
}
