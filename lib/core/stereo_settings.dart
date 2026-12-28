import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How the picture is laid out when it is sent to the screen.
///
/// The [shaderIndex] values match `uFormat` in `shaders/stereo.frag`.
enum OutputFormat {
  flat(0, '2D', '3D conversion off.'),
  rowInterleaved(
    1,
    'Row interleaved',
    'Straight to a passive 3D screen. Its own 3D mode must be off.',
  ),
  topBottom(3, 'Top and bottom', 'Choose Top & Bottom in the TV’s 3D menu.'),
  sideBySide(2, 'Side by side', 'Choose Side by Side in the TV’s 3D menu.'),
  anaglyph(4, 'Anaglyph', 'Works on any screen with red-cyan glasses.'),
  frameSequential(
    6,
    'Active shutter',
    'For shutter glasses with an Open3DOLED emitter on a fast 120 Hz screen.',
  );

  const OutputFormat(this.shaderIndex, this.label, this.description);

  final int shaderIndex;
  final String label;
  final String description;

  /// Layouts that need the interface drawn separately for each eye.
  bool get splitsScreen => this == sideBySide || this == topBottom;
}

/// The video's own layout. Everything except [mono] is already 3D.
enum SourceLayout {
  mono(0, '2D video'),
  sideBySide(1, 'Side-by-side 3D'),
  topBottom(2, 'Top-and-bottom 3D'),
  rowInterleaved(3, 'Row-interleaved 3D');

  const SourceLayout(this.shaderIndex, this.label);

  final int shaderIndex;
  final String label;
}

/// How a video carries its two eyes.
@immutable
class StereoSource {
  const StereoSource(this.layout, {this.rightEyeFirst = false});

  static const mono = StereoSource(SourceLayout.mono);

  final SourceLayout layout;

  /// The right eye is on the left, on top or in the first row.
  final bool rightEyeFirst;

  bool get is3D => layout != SourceLayout.mono;

  @override
  bool operator ==(Object other) =>
      other is StereoSource &&
      other.layout == layout &&
      other.rightEyeFirst == rightEyeFirst;

  @override
  int get hashCode => Object.hash(layout, rightEyeFirst);

  @override
  String toString() =>
      'StereoSource(${layout.name}${rightEyeFirst ? ', right eye first' : ''})';
}

@immutable
class StereoSettings {
  const StereoSettings({
    this.format = OutputFormat.rowInterleaved,
    this.source = StereoSource.mono,
    this.strength = 0.5,
    this.popOut = 0.35,
    this.swapEyes = false,
    this.ghostReduction = 0,
    this.screenInches = 32,
  });

  final OutputFormat format;

  /// Belongs to the open video and isn't saved with the settings.
  final StereoSource source;

  /// 3D strength, 0-1.
  final double strength;

  /// How much of the scene comes out in front of the screen, 0-1.
  final double popOut;
  final bool swapEyes;

  /// How much of the light leaking to the other eye is compensated, 0-0.1.
  final double ghostReduction;

  /// Needed to draw the active shutter emitter's marks at the right size.
  final double screenInches;

  static const double minScreenInches = 10;
  static const double maxScreenInches = 120;
  static const double _maxDisparityFraction = 0.045;

  /// The largest shift between the eyes, relative to the picture width.
  double get disparity => strength * _maxDisparityFraction;

  /// The depth that sits on the screen plane (0 far, 1 near).
  double get convergence => 1 - popOut;

  /// The picture has to go through the shader instead of being drawn as it is.
  /// Also true for a 3D video watched in 2D, where one eye must be picked out.
  bool get needsPipeline => format != OutputFormat.flat || source.is3D;

  StereoSettings copyWith({
    OutputFormat? format,
    StereoSource? source,
    double? strength,
    double? popOut,
    bool? swapEyes,
    double? ghostReduction,
    double? screenInches,
  }) {
    return StereoSettings(
      format: format ?? this.format,
      source: source ?? this.source,
      strength: strength ?? this.strength,
      popOut: popOut ?? this.popOut,
      swapEyes: swapEyes ?? this.swapEyes,
      ghostReduction: ghostReduction ?? this.ghostReduction,
      screenInches: screenInches ?? this.screenInches,
    );
  }

  Map<String, Object> toJson() => {
    'format': format.name,
    'strength': strength,
    'popOut': popOut,
    'swapEyes': swapEyes,
    'ghostReduction': ghostReduction,
    'screenInches': screenInches,
  };

  factory StereoSettings.fromJson(
    Map<String, dynamic> json, {
    required StereoSettings fallback,
  }) {
    double number(String key, double fallback, double max, {double min = 0}) {
      final value = json[key];
      return value is num ? value.toDouble().clamp(min, max) : fallback;
    }

    return StereoSettings(
      format: OutputFormat.values.firstWhere(
        (f) => f.name == json['format'],
        orElse: () => fallback.format,
      ),
      strength: number('strength', fallback.strength, 1),
      popOut: number('popOut', fallback.popOut, 1),
      swapEyes: json['swapEyes'] == true,
      ghostReduction: number('ghostReduction', fallback.ghostReduction, 0.1),
      screenInches: number(
        'screenInches',
        fallback.screenInches,
        maxScreenInches,
        min: minScreenInches,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is StereoSettings &&
      other.format == format &&
      other.source == source &&
      other.strength == strength &&
      other.popOut == popOut &&
      other.swapEyes == swapEyes &&
      other.ghostReduction == ghostReduction &&
      other.screenInches == screenInches;

  @override
  int get hashCode => Object.hash(
    format,
    source,
    strength,
    popOut,
    swapEyes,
    ghostReduction,
    screenInches,
  );
}

class StereoSettingsStore extends ValueNotifier<StereoSettings> {
  StereoSettingsStore(this._prefs, {required StereoSettings defaults})
    : super(_read(_prefs, defaults)) {
    addListener(_save);
  }

  static const _key = 'stereo_settings';

  final SharedPreferences _prefs;

  static StereoSettings _read(
    SharedPreferences prefs,
    StereoSettings defaults,
  ) {
    final raw = prefs.getString(_key);
    if (raw == null) return defaults;
    try {
      return StereoSettings.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
        fallback: defaults,
      );
    } on Object catch (error) {
      debugPrint('Could not read settings, using defaults: $error');
      return defaults;
    }
  }

  void _save() => _prefs.setString(_key, jsonEncode(value.toJson()));
}
