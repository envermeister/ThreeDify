import 'package:flutter/material.dart';

import 'core/recents_store.dart';
import 'core/stereo_settings.dart';
import 'emitter/emitter.dart';
import 'home/home_page.dart';
import 'render/stereo_shaders.dart';

abstract final class AppColors {
  static const background = Color(0xFF0B0D10);
  static const surface = Color(0xFF14181D);
  static const line = Color(0xFF272D35);
  static const text = Color(0xFFECEFF2);
  static const muted = Color(0xFF97A1AD);
  static const leftEye = Color(0xFFFF6B5E);
  static const rightEye = Color(0xFF45D3CB);
}

/// Uygulama boyunca paylaşılan nesneler.
class AppServices {
  const AppServices({
    required this.shaders,
    required this.settings,
    required this.recents,
    required this.emitter,
  });

  final StereoShaders shaders;
  final StereoSettingsStore settings;
  final RecentsStore recents;
  final Emitter emitter;
}

class ThreeDifyApp extends StatelessWidget {
  const ThreeDifyApp({super.key, required this.services});

  final AppServices services;

  @override
  Widget build(BuildContext context) {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: AppColors.rightEye,
          brightness: Brightness.dark,
        ).copyWith(
          primary: AppColors.rightEye,
          onPrimary: AppColors.background,
          surface: AppColors.background,
          onSurface: AppColors.text,
          onSurfaceVariant: AppColors.muted,
          outlineVariant: AppColors.line,
          error: AppColors.leftEye,
        );
    return MaterialApp(
      title: 'ThreeDify',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: scheme,
        scaffoldBackgroundColor: AppColors.background,
        sliderTheme: const SliderThemeData(
          trackHeight: 3,
          activeTrackColor: AppColors.rightEye,
          inactiveTrackColor: Color(0x40FFFFFF),
          thumbColor: AppColors.text,
          overlayShape: RoundSliderOverlayShape(overlayRadius: 14),
          thumbShape: RoundSliderThumbShape(enabledThumbRadius: 6),
          showValueIndicator: ShowValueIndicator.never,
        ),
      ),
      home: HomePage(services: services),
    );
  }
}
