import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:threedify/core/recents_store.dart';
import 'package:threedify/core/stereo_settings.dart';
import 'package:threedify/render/stereo_overlay.dart';
import 'package:threedify/render/stereo_shaders.dart';
import 'package:threedify/render/stereo_view.dart';

void main() {
  test('the video fits the screen centred and uncropped', () {
    final wide = StereoShaders.containRect(16 / 9, 2.4);
    expect(wide.width, 1);
    expect(wide.height, closeTo((16 / 9) / 2.4, 1e-9));
    expect(wide.center.dy, closeTo(0.5, 1e-9));

    final narrow = StereoShaders.containRect(16 / 9, 4 / 3);
    expect(narrow.height, 1);
    expect(narrow.width, closeTo(0.75, 1e-9));
    expect(narrow.center.dx, closeTo(0.5, 1e-9));
  });

  test('finds the right eye ratio in half and full resolution 3D files', () {
    expect(eyeAspectRatio(16 / 9, SourceLayout.sideBySide), 16 / 9);
    expect(
      eyeAspectRatio(32 / 9, SourceLayout.sideBySide),
      closeTo(16 / 9, 1e-9),
    );
    expect(
      eyeAspectRatio(1920 / 2160, SourceLayout.topBottom),
      closeTo(16 / 9, 1e-9),
    );
  });

  test('settings are saved and restored, and bad values are clamped', () {
    const settings = StereoSettings(
      format: OutputFormat.topBottom,
      strength: 0.8,
      popOut: 0.2,
      swapEyes: true,
      ghostReduction: 0.05,
      screenInches: 55,
    );
    const fallback = StereoSettings();
    expect(
      StereoSettings.fromJson(settings.toJson(), fallback: fallback),
      settings,
    );
    final broken = StereoSettings.fromJson({
      'format': 'missing',
      'strength': 9,
      'popOut': 'x',
      'screenInches': 1,
    }, fallback: fallback);
    expect(broken.format, fallback.format);
    expect(broken.strength, 1);
    expect(broken.popOut, fallback.popOut);
    expect(broken.screenInches, StereoSettings.minScreenInches);
  });

  test('the position is only kept for videos left in the middle', () {
    Duration resume(int seconds) => RecentItem(
      uri: 'a',
      title: 'a',
      position: Duration(seconds: seconds),
      duration: const Duration(seconds: 1000),
    ).resumePosition;
    expect(resume(5), Duration.zero);
    expect(resume(500), const Duration(seconds: 500));
    expect(resume(990), Duration.zero);
  });

  test('turns an address into a readable title', () {
    expect(
      RecentItem.fromUri('https://a.com/tv/film%201.mp4?t=1').title,
      'film 1.mp4',
    );
    expect(RecentItem.fromUri('https://a.com').title, 'a.com');
    expect(RecentItem.fromUri('/Movies/space.mkv').title, 'space.mkv');
  });

  testWidgets('both copies of the interface respond to taps in split layouts', (
    tester,
  ) async {
    var taps = 0;
    Future<void> pump(OutputFormat format) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: StereoOverlay(
          format: format,
          builder: (_) => Align(
            alignment: Alignment.bottomRight,
            child: GestureDetector(
              onTap: () => taps++,
              child: const ColoredBox(
                color: Color(0xFFFFFFFF),
                child: SizedBox(width: 80, height: 40, key: ValueKey('button')),
              ),
            ),
          ),
        ),
      ),
    );

    await pump(OutputFormat.sideBySide);
    final buttons = find.byKey(const ValueKey('button'));
    expect(buttons, findsNWidgets(2));
    expect(tester.getRect(buttons.first).right, 400);
    expect(tester.getRect(buttons.last).right, 800);
    await tester.tap(buttons.first);
    await tester.tap(buttons.last);
    expect(taps, 2);

    await pump(OutputFormat.rowInterleaved);
    expect(buttons, findsOneWidget);
  });
}
