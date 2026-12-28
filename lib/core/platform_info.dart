import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import 'stereo_settings.dart';

final bool isDesktop =
    Platform.isMacOS || Platform.isWindows || Platform.isLinux;

/// Phones and tablets can't send the picture to a TV refresh by refresh.
final List<OutputFormat> outputFormats = [
  for (final format in OutputFormat.values)
    if (isDesktop || format != OutputFormat.frameSequential) format,
];

/// Desktops can send row interleaved output straight to a passive screen.
/// Phones and tablets scale the picture on its way to the TV, so the TV's own
/// 3D mode is needed: a mirrored wide screen lines up side by side, a 4:3
/// screen lines up top and bottom.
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
