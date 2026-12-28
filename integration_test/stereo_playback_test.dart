// Gerçek GPU ve oynatıcıyla çalışır:
//   flutter test integration_test -d macos --dart-define=VIDEO=/yol/video.mp4
//
// Hazır 3D dosyalar için (dosya adında 3D etiketi olmamalı):
//   --dart-define=MVC=/yol/film.mkv  --dart-define=SBS=/yol/film.mkv
//
// Takılı bir Open3DOLED vericisi için:  --dart-define=EMITTER=/dev/cu.usbmodem...
//
// OUTPUT verilirse her düzenin ekran görüntüsü o klasöre yazılır.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:threedify/app.dart';
import 'package:threedify/calibration/test_pattern.dart';
import 'package:threedify/core/platform_info.dart';
import 'package:threedify/core/recents_store.dart';
import 'package:threedify/core/stereo_settings.dart';
import 'package:threedify/emitter/emitter.dart';
import 'package:threedify/player/player_session.dart';
import 'package:threedify/render/eye_clock.dart';
import 'package:threedify/render/stereo_shaders.dart';
import 'package:threedify/render/stereo_view.dart';
import 'package:window_manager/window_manager.dart';

const video = String.fromEnvironment('VIDEO');
const mvc = String.fromEnvironment('MVC');
const sideBySideVideo = String.fromEnvironment('SBS');
const emitterPort = String.fromEnvironment('EMITTER');
const output = String.fromEnvironment('OUTPUT');

class Pixels {
  Pixels(this.data, this.width, this.height);

  final Uint8List data;
  final int width;
  final int height;

  int luma(int x, int y) {
    final i = (y * width + x) * 4;
    return (data[i] * 2 + data[i + 1] * 5 + data[i + 2]) ~/ 8;
  }
}

Future<Pixels> snapshot(
  WidgetTester tester,
  GlobalKey key,
  double pixelRatio,
  String name,
) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: pixelRatio);
  if (output.isNotEmpty) {
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$output/$name.png').writeAsBytes(png!.buffer.asUint8List());
  }
  final raw = await image.toByteData();
  final pixels = Pixels(raw!.buffer.asUint8List(), image.width, image.height);
  image.dispose();
  return pixels;
}

Future<void> settle(WidgetTester tester, Duration duration) async {
  final watch = Stopwatch()..start();
  while (watch.elapsed < duration) {
    await tester.pump(const Duration(milliseconds: 8));
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  MediaKit.ensureInitialized();
  setUpAll(() async {
    if (isDesktop) await windowManager.ensureInitialized();
  });

  Future<AppServices> services(StereoSettings defaults) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = StereoSettingsStore(prefs, defaults: defaults);
    final app = AppServices(
      shaders: await StereoShaders.load(),
      settings: settings,
      recents: RecentsStore(prefs),
      emitter: emitterPort.isEmpty
          ? Emitter(settings)
          : Emitter(settings, find: () => emitterPort),
    );
    addTearDown(app.emitter.dispose);
    return app;
  }

  testWidgets('satır aralıklı çıkışta her satır yalnızca kendi gözünü taşır', (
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

    // "LEFT" ve "RIGHT" bölgelerindeki ayrıntı yalnızca kendi satırlarında olmalı.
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

    // Bölünmüş düzenlerde iki yarı farklı göz taşır.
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

    // Aktif gözlükte her yenileme tek bir gözün tamamını gösterir.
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

  testWidgets('2D video gerçek zamanlı 3D olur ve bellek büyümez', (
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
      reason: 'iki göz aynı görüntüyü alıyor',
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
      'ÖLÇÜM ekran=${(timings.length / run.inSeconds).toStringAsFixed(1)} fps '
      'derinlik=${analyzed.toStringAsFixed(1)}/sn '
      'arayüz=${average((t) => t.buildDuration).toStringAsFixed(2)} ms '
      'çizim=${average((t) => t.rasterDuration).toStringAsFixed(2)} ms '
      'bellek artışı=${growth.toStringAsFixed(1)} MB '
      'pencere=${tester.view.physicalSize} dpr=$pixelRatio',
    );
    expect(analyzed, greaterThan(15));
    expect(growth, lessThan(80));

    // Aktif gözlük: her ekran yenilemesine yetişilmezse gözler karışır.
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
        'ÖLÇÜM aktif gözlük ekran=$refreshRate Hz sol=${eyes[0]} '
        'sağ=${eyes[1]} aynı göz üst üste=$repeated '
        'geç kare=${late.length}/${timings.length} pencere=${tester.view.physicalSize}',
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
    debugPrint('ÖLÇÜM açılış=${loading.elapsedMilliseconds} ms');
    expect(session.error.value, isNull);
    expect(session.pipeline.current, isNotNull);
    return session;
  }

  /// Yan yana çıkışın iki yarısında farklı olan noktaların oranı.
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

  testWidgets('MVC (Blu-ray 3D) dosyasının iki gözü de akıcı oynar', (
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
      'ÖLÇÜM MVC ilerleme=${(advanced / elapsed).toStringAsFixed(3)}x '
      'atlanan=$dropped '
      'ses-görüntü=${(worstSync * 1000).toStringAsFixed(0)} ms '
      'bellek=${ProcessInfo.currentRss >> 20} MB '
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
        'ÖLÇÜM MVC sarma %${fraction * 100}='
        '${seeking.elapsedMilliseconds} ms',
      );
      await settle(tester, const Duration(milliseconds: 700));
      await snapshot(tester, key, pixelRatio, 'mvc_seek_$fraction');
    }

    // 2D çıkışta tek göz tam ekran görünür.
    app.settings.value = app.settings.value.copyWith(format: OutputFormat.flat);
    await settle(tester, const Duration(milliseconds: 500));
    await snapshot(tester, key, pixelRatio, 'mvc_flat');

    await tester.pumpWidget(const SizedBox());
    await session.dispose();
  }, skip: mvc.isEmpty);

  testWidgets(
    'yan yana 3D video adı ve etiketi olmadan tanınır',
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
      debugPrint('ÖLÇÜM 3D tanıma=${watch.elapsedMilliseconds} ms');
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
    'verici ayarlanır ve oynatırken göz sırasını USB ile izler',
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
        'ÖLÇÜM verici sürüm=${original.firmware} sensör=${emitter.sensorStatus} '
        'sol=${emitter.sensor?.leftPeak} sağ=${emitter.sensor?.rightPeak} '
        'karanlık=${emitter.sensor?.darkest} '
        'hız=${emitter.sensor?.rate}',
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

  testWidgets('ana sayfadan oynatıcıya gidiş, 3D paneli ve test kartı', (
    tester,
  ) async {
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
      reason: 'arayüz her göz için ayrı çizilmeli',
    );
    await snapshot(tester, key, pixelRatio, 'ui_topBottom');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester, const Duration(milliseconds: 300));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester, const Duration(seconds: 1));
    expect(find.text('Open video'), findsOneWidget);
  }, skip: video.isEmpty);
}
