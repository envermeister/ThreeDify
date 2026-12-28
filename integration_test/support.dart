import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:threedify/app.dart';
import 'package:threedify/core/recents_store.dart';
import 'package:threedify/core/stereo_settings.dart';
import 'package:threedify/emitter/emitter.dart';
import 'package:threedify/render/stereo_shaders.dart';

const video = String.fromEnvironment('VIDEO');
const emitterPort = String.fromEnvironment('EMITTER');

/// Folder to write screenshots to, or an http address to send them to.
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
    await _save('$name.png', png!.buffer.asUint8List());
  }
  final raw = await image.toByteData();
  final pixels = Pixels(raw!.buffer.asUint8List(), image.width, image.height);
  image.dispose();
  return pixels;
}

/// Files can't be fetched back from a phone, so the picture is sent to the
/// computer over http.
Future<void> _save(String name, Uint8List bytes) async {
  if (!output.startsWith('http')) {
    await File('$output/$name').writeAsBytes(bytes);
    return;
  }
  final client = HttpClient();
  final request = await client.putUrl(Uri.parse('$output/$name'));
  request
    ..contentLength = bytes.length
    ..add(bytes);
  await (await request.close()).drain<void>();
  client.close();
}

Future<void> settle(WidgetTester tester, Duration duration) async {
  final watch = Stopwatch()..start();
  while (watch.elapsed < duration) {
    await tester.pump(const Duration(milliseconds: 8));
  }
}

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
