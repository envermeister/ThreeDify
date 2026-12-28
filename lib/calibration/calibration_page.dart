import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/platform_info.dart';
import '../core/stereo_settings.dart';
import '../emitter/emitter.dart';
import '../emitter/emitter_setup.dart';
import '../render/eye_clock.dart';
import '../render/stereo_overlay.dart';
import '../render/stereo_view.dart';
import 'speed_test.dart';
import 'test_pattern.dart';

/// Lets the user pick a screen layout and confirm it through their glasses.
class CalibrationPage extends StatefulWidget {
  const CalibrationPage({super.key, required this.services});

  final AppServices services;

  @override
  State<CalibrationPage> createState() => _CalibrationPageState();
}

class _CalibrationPageState extends State<CalibrationPage>
    with SingleTickerProviderStateMixin {
  final ui.Image _pattern = renderTestPattern();
  final _eyeClock = EyeClock();
  late final Ticker _ticker = createTicker(_onTick);
  bool _showGuide = true;
  bool _speedTest = false;

  StereoSettingsStore get _store => widget.services.settings;
  Emitter get _emitter => widget.services.emitter;

  @override
  void initState() {
    super.initState();
    unawaited(ScreenMode.enterPlayback());
    _ticker.start();
    _eyeClock.addListener(() => _emitter.follow(_eyeClock));
    _emitter.monitoring = true;
  }

  void _onTick(Duration _) {
    if (_store.value.format != OutputFormat.frameSequential) return;
    _eyeClock.advance(
      SchedulerBinding.instance.currentSystemFrameTimeStamp,
      View.of(context).display.refreshRate,
    );
  }

  @override
  void dispose() {
    _emitter
      ..monitoring = false
      ..save();
    _ticker.dispose();
    _eyeClock.dispose();
    _pattern.dispose();
    super.dispose();
  }

  Future<void> _close() async {
    if (await ScreenMode.isFullScreen()) {
      await ScreenMode.exitFullScreen();
      return;
    }
    if (!mounted) return;
    // Keep landscape if this page was opened over the player.
    final navigator = Navigator.of(context)..pop();
    if (!navigator.canPop()) await ScreenMode.leavePlayback();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.keyF:
        unawaited(ScreenMode.toggleFullScreen());
      case LogicalKeyboardKey.keyS:
        _store.value = _store.value.copyWith(swapEyes: !_store.value.swapEyes);
      case LogicalKeyboardKey.escape:
        unawaited(_close());
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: ValueListenableBuilder(
          valueListenable: _store,
          builder: (context, settings, _) {
            final isFlat = settings.format == OutputFormat.flat;
            final isActive = settings.format == OutputFormat.frameSequential;
            return Stack(
              fit: StackFit.expand,
              children: [
                if (isActive && _speedTest)
                  CustomPaint(painter: SpeedTestPainter(_eyeClock))
                else if (!isFlat)
                  CustomPaint(
                    painter: StereoImagePainter(
                      shaders: widget.services.shaders,
                      image: _pattern,
                      aspectRatio: 16 / 9,
                      settings: settings.copyWith(
                        source: const StereoSource(SourceLayout.sideBySide),
                      ),
                      eyeClock: _eyeClock,
                      pixelRatio: pixelRatio,
                    ),
                  ),
                StereoOverlay(
                  format: settings.format,
                  builder: (context) => ExcludeFocus(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() => _showGuide = !_showGuide),
                        ),
                        if (_showGuide)
                          Align(
                            alignment: Alignment.bottomCenter,
                            child: _Guide(
                              store: _store,
                              emitter: _emitter,
                              speedTest: isActive && _speedTest,
                              onSpeedTest: () =>
                                  setState(() => _speedTest = !_speedTest),
                              onClose: _close,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (isActive && !_speedTest)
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
            );
          },
        ),
      ),
    );
  }
}

class _Guide extends StatelessWidget {
  const _Guide({
    required this.store,
    required this.emitter,
    required this.speedTest,
    required this.onSpeedTest,
    required this.onClose,
  });

  final StereoSettingsStore store;
  final Emitter emitter;
  final bool speedTest;
  final VoidCallback onSpeedTest;
  final VoidCallback onClose;

  static const _speedTestInstructions =
      'Film the screen with a phone in slow motion at 240 fps and play it back. '
      'If the middle square flips between the two side shades or beyond, the '
      'screen is fast enough. If it stays grey, shutter glasses can’t separate '
      'the eyes on this screen.';

  static String _instructions(
    OutputFormat format,
    double refreshRate,
  ) => switch (format) {
    OutputFormat.frameSequential when !EyeClock.supports(refreshRate) =>
      'This screen runs at ${refreshRate.round()} Hz. Active shutter needs '
          '120 Hz or more, so only the left eye is shown. Raise the refresh '
          'rate in your display settings.',
    OutputFormat.frameSequential =>
      'Go full screen and close one eye at a time: the left eye should see '
          'only LEFT, the right eye only RIGHT. If the other word shows '
          'through, adjust the shutter delay, then shorten the open time. If '
          'it stays, the screen may be too slow: run the speed test. It '
          'flashes rapidly, so skip it if flashing lights affect you.',
    OutputFormat.rowInterleaved when !isDesktop =>
      'Phones and tablets scale the picture when mirroring it to a TV, so this '
          'layout won’t work there. Choose top and bottom or side by side.',
    OutputFormat.rowInterleaved =>
      'Turn off the screen’s own 3D mode, set its native resolution and go '
          'full screen. Close one eye at a time: the left eye should see only '
          'LEFT, the right eye only RIGHT. If they mix, set the TV’s picture '
          'size to “Just Scan / 1:1” and the HDMI input type to “PC”.',
    OutputFormat.topBottom =>
      'Choose Top & Bottom in the TV’s 3D menu. Close one eye at a time: the '
          'left eye should see only LEFT, the right eye only RIGHT.',
    OutputFormat.sideBySide =>
      'Choose Side by Side in the TV’s 3D menu. Close one eye at a time: the '
          'left eye should see only LEFT, the right eye only RIGHT.',
    OutputFormat.anaglyph =>
      'The red lens goes over your left eye. Close one eye at a time: LEFT '
          'should stand out to the left eye, RIGHT to the right eye.',
    OutputFormat.flat => 'Choose a 3D layout to see the test pattern.',
  };

  @override
  Widget build(BuildContext context) {
    final settings = store.value;
    final refreshRate = View.of(context).display.refreshRate;
    final isActive = settings.format == OutputFormat.frameSequential;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Material(
          color: AppColors.surface.withValues(alpha: 0.96),
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    speedTest
                        ? _speedTestInstructions
                        : _instructions(settings.format, refreshRate),
                    style: const TextStyle(height: 1.45),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    isDesktop
                        ? 'Click the pattern to hide or show this box.'
                        : 'Tap the pattern to hide or show this box.',
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.muted,
                    ),
                  ),
                  if (isActive && !speedTest && EyeClock.supports(refreshRate))
                    EmitterSetup(emitter: emitter, store: store),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final format in outputFormats.skip(1))
                        ChoiceChip(
                          label: Text(format.label),
                          selected: settings.format == format,
                          showCheckmark: false,
                          onSelected: (_) =>
                              store.value = settings.copyWith(format: format),
                        ),
                      if (isActive && EyeClock.supports(refreshRate))
                        TextButton(
                          onPressed: onSpeedTest,
                          child: Text(
                            speedTest
                                ? 'Back to test pattern'
                                : 'Screen speed test',
                          ),
                        ),
                      TextButton(
                        onPressed: () => store.value = settings.copyWith(
                          swapEyes: !settings.swapEyes,
                        ),
                        child: Text(
                          settings.swapEyes
                              ? 'Eyes swapped: undo'
                              : 'Swap if LEFT and RIGHT are reversed',
                        ),
                      ),
                      if (isDesktop)
                        const TextButton(
                          onPressed: ScreenMode.toggleFullScreen,
                          child: Text('Full screen'),
                        ),
                      FilledButton(
                        onPressed: onClose,
                        child: const Text('Done'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
