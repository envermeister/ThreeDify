// Runs on a real GPU and player:
//   flutter test integration_test -d macos --dart-define=VIDEO=/path/to/video.mp4
//
// For existing 3D files (the file name must not contain a 3D tag):
//   --dart-define=MVC=/path/to/film.mkv  --dart-define=SBS=/path/to/film.mkv
//
// For a connected Open3DOLED emitter:  --dart-define=EMITTER=/dev/cu.usbmodem...
//
// If OUTPUT is given, a screenshot of every layout is written to that folder.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:threedify/app.dart';
import 'package:threedify/calibration/test_pattern.dart';
import 'package:threedify/core/platform_info.dart';
import 'package:threedify/core/recents_store.dart';
import 'package:threedify/core/stereo_settings.dart';
import 'package:threedify/player/player_session.dart';
import 'package:threedify/render/eye_clock.dart';
import 'package:threedify/render/stereo_view.dart';
import 'package:window_manager/window_manager.dart';

import 'support.dart';

const mvc = String.fromEnvironment('MVC');
const sideBySideVideo = String.fromEnvironment('SBS');

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  MediaKit.ensureInitialized();
  setUpAll(() async {
    if (isDesktop) await windowManager.ensureInitialized();
  });

  testWidgets('row interleaved output carries only its own eye in each row', (
    tester,
  ) async {
    final app = await services(const StereoSettings());
    final pattern = renderTestPattern();
    final key = GlobalKey();
    final pixelRatio = tester.view.devicePixelRatio;

    final eyeClock = EyeClock();
    Future<Pixels> render(
      OutputFormat format, {
      bool swap = false,
      String suffix = '',
    }) async {
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: CustomPaint(
            size: Size.infinite,
            painter: StereoImagePainter(
              shaders: app.shaders,
              image: pattern,
              aspectRatio: 16 / 9,
              settings: StereoSettings(
                format: format,
                source: const StereoSource(SourceLayout.sideBySide),
                swapEyes: swap,
              ),
              eyeClock: eyeClock,
              pixelRatio: pixelRatio,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      return snapshot(
        tester,
        key,
        pixelRatio,
        'pattern_${format.name}${swap ? '_swap' : ''}$suffix',
      );
    }

    final rows = await render(OutputFormat.rowInterleaved);
    final swapped = await render(OutputFormat.rowInterleaved, swap: true);
    final sideBySide = await render(OutputFormat.sideBySide);
    final topBottom = await render(OutputFormat.topBottom);

    // The detail in the "LEFT" and "RIGHT" areas must exist only in their own
    // rows.
    double contrast(Pixels p, double centerX, int parity) {
      final x0 = ((centerX - 0.12) * p.width).toInt();
      final x1 = ((centerX + 0.12) * p.width).toInt();
      final pictureHeight = p.width * 9 / 16;
      final middle = p.height / 2 + (0.27 - 0.5) * pictureHeight;
      var bright = 0;
      var total = 0;
      for (
        var y = (middle - pictureHeight * 0.05).toInt();
        y < middle + pictureHeight * 0.05;
        y++
      ) {
        if (y % 2 != parity) continue;
        for (var x = x0; x < x1; x++) {
          total++;
          if (p.luma(x, y) > 110) bright++;
        }
      }
      return bright / total;
    }

    expect(contrast(rows, 0.22, 0), greaterThan(0.15));
    expect(contrast(rows, 0.22, 1), 0);
    expect(contrast(rows, 0.78, 0), 0);
    expect(contrast(rows, 0.78, 1), greaterThan(0.15));
    expect(contrast(swapped, 0.22, 0), 0);
    expect(contrast(swapped, 0.22, 1), greaterThan(0.15));

    // In split layouts the two halves carry different eyes.
    int brightIn(Pixels p, Rect r) {
      var count = 0;
      for (var y = (r.top * p.height).toInt(); y < r.bottom * p.height; y++) {
        for (var x = (r.left * p.width).toInt(); x < r.right * p.width; x++) {
          if (p.luma(x, y) > 110) count++;
        }
      }
      return count;
    }

    expect(
      brightIn(sideBySide, const Rect.fromLTRB(0, .2, .2, .4)),
      isPositive,
    );
    expect(brightIn(sideBySide, const Rect.fromLTRB(.5, .2, .7, .4)), 0);
    expect(brightIn(topBottom, const Rect.fromLTRB(0, .1, .4, .2)), isPositive);
    expect(brightIn(topBottom, const Rect.fromLTRB(0, .6, .4, .7)), 0);

    // With active glasses every refresh shows one eye in full.
    const leftWord = Rect.fromLTRB(.1, .25, .34, .4);
    const rightWord = Rect.fromLTRB(.66, .25, .9, .4);
    eyeClock.advance(Duration.zero, 120);
    final leftEye = await render(OutputFormat.frameSequential, suffix: '_0');
    eyeClock.advance(const Duration(microseconds: 8333), 120);
    await tester.pump();
    final rightEye = await render(OutputFormat.frameSequential, suffix: '_1');
    expect(brightIn(leftEye, leftWord), isPositive);
    expect(brightIn(leftEye, rightWord), 0);
    expect(brightIn(rightEye, leftWord), 0);
    expect(brightIn(rightEye, rightWord), isPositive);
    pattern.dispose();
  });

  testWidgets('2D video turns 3D in real time without growing memory', (
    tester,
  ) async {
    final app = await services(
      const StereoSettings(format: OutputFormat.sideBySide, strength: 1),
    );
    final session = await PlayerSession.open(
      item: RecentItem.fromUri(video),
      shaders: app.shaders,
      settings: app.settings,
      recents: app.recents,
    );
    await session.player.setPlaylistMode(PlaylistMode.single);
    await session.player.setVolume(0);
    final key = GlobalKey();
    final eyeClock = EyeClock();
    final pixelRatio = tester.view.devicePixelRatio;

    Future<void> show({bool showDepth = false}) => tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: key,
          child: StereoView(
            session: session,
            eyeClock: eyeClock,
            showDepth: showDepth,
          ),
        ),
      ),
    );

    await show();
    final loading = Stopwatch()..start();
    while (session.pipeline.current == null &&
        loading.elapsed < const Duration(seconds: 15)) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(session.error.value, isNull);
    expect(session.pipeline.current, isNotNull);

    await settle(tester, const Duration(seconds: 3));
    final sideBySide = await snapshot(tester, key, pixelRatio, 'video_sbs');
    final half = sideBySide.width ~/ 2;
    var different = 0;
    for (var y = 0; y < sideBySide.height; y += 4) {
      for (var x = 0; x < half; x += 4) {
        final delta = sideBySide.luma(x, y) - sideBySide.luma(x + half, y);
        if (delta.abs() > 12) different++;
      }
    }
    expect(
      different,
      greaterThan(100),
      reason: 'both eyes get the same picture',
    );

    for (final format in [
      OutputFormat.rowInterleaved,
      OutputFormat.topBottom,
      OutputFormat.anaglyph,
    ]) {
      app.settings.value = app.settings.value.copyWith(format: format);
      await settle(tester, const Duration(milliseconds: 500));
      await snapshot(tester, key, pixelRatio, 'video_${format.name}');
    }
    await show(showDepth: true);
    await settle(tester, const Duration(milliseconds: 500));
    await snapshot(tester, key, pixelRatio, 'video_depth');
    await show();

    app.settings.value = app.settings.value.copyWith(
      format: OutputFormat.rowInterleaved,
    );
    await settle(tester, const Duration(seconds: 5));
    final rssBefore = ProcessInfo.currentRss;
    final analyzedBefore = session.pipeline.analyzedFrames;
    final timings = <ui.FrameTiming>[];
    void collect(List<ui.FrameTiming> batch) => timings.addAll(batch);
    binding.addTimingsCallback(collect);
    const run = Duration(seconds: 20);
    await settle(tester, run);
    binding.removeTimingsCallback(collect);

    final growth = (ProcessInfo.currentRss - rssBefore) / (1 << 20);
    final analyzed =
        (session.pipeline.analyzedFrames - analyzedBefore) / run.inSeconds;
    double average(Duration Function(ui.FrameTiming) pick) =>
        timings.fold<int>(0, (sum, t) => sum + pick(t).inMicroseconds) /
        timings.length /
        1000;
    debugPrint(
      'MEASURED screen=${(timings.length / run.inSeconds).toStringAsFixed(1)} fps '
      'depth=${analyzed.toStringAsFixed(1)}/s '
      'build=${average((t) => t.buildDuration).toStringAsFixed(2)} ms '
      'raster=${average((t) => t.rasterDuration).toStringAsFixed(2)} ms '
      'memory growth=${growth.toStringAsFixed(1)} MB '
      'window=${tester.view.physicalSize} dpr=$pixelRatio',
    );
    expect(analyzed, greaterThan(15));
    expect(growth, lessThan(80));

    // Active glasses: the eyes get mixed up unless every screen refresh is met.
    app.settings.value = app.settings.value.copyWith(
      format: OutputFormat.frameSequential,
    );
    if (isDesktop) await windowManager.maximize();
    await settle(tester, const Duration(seconds: 2));
    final refreshRate = tester.view.display.refreshRate;
    if (EyeClock.supports(refreshRate)) {
      final eyes = [0, 0];
      var repeated = 0;
      int? previous;
      void count() {
        eyes[eyeClock.eye]++;
        if (eyeClock.eye == previous) repeated++;
        previous = eyeClock.eye;
      }

      timings.clear();
      binding.addTimingsCallback(collect);
      eyeClock.addListener(count);
      await settle(tester, const Duration(seconds: 15));
      eyeClock.removeListener(count);
      binding.removeTimingsCallback(collect);
      final late = timings.where(
        (t) => t.totalSpan.inMicroseconds > 2e6 / refreshRate,
      );
      final total = eyes[0] + eyes[1];
      debugPrint(
        'MEASURED active shutter screen=$refreshRate Hz left=${eyes[0]} '
        'right=${eyes[1]} repeated eyes=$repeated '
        'late frames=${late.length}/${timings.length} window=${tester.view.physicalSize}',
      );
      expect(total / 15, greaterThan(refreshRate * 0.95));
      expect(repeated / total, lessThan(0.02));
    }
    if (isDesktop) await windowManager.unmaximize();

    await tester.pumpWidget(const SizedBox());
    await session.dispose();
    eyeClock.dispose();
  }, skip: video.isEmpty);

  Future<PlayerSession> play(
    WidgetTester tester,
    AppServices app,
    GlobalKey key,
    String path,
  ) async {
    final session = await PlayerSession.open(
      item: RecentItem.fromUri(path),
      shaders: app.shaders,
      settings: app.settings,
      recents: app.recents,
    );
    await session.player.setVolume(0);
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: key,
          child: StereoView(session: session, eyeClock: EyeClock()),
        ),
      ),
    );
    final loading = Stopwatch()..start();
    while ((session.pipeline.current == null ||
            !session.player.state.playing) &&
        loading.elapsed < const Duration(seconds: 20)) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    debugPrint('MEASURED opening=${loading.elapsedMilliseconds} ms');
    expect(session.error.value, isNull);
    expect(session.pipeline.current, isNotNull);
    return session;
  }

  /// The share of points that differ between the halves of side by side output.
  double eyeDifference(Pixels p) {
    final half = p.width ~/ 2;
    var different = 0;
    var total = 0;
    for (var y = 0; y < p.height; y += 4) {
      for (var x = 0; x < half; x += 4) {
        total++;
        if ((p.luma(x, y) - p.luma(x + half, y)).abs() > 12) different++;
      }
    }
    return different / total;
  }

  testWidgets('both eyes of an MVC (Blu-ray 3D) file play smoothly', (
    tester,
  ) async {
    final app = await services(
      const StereoSettings(format: OutputFormat.sideBySide),
    );
    final key = GlobalKey();
    final pixelRatio = tester.view.devicePixelRatio;
    final session = await play(tester, app, key, mvc);
    final native = session.player.platform! as NativePlayer;
    expect(session.isMvc, isTrue);
    expect(session.settings.value.source.layout, SourceLayout.topBottom);

    final rect = session.video.rect.value!;
    expect(
      eyeAspectRatio(rect.width / rect.height, SourceLayout.topBottom),
      inInclusiveRange(1.3, 2.5),
    );

    await settle(tester, const Duration(seconds: 3));
    final sideBySide = await snapshot(tester, key, pixelRatio, 'mvc_sbs');
    expect(eyeDifference(sideBySide), greaterThan(0.005));

    Future<double> number(String property) async =>
        double.tryParse(await native.getProperty(property)) ?? double.nan;
    final before = await number('time-pos');
    final droppedBefore = await number('frame-drop-count');
    final rssBefore = ProcessInfo.currentRss;
    final watch = Stopwatch()..start();
    var worstSync = 0.0;
    while (watch.elapsed < const Duration(seconds: 10)) {
      await settle(tester, const Duration(milliseconds: 250));
      final sync = await number('avsync');
      if (sync.abs() > worstSync) worstSync = sync.abs();
    }
    final advanced = await number('time-pos') - before;
    final elapsed = watch.elapsedMicroseconds / 1e6;
    final dropped = await number('frame-drop-count') - droppedBefore;
    debugPrint(
      'MEASURED MVC progress=${(advanced / elapsed).toStringAsFixed(3)}x '
      'dropped=$dropped '
      'audio-video=${(worstSync * 1000).toStringAsFixed(0)} ms '
      'memory=${ProcessInfo.currentRss >> 20} MB '
      '(+${(ProcessInfo.currentRss - rssBefore) >> 20})',
    );
    expect(advanced / elapsed, closeTo(1, 0.05));
    expect(dropped, lessThan(5));

    final duration = session.player.state.duration;
    for (final fraction in [0.7, 0.2, 0.5]) {
      final target = duration * fraction;
      final seeking = Stopwatch()..start();
      await session.player.seek(target);
      while ((await number('time-pos') * 1e6 - target.inMicroseconds).abs() >
              1e6 ||
          await native.getProperty('seeking') == 'yes') {
        await tester.pump(const Duration(milliseconds: 8));
        expect(seeking.elapsed, lessThan(const Duration(seconds: 5)));
      }
      debugPrint(
        'MEASURED MVC seek ${fraction * 100}%='
        '${seeking.elapsedMilliseconds} ms',
      );
      await settle(tester, const Duration(milliseconds: 700));
      await snapshot(tester, key, pixelRatio, 'mvc_seek_$fraction');
    }

    // 2D output shows one eye on the full screen.
    app.settings.value = app.settings.value.copyWith(format: OutputFormat.flat);
    await settle(tester, const Duration(milliseconds: 500));
    await snapshot(tester, key, pixelRatio, 'mvc_flat');

    await tester.pumpWidget(const SizedBox());
    await session.dispose();
  }, skip: mvc.isEmpty);

  testWidgets(
    'side by side 3D video is recognised without a name or tag',
    (tester) async {
      final app = await services(
        const StereoSettings(format: OutputFormat.topBottom),
      );
      final key = GlobalKey();
      final pixelRatio = tester.view.devicePixelRatio;
      final session = await play(tester, app, key, sideBySideVideo);
      final watch = Stopwatch()..start();
      while (!app.settings.value.source.is3D &&
          watch.elapsed < const Duration(seconds: 15)) {
        await settle(tester, const Duration(milliseconds: 100));
      }
      debugPrint('MEASURED 3D detection=${watch.elapsedMilliseconds} ms');
      expect(app.settings.value.source.layout, SourceLayout.sideBySide);
      await settle(tester, const Duration(milliseconds: 500));
      await snapshot(tester, key, pixelRatio, 'sbs_topBottom');

      session.selectSource(StereoSource.mono);
      expect(app.settings.value.source, StereoSource.mono);
      expect(app.recents.sourceOf(sideBySideVideo), StereoSource.mono);
      session.selectSource(null);
      await settle(tester, const Duration(seconds: 3));
      expect(app.settings.value.source.layout, SourceLayout.sideBySide);

      await tester.pumpWidget(const SizedBox());
      await session.dispose();
    },
    skip: sideBySideVideo.isEmpty,
  );

  testWidgets(
    'the emitter is configured and follows the eye order over USB',
    (tester) async {
      final app = await services(
        const StereoSettings(format: OutputFormat.frameSequential),
      );
      final emitter = app.emitter;
      final key = GlobalKey();
      final pixelRatio = tester.view.devicePixelRatio;
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: ThreeDifyApp(services: app),
        ),
      );
      await settle(tester, const Duration(milliseconds: 500));
      await tester.tap(find.text('Set up and test 3D screen'));
      await settle(tester, const Duration(seconds: 8));
      expect(emitter.isConnected, isTrue);
      final original = emitter.settings!;
      debugPrint(
        'MEASURED emitter firmware=${original.firmware} sensor=${emitter.sensorStatus} '
        'left=${emitter.sensor?.leftPeak} right=${emitter.sensor?.rightPeak} '
        'darkest=${emitter.sensor?.darkest} '
        'rate=${emitter.sensor?.rate}',
      );
      await snapshot(tester, key, pixelRatio, 'ui_emitter_sensor');

      await tester.tap(find.text('Screen sensor').hitTestable().first);
      await settle(tester, const Duration(milliseconds: 500));
      await tester.tap(find.text('USB, no sensor').hitTestable().last);
      await settle(tester, const Duration(milliseconds: 500));
      expect(emitter.replacesMarks, isTrue);
      await tester.drag(find.byType(Slider).first, const Offset(60, 0));
      await settle(tester, const Duration(seconds: 1));
      expect(emitter.settings!.openDelay, isNot(original.openDelay));
      await snapshot(tester, key, pixelRatio, 'ui_emitter_usb');
      await windowManager.setSize(const Size(720, 480));
      await settle(tester, const Duration(seconds: 1));
      await snapshot(tester, key, pixelRatio, 'ui_emitter_small');
      await windowManager.setSize(const Size(1280, 800));
      await settle(tester, const Duration(seconds: 1));

      if (video.isNotEmpty) {
        final session = await PlayerSession.open(
          item: RecentItem.fromUri(video),
          shaders: app.shaders,
          settings: app.settings,
          recents: app.recents,
        );
        await session.player.setVolume(0);
        final eyeClock = EyeClock();
        eyeClock.addListener(() => emitter.follow(eyeClock));
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: StereoView(session: session, eyeClock: eyeClock),
          ),
        );
        await settle(tester, const Duration(seconds: 15));
        expect(emitter.isConnected, isTrue);
        await tester.pumpWidget(const SizedBox());
        await session.dispose();
      }

      emitter.update(
        openDelay: original.openDelay,
        syncsOverUsb: original.syncsOverUsb,
      );
      await settle(tester, const Duration(milliseconds: 500));
      expect(emitter.settings, original);
    },
    skip: emitterPort.isEmpty,
  );

  testWidgets('home page to player, 3D panel and test card', (tester) async {
    final app = await services(const StereoSettings());
    app.recents.add(RecentItem.fromUri(video));
    final key = GlobalKey();
    final pixelRatio = tester.view.devicePixelRatio;
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: ThreeDifyApp(services: app),
      ),
    );
    await settle(tester, const Duration(milliseconds: 500));
    await snapshot(tester, key, pixelRatio, 'ui_home');

    await tester.tap(find.text('Set up and test 3D screen'));
    await settle(tester, const Duration(seconds: 1));
    await snapshot(tester, key, pixelRatio, 'ui_calibration');
    await tester.tap(find.text('Active shutter'));
    await settle(tester, const Duration(milliseconds: 500));
    await snapshot(tester, key, pixelRatio, 'ui_active');
    if (EyeClock.supports(tester.view.display.refreshRate)) {
      await tester.tap(find.text('Screen speed test'));
      await settle(tester, const Duration(milliseconds: 500));
      await snapshot(tester, key, pixelRatio, 'ui_speed');
      await tester.tap(find.text('Back to test pattern'));
    }
    await tester.tap(find.text('Row interleaved'));
    await settle(tester, const Duration(milliseconds: 500));
    await tester.tap(find.text('Done'));
    await settle(tester, const Duration(seconds: 1));

    await tester.tap(find.text(RecentItem.fromUri(video).title));
    await settle(tester, const Duration(seconds: 3));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester, const Duration(milliseconds: 400));
    await snapshot(tester, key, pixelRatio, 'ui_player');

    await tester.tap(find.text('3D: Row interleaved'));
    await settle(tester, const Duration(milliseconds: 500));
    await snapshot(tester, key, pixelRatio, 'ui_panel');
    final source = find.text('Source video');
    await tester.ensureVisible(source);
    await settle(tester, const Duration(milliseconds: 300));
    await snapshot(tester, key, pixelRatio, 'ui_source');
    await tester.ensureVisible(find.text('Screen layout'));
    await settle(tester, const Duration(milliseconds: 300));
    await tester.tap(find.text('Top and bottom'));
    await settle(tester, const Duration(milliseconds: 500));
    expect(app.settings.value.format, OutputFormat.topBottom);
    expect(
      find.text('3D: Top and bottom'),
      findsNWidgets(2),
      reason: 'the interface must be drawn separately for each eye',
    );
    await snapshot(tester, key, pixelRatio, 'ui_topBottom');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester, const Duration(milliseconds: 300));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester, const Duration(seconds: 1));
    expect(find.text('Open video'), findsOneWidget);
  }, skip: video.isEmpty);
}
