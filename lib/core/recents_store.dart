import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'stereo_settings.dart';

@immutable
class RecentItem {
  const RecentItem({
    required this.uri,
    required this.title,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.source,
  });

  factory RecentItem.fromUri(String uri) {
    final parsed = Uri.tryParse(uri);
    final segments = isNetworkUri(uri)
        ? parsed!.pathSegments.where((s) => s.isNotEmpty).toList()
        : uri.split(RegExp(Platform.isWindows ? r'[\\/]' : '/'));
    final title = segments.isEmpty ? (parsed?.host ?? uri) : segments.last;
    return RecentItem(uri: uri, title: title);
  }

  static bool isNetworkUri(String uri) =>
      RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]+://').hasMatch(uri);

  final String uri;
  final String title;
  final Duration position;
  final Duration duration;

  /// The 3D layout the user picked for this video, or `null` if they didn't.
  final StereoSource? source;

  double get progress => duration == Duration.zero
      ? 0
      : (position.inMilliseconds / duration.inMilliseconds).clamp(0, 1);

  /// Videos left near the beginning or the end start over.
  Duration get resumePosition =>
      progress > 0.95 || position < const Duration(seconds: 15)
      ? Duration.zero
      : position;

  Map<String, Object> toJson() => {
    'uri': uri,
    'title': title,
    'position': position.inMilliseconds,
    'duration': duration.inMilliseconds,
    if (source case final source?) ...{
      'layout': source.layout.name,
      'rightEyeFirst': source.rightEyeFirst,
    },
  };

  static RecentItem? tryParse(Object? json) {
    if (json case {
      'uri': final String uri,
      'title': final String title,
      'position': final int position,
      'duration': final int duration,
    }) {
      final layout = SourceLayout.values.asNameMap()[json['layout']];
      return RecentItem(
        uri: uri,
        title: title,
        position: Duration(milliseconds: position),
        duration: Duration(milliseconds: duration),
        source: layout == null
            ? null
            : StereoSource(
                layout,
                rightEyeFirst: json['rightEyeFirst'] == true,
              ),
      );
    }
    return null;
  }
}

class RecentsStore extends ValueNotifier<List<RecentItem>> {
  RecentsStore(this._prefs) : super(_read(_prefs));

  static const _key = 'recents';
  static const _limit = 12;

  final SharedPreferences _prefs;

  static List<RecentItem> _read(SharedPreferences prefs) {
    final raw = prefs.getString(_key);
    if (raw == null) return const [];
    try {
      return [
        for (final entry in jsonDecode(raw) as List<dynamic>)
          if (RecentItem.tryParse(entry) case final item?)
            if (RecentItem.isNetworkUri(item.uri) ||
                File(item.uri).existsSync())
              item,
      ];
    } on Object catch (error) {
      debugPrint('Could not read recent videos: $error');
      return const [];
    }
  }

  void add(RecentItem item) => _write(
    [
      item,
      ...value.where((other) => other.uri != item.uri),
    ].take(_limit).toList(),
  );

  void remove(String uri) =>
      _write(value.where((item) => item.uri != uri).toList());

  StereoSource? sourceOf(String uri) =>
      value.where((item) => item.uri == uri).firstOrNull?.source;

  void updatePosition(String uri, Duration position, Duration duration) =>
      _update(
        uri,
        (item) => RecentItem(
          uri: item.uri,
          title: item.title,
          position: position,
          duration: duration,
          source: item.source,
        ),
      );

  void updateSource(String uri, StereoSource? source) => _update(
    uri,
    (item) => RecentItem(
      uri: item.uri,
      title: item.title,
      position: item.position,
      duration: item.duration,
      source: source,
    ),
  );

  void _update(String uri, RecentItem Function(RecentItem) change) =>
      _write([for (final item in value) item.uri == uri ? change(item) : item]);

  void _write(List<RecentItem> items) {
    value = items;
    _prefs.setString(
      _key,
      jsonEncode([for (final item in items) item.toJson()]),
    );
  }
}
