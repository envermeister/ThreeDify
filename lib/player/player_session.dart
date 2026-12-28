import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../core/platform_info.dart';
import '../core/recents_store.dart';
import '../core/stereo_settings.dart';
import '../depth/isolate_depth_source.dart';
import '../render/stereo_pipeline.dart';
import '../render/stereo_shaders.dart';
import '../stereo/mvc_library.dart';
import '../stereo/source_detector.dart';

/// Manages the player, 3D pipeline and saved position of a single video.
class PlayerSession {
  PlayerSession._({
    required this.item,
    required this.settings,
    required this.recents,
    required this.pipeline,
    required this.player,
    required MvcVideo? mvc,
    // Must be attached before the video opens, or mpv starts without video
    // output.
  }) : _mvc = mvc,
       video = VideoController(
         player,
         configuration: VideoControllerConfiguration(
           // Uncompressed frames are copied without being sent to the hardware.
           hwdec: mvc == null ? null : 'no',
         ),
       ) {
    settings.addListener(_syncAudioDelay);
    _syncAudioDelay();
    _subscriptions
      ..add(player.stream.error.listen(_onError))
      ..add(
        player.stream.width.listen((width) {
          if ((width ?? 0) > 0) error.value = null;
        }),
      );
    _saveTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _savePosition(),
    );
  }

  static Future<PlayerSession> open({
    required RecentItem item,
    required StereoShaders shaders,
    required StereoSettingsStore settings,
    required RecentsStore recents,
  }) async {
    final (depthSource, mvc) = await (
      IsolateDepthSource.spawn(),
      MvcLibrary.probe(item.uri),
    ).wait;
    final session = PlayerSession._(
      item: item,
      settings: settings,
      recents: recents,
      pipeline: StereoPipeline(shaders: shaders, depthSource: depthSource),
      player: Player(
        configuration: const PlayerConfiguration(title: 'ThreeDify'),
      ),
      mvc: mvc,
    );
    final remembered = recents.sourceOf(item.uri);
    recents.add(item);
    recents.updateSource(item.uri, remembered);
    session.manualSource.value = remembered;
    session._applySource();
    unawaited(session._start());
    return session;
  }

  final RecentItem item;
  final StereoSettingsStore settings;
  final RecentsStore recents;
  final StereoPipeline pipeline;
  final Player player;
  final VideoController video;
  final error = ValueNotifier<String?>(null);

  /// The 3D layout the user picked for this video; `null` means automatic.
  final manualSource = ValueNotifier<StereoSource?>(null);

  final _subscriptions = <StreamSubscription<void>>[];
  late final Timer _saveTimer;
  late final _detector = SourceDetector(
    player: player,
    video: video,
    pipeline: pipeline,
    onDetected: (source) {
      _detected = source;
      _applySource();
    },
  );
  MvcVideo? _mvc;
  StereoSource? _detected;
  bool? _audioDelayed;
  bool _disposed = false;

  /// The single-eye frame shown for a moment while MVC opens must not be drawn
  /// as 3D.
  bool get canDraw => _canDraw;
  late bool _canDraw = !isMvc;

  /// Both eyes are decoded from a Blu-ray 3D (MVC) stream, so the layout is
  /// known.
  bool get isMvc => _mvc != null;

  /// If [source] is `null`, the layout is detected automatically.
  void selectSource(StereoSource? source) {
    manualSource.value = source;
    recents.updateSource(item.uri, source);
    _applySource();
    if (isMvc) return;
    if (source == null) {
      _detector.start(item.title);
    } else {
      _detector.stop();
    }
  }

  void _applySource() {
    final manual = manualSource.value;
    final mvc = _mvc;
    final source = mvc != null
        ? StereoSource(
            SourceLayout.topBottom,
            rightEyeFirst: manual?.rightEyeFirst ?? mvc.rightEyeFirst,
          )
        : manual ?? _detected ?? StereoSource.mono;
    settings.value = settings.value.copyWith(source: source);
  }

  Future<void> _start() async {
    final platform = player.platform;
    final media = Media(item.uri, start: item.resumePosition);
    if (platform is! NativePlayer) return player.open(media);

    // Keep mpv from turning tagged 3D videos into 2D by itself.
    await platform.setProperty('video-stereo-mode', 'no');
    if (_mvc case final mvc?) {
      if (await _openMvc(platform, media, mvc) || _disposed) return;
      debugPrint('Could not open MVC, playing the left eye only');
      _mvc = null;
      _canDraw = true;
      _applySource();
      await platform.setProperty('hwdec', 'auto');
      await player.play();
    } else {
      await player.open(media);
    }
    if (!_disposed && manualSource.value == null) _detector.start(item.title);
  }

  /// Audio and subtitles come from the file itself, the picture from a virtual
  /// file that stacks the two eyes.
  Future<bool> _openMvc(
    NativePlayer platform,
    Media media,
    MvcVideo mvc,
  ) async {
    try {
      final properties = {
        // Frames take 150 MB a second; they must not be written to disk, and
        // only a short stretch should wait in memory.
        'cache': 'no',
        'cache-on-disk': 'no',
        'demuxer-max-bytes': isDesktop ? '192MiB' : '64MiB',
        'demuxer-max-back-bytes': '0',
      };
      for (final MapEntry(:key, :value) in properties.entries) {
        await platform.setProperty(key, value);
      }
      if (!await MvcLibrary.register(platform)) return false;
      final loaded = player.stream.duration
          .firstWhere((duration) => duration > Duration.zero)
          .timeout(const Duration(seconds: 20));
      await player.open(media, play: false);
      await loaded;
      await platform.command([
        'video-add',
        MvcLibrary.streamUri(mvc.path),
        'select',
      ]);
      final external = await platform.getProperty(
        'current-tracks/video/external',
      );
      if (external != 'yes') return false;
      // The picture was added later; seek to the same spot so audio waits for
      // the first frame.
      await platform.command(['seek', '0', 'relative+exact']);
      await player.play();
      // The new frame size is only reported while playing.
      await _untilStacked();
      _canDraw = true;
      return true;
    } on Object catch (error) {
      debugPrint('Error while opening MVC: $error');
      return false;
    }
  }

  /// Waits until the first single-eye frame gives way to the two stacked eyes.
  Future<void> _untilStacked() async {
    final watch = Stopwatch()..start();
    while (!_disposed && watch.elapsed < const Duration(seconds: 5)) {
      final size = video.rect.value?.size;
      if (size != null && !size.isEmpty && size.aspectRatio < 1.25) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<void> seekBy(Duration offset) {
    final duration = player.state.duration;
    var target = player.state.position + offset;
    if (target < Duration.zero) target = Duration.zero;
    if (duration > Duration.zero && target > duration) target = duration;
    return player.seek(target);
  }

  Future<void> changeVolume(double delta) =>
      player.setVolume((player.state.volume + delta).clamp(0, 100));

  void _syncAudioDelay() {
    final delayed = settings.value.needsPipeline;
    if (delayed == _audioDelayed) return;
    _audioDelayed = delayed;
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    final seconds = delayed
        ? StereoPipeline.displayDelay.inMilliseconds / 1000
        : 0;
    unawaited(platform.setProperty('audio-delay', '$seconds'));
  }

  void _onError(String message) {
    debugPrint('Player error: $message');
    // Errors after the picture appears are mostly temporary decoder warnings.
    if ((player.state.width ?? 0) == 0) error.value = message;
  }

  void _savePosition() {
    final state = player.state;
    if (state.duration > Duration.zero) {
      recents.updatePosition(item.uri, state.position, state.duration);
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    _saveTimer.cancel();
    _detector.stop();
    settings.removeListener(_syncAudioDelay);
    // Listeners can't be notified while the widget tree is being torn down.
    await Future<void>.value();
    _savePosition();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    pipeline.dispose();
    await player.dispose();
    error.dispose();
    manualSource.dispose();
  }
}
