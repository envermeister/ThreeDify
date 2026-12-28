import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import 'stereo_settings.dart';

final bool isDesktop =
    Platform.isMacOS || Platform.isWindows || Platform.isLinux;

/// Telefon ve tablet görüntüyü yenileme yenileme sırayla TV'ye gönderemez.
final List<OutputFormat> outputFormats = [
  for (final format in OutputFormat.values)
    if (isDesktop || format != OutputFormat.frameSequential) format,
];

/// Masaüstünde pasif ekrana doğrudan satır aralıklı çıkış verilebilir. Telefon
/// ve tablet görüntüyü TV'ye ölçekleyerek gönderdiği için TV'nin 3D modu gerekir:
/// yansıtılan geniş ekran yanlarda, 4:3 ekran üstte ve altta tam hizalanır.
StereoSettings defaultStereoSettings() {
  if (isDesktop) return const StereoSettings();
  final view = PlatformDispatcher.instance.views.first;
  final isTablet =
      view.physicalSize.shortestSide / view.devicePixelRatio >= 600;
  return StereoSettings(
    format: isTablet ? OutputFormat.topBottom : OutputFormat.sideBySide,
  );
}

abstract final class ScreenMode {
  static Future<bool> isFullScreen() async =>
      isDesktop && await windowManager.isFullScreen();

  static Future<void> toggleFullScreen() async {
    if (!isDesktop) return;
    await windowManager.setFullScreen(!await windowManager.isFullScreen());
  }

  static Future<void> exitFullScreen() async {
    if (await isFullScreen()) await windowManager.setFullScreen(false);
  }

  static Future<void> enterPlayback() async {
    if (isDesktop) return;
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  static Future<void> leavePlayback() async {
    if (isDesktop) return exitFullScreen();
    await SystemChrome.setPreferredOrientations([]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }
}
