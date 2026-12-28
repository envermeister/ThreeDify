// Checks that the app really works on a platform; doesn't measure speed.
//   flutter test integration_test/smoke_test.dart -d linux --dart-define=VIDEO=/path/to/video.mp4
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:threedify/app.dart';
import 'package:threedify/core/platform_info.dart';
import 'package:threedify/core/recents_store.dart';
import 'package:threedify/core/stereo_settings.dart';
import 'package:window_manager/window_manager.dart';

import 'support.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  MediaKit.ensureInitialized();

  testWidgets('a video opens and turns 3D', (tester) async {
    if (isDesktop) await windowManager.ensureInitialized();
    final app = await services(const StereoSettings(format: OutputFormat.flat));
    app.recents.add(RecentItem.fromUri(video));
    final key = GlobalKey();
    final pixelRatio = tester.view.devicePixelRatio;
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: ThreeDifyApp(services: app),
      ),
    );
    await settle(tester, const Duration(seconds: 1));
    await snapshot(tester, key, pixelRatio, 'smoke_home');

    final item = find.text(RecentItem.fromUri(video).title);
    // On small phones the list starts below the bottom of the screen.
    if (item.evaluate().isEmpty) {
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await settle(tester, const Duration(seconds: 1));
    }
    await tester.tap(item);
    await settle(tester, const Duration(seconds: 12));

    /// The share of bright points, and of points that differ between the left
    /// and right halves.
    Future<({double bright, double different})> measure(
      OutputFormat format,
    ) async {
      app.settings.value = app.settings.value.copyWith(
        format: format,
        strength: 1,
      );
      await settle(tester, const Duration(seconds: 3));
      final p = await snapshot(tester, key, pixelRatio, 'smoke_${format.name}');
      var bright = 0, different = 0, total = 0;
      for (var y = p.height ~/ 4; y < p.height * 3 ~/ 4; y += 3) {
        for (var x = 0; x < p.width ~/ 2; x += 3) {
          total++;
          final left = p.luma(x, y);
          if (left > 24) bright++;
          if ((left - p.luma(x + p.width ~/ 2, y)).abs() > 12) different++;
        }
      }
      return (bright: bright / total, different: different / total);
    }

    final flat = await measure(OutputFormat.flat);
    final sideBySide = await measure(OutputFormat.sideBySide);
    final rows = await measure(OutputFormat.rowInterleaved);
    debugPrint('MEASURED flat=$flat sideBySide=$sideBySide rows=$rows');
    expect(flat.bright, greaterThan(0.2), reason: 'the video is not visible');
    expect(sideBySide.bright, greaterThan(0.2), reason: '3D is not drawn');
    expect(rows.bright, greaterThan(0.2), reason: '3D is not drawn');
    expect(sideBySide.different, inExclusiveRange(0.002, flat.different));

    await tester.pumpWidget(const SizedBox());
    await settle(tester, const Duration(seconds: 1));
  }, skip: video.isEmpty);
}
