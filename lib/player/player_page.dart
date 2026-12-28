import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../calibration/calibration_page.dart';
import '../core/platform_info.dart';
import '../core/recents_store.dart';
import '../core/stereo_settings.dart';
import '../emitter/emitter.dart';
import '../render/eye_clock.dart';
import '../render/stereo_overlay.dart';
import '../render/stereo_view.dart';
import 'player_controls.dart';
import 'player_session.dart';
import 'player_ui_state.dart';
import 'subtitle_text.dart';

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key, required this.services, required this.item});

  final AppServices services;
  final RecentItem item;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  final _ui = PlayerUiState();
  final _eyeClock = EyeClock();
  PlayerSession? _session;

  Emitter get _emitter => widget.services.emitter;

  @override
  void initState() {
    super.initState();
    _eyeClock.addListener(() => _emitter.follow(_eyeClock));
    unawaited(ScreenMode.enterPlayback());
    unawaited(_open());
  }

  Future<void> _open() async {
    final session = await PlayerSession.open(
      item: widget.item,
      shaders: widget.services.shaders,
      settings: widget.services.settings,
      recents: widget.services.recents,
    );
    if (!mounted) return session.dispose();
    setState(() => _session = session);
  }

  @override
  void dispose() {
    unawaited(ScreenMode.leavePlayback());
    unawaited(_session?.dispose());
    _ui.dispose();
    _eyeClock.dispose();
    super.dispose();
  }

  Future<void> _openCalibration() async {
    final player = _session?.player;
    await player?.pause();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CalibrationPage(services: widget.services),
      ),
    );
  }

  Future<void> _handleEscape() async {
    if (_ui.panel != PlayerPanel.none) {
      _ui.closePanel();
    } else if (await ScreenMode.isFullScreen()) {
      await ScreenMode.exitFullScreen();
    } else if (mounted) {
      Navigator.of(context).pop();
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final session = _session;
    if (event is KeyUpEvent || session == null) return KeyEventResult.ignored;
    final store = session.settings;
    final settings = store.value;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.space:
        unawaited(session.player.playOrPause());
      case LogicalKeyboardKey.arrowLeft:
        unawaited(session.seekBy(const Duration(seconds: -10)));
      case LogicalKeyboardKey.arrowRight:
        unawaited(session.seekBy(const Duration(seconds: 10)));
      case LogicalKeyboardKey.arrowUp:
        unawaited(session.changeVolume(5));
      case LogicalKeyboardKey.arrowDown:
        unawaited(session.changeVolume(-5));
      case LogicalKeyboardKey.keyF:
        unawaited(ScreenMode.toggleFullScreen());
      case LogicalKeyboardKey.keyS:
        store.value = settings.copyWith(swapEyes: !settings.swapEyes);
      case LogicalKeyboardKey.keyD:
        _ui.toggleDepth();
      case LogicalKeyboardKey.keyM:
        final next = outputFormats.indexOf(settings.format) + 1;
        store.value = settings.copyWith(
          format: outputFormats[next % outputFormats.length],
        );
      case LogicalKeyboardKey.minus:
        store.value = settings.copyWith(
          strength: (settings.strength - 0.05).clamp(0, 1),
        );
      case LogicalKeyboardKey.equal || LogicalKeyboardKey.add:
        store.value = settings.copyWith(
          strength: (settings.strength + 0.05).clamp(0, 1),
        );
      case LogicalKeyboardKey.escape:
        unawaited(_handleEscape());
      default:
        return KeyEventResult.ignored;
    }
    _ui.poke();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: session == null
            ? const Center(child: CircularProgressIndicator())
            : ListenableBuilder(
                listenable: _ui,
                builder: (context, _) => Stack(
                  fit: StackFit.expand,
                  children: [
                    StereoView(
                      session: session,
                      eyeClock: _eyeClock,
                      showDepth: _ui.showDepth,
                    ),
                    _buildOverlay(session),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildOverlay(PlayerSession session) {
    return ValueListenableBuilder(
      valueListenable: session.settings,
      builder: (context, settings, _) => StereoOverlay(
        format: _ui.showDepth && !settings.source.is3D
            ? OutputFormat.flat
            : settings.format,
        builder: (context) => Stack(
          fit: StackFit.expand,
          children: [
            SubtitleText(player: session.player, raised: _ui.visible),
            ExcludeFocus(
              child: PlayerControls(
                session: session,
                ui: _ui,
                emitter: _emitter,
                onBack: () => Navigator.of(this.context).pop(),
                onCalibrate: _openCalibration,
              ),
            ),
            if (settings.format == OutputFormat.frameSequential)
              ListenableBuilder(
                listenable: _emitter,
                builder: (context, _) => _emitter.replacesMarks
                    ? const SizedBox()
                    : SyncMarks(
                        clock: _eyeClock,
                        screenInches: settings.screenInches,
                      ),
              ),
          ],
        ),
      ),
    );
  }
}
