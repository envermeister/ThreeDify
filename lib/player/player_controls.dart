import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import '../app.dart';
import '../core/platform_info.dart';
import '../core/stereo_settings.dart';
import '../emitter/emitter.dart';
import 'player_session.dart';
import 'player_ui_state.dart';
import 'stereo_panel.dart';
import 'tracks_panel.dart';

class PlayerControls extends StatelessWidget {
  const PlayerControls({
    super.key,
    required this.session,
    required this.ui,
    required this.emitter,
    required this.onBack,
    required this.onCalibrate,
  });

  final PlayerSession session;
  final PlayerUiState ui;
  final Emitter emitter;
  final VoidCallback onBack;
  final VoidCallback onCalibrate;

  void _onTap() {
    if (ui.panel != PlayerPanel.none) {
      ui.closePanel();
    } else if (isDesktop) {
      unawaited(session.player.playOrPause());
      ui.poke();
    } else if (ui.visible) {
      ui.hide();
    } else {
      ui.poke();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: ui.visible ? MouseCursor.defer : SystemMouseCursors.none,
      onHover: (_) => ui.poke(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _onTap,
            onDoubleTap: isDesktop ? ScreenMode.toggleFullScreen : null,
          ),
          _StatusLayer(session: session),
          IgnorePointer(
            ignoring: !ui.visible,
            child: AnimatedOpacity(
              opacity: ui.visible ? 1 : 0,
              duration: const Duration(milliseconds: 180),
              child: Stack(
                children: [
                  Align(
                    alignment: Alignment.topCenter,
                    child: _TopBar(session: session, ui: ui, onBack: onBack),
                  ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: _BottomBar(session: session, ui: ui),
                  ),
                ],
              ),
            ),
          ),
          if (ui.panel != PlayerPanel.none)
            Align(
              alignment: Alignment.centerRight,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 64, 16, 96),
                  child: switch (ui.panel) {
                    PlayerPanel.tracks => TracksPanel(player: session.player),
                    _ => StereoPanel(
                      session: session,
                      ui: ui,
                      emitter: emitter,
                      onCalibrate: onCalibrate,
                    ),
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _StatusLayer extends StatelessWidget {
  const _StatusLayer({required this.session});

  final PlayerSession session;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Center(
        child: ValueListenableBuilder(
          valueListenable: session.error,
          builder: (context, error, _) {
            if (error != null) {
              return ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Text(
                  'Could not open the video. Check that the file or link is '
                  'accessible.\n\n$error',
                  textAlign: TextAlign.center,
                  style: const TextStyle(height: 1.5),
                ),
              );
            }
            return StreamBuilder(
              stream: session.player.stream.buffering,
              initialData: session.player.state.buffering,
              builder: (context, snapshot) => snapshot.data ?? false
                  ? const CircularProgressIndicator()
                  : const SizedBox.shrink(),
            );
          },
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.session,
    required this.ui,
    required this.onBack,
  });

  final PlayerSession session;
  final PlayerUiState ui;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xB3000000), Color(0x00000000)],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 16, 24),
          child: Row(
            children: [
              ControlButton(
                icon: Icons.arrow_back_rounded,
                label: 'Back',
                onPressed: onBack,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  session.item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              _FormatChip(session: session, ui: ui),
            ],
          ),
        ),
      ),
    );
  }
}

class _FormatChip extends StatelessWidget {
  const _FormatChip({required this.session, required this.ui});

  final PlayerSession session;
  final PlayerUiState ui;

  @override
  Widget build(BuildContext context) {
    final open = ui.panel == PlayerPanel.stereo;
    return ValueListenableBuilder(
      valueListenable: session.settings,
      builder: (context, settings, _) => FilledButton.icon(
        onPressed: () => ui.togglePanel(PlayerPanel.stereo),
        style: FilledButton.styleFrom(
          backgroundColor: open ? AppColors.rightEye : const Color(0x33FFFFFF),
          foregroundColor: open ? AppColors.background : AppColors.text,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        icon: const Icon(Icons.view_in_ar_rounded, size: 18),
        label: Text(
          settings.format == OutputFormat.flat
              ? '3D off'
              : '3D: ${settings.format.label}',
        ),
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.session, required this.ui});

  final PlayerSession session;
  final PlayerUiState ui;

  @override
  Widget build(BuildContext context) {
    final player = session.player;
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Color(0xCC000000), Color(0x00000000)],
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 32, 12, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _SeekBar(player: player, ui: ui),
              Row(
                children: [
                  StreamBuilder(
                    stream: player.stream.playing,
                    initialData: player.state.playing,
                    builder: (context, snapshot) {
                      final playing = snapshot.data ?? false;
                      return ControlButton(
                        icon: playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        label: playing ? 'Pause' : 'Play',
                        size: 34,
                        onPressed: player.playOrPause,
                      );
                    },
                  ),
                  ControlButton(
                    icon: Icons.replay_10_rounded,
                    label: 'Back 10 seconds',
                    onPressed: () =>
                        session.seekBy(const Duration(seconds: -10)),
                  ),
                  ControlButton(
                    icon: Icons.forward_10_rounded,
                    label: 'Forward 10 seconds',
                    onPressed: () =>
                        session.seekBy(const Duration(seconds: 10)),
                  ),
                  if (isDesktop) _VolumeControl(player: player),
                  const Spacer(),
                  ControlButton(
                    icon: Icons.subtitles_outlined,
                    label: 'Subtitles and audio',
                    active: ui.panel == PlayerPanel.tracks,
                    onPressed: () => ui.togglePanel(PlayerPanel.tracks),
                  ),
                  if (isDesktop)
                    const ControlButton(
                      icon: Icons.fullscreen_rounded,
                      label: 'Full screen',
                      onPressed: ScreenMode.toggleFullScreen,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SeekBar extends StatelessWidget {
  const _SeekBar({required this.player, required this.ui});

  final Player player;
  final PlayerUiState ui;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder(
      stream: player.stream.position,
      initialData: player.state.position,
      builder: (context, snapshot) {
        final duration = player.state.duration;
        final position = ui.scrubPosition ?? snapshot.data ?? Duration.zero;
        final total = duration.inMilliseconds.toDouble();
        // Live streams have no duration.
        if (total <= 0) return const SizedBox(height: 12);
        return Row(
          children: [
            _TimeLabel(position),
            Expanded(
              child: Slider(
                max: total,
                value: position.inMilliseconds.toDouble().clamp(0, total),
                semanticFormatterCallback: (v) =>
                    formatDuration(Duration(milliseconds: v.round())),
                onChanged: (v) => ui.scrub(Duration(milliseconds: v.round())),
                onChangeEnd: (v) async {
                  await player.seek(Duration(milliseconds: v.round()));
                  ui.scrub(null);
                },
              ),
            ),
            _TimeLabel(duration),
          ],
        );
      },
    );
  }
}

class _TimeLabel extends StatelessWidget {
  const _TimeLabel(this.value);

  final Duration value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Text(
        formatDuration(value),
        style: const TextStyle(
          fontSize: 13,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _VolumeControl extends StatelessWidget {
  const _VolumeControl({required this.player});

  final Player player;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder(
      stream: player.stream.volume,
      initialData: player.state.volume,
      builder: (context, snapshot) {
        final volume = (snapshot.data ?? 100).clamp(0.0, 100.0);
        return Row(
          children: [
            const SizedBox(width: 8),
            Icon(
              volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
              size: 22,
            ),
            SizedBox(
              width: 120,
              child: Slider(
                max: 100,
                value: volume,
                onChanged: player.setVolume,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The player doesn't use [IconButton.tooltip]: its bubble shows in one eye
/// only.
class ControlButton extends StatelessWidget {
  const ControlButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.size = 26,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final double size;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      iconSize: size,
      color: active ? AppColors.rightEye : AppColors.text,
      icon: Icon(icon, semanticLabel: label),
    );
  }
}

String formatDuration(Duration value) {
  String two(int n) => n.toString().padLeft(2, '0');
  final minutes = two(value.inMinutes.remainder(60));
  final seconds = two(value.inSeconds.remainder(60));
  return value.inHours > 0
      ? '${value.inHours}:$minutes:$seconds'
      : '$minutes:$seconds';
}
