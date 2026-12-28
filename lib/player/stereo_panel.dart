import 'package:flutter/material.dart';

import '../core/platform_info.dart';
import '../core/stereo_settings.dart';
import '../emitter/emitter.dart';
import '../emitter/emitter_setup.dart';
import 'panel.dart';
import 'player_session.dart';
import 'player_ui_state.dart';

class StereoPanel extends StatelessWidget {
  const StereoPanel({
    super.key,
    required this.session,
    required this.ui,
    required this.emitter,
    required this.onCalibrate,
  });

  final PlayerSession session;
  final PlayerUiState ui;
  final Emitter emitter;
  final VoidCallback onCalibrate;

  @override
  Widget build(BuildContext context) {
    final settings = session.settings;
    return ListenableBuilder(
      listenable: Listenable.merge([settings, session.manualSource, emitter]),
      builder: (context, _) {
        final current = settings.value;
        return PanelSurface(
          children: [
            const PanelHeading('Screen layout'),
            for (final format in outputFormats)
              PanelOption(
                label: format.label,
                description: switch (format) {
                  OutputFormat.flat when current.source.is3D =>
                    'Shows the left eye only.',
                  OutputFormat.frameSequential when current.format == format =>
                    emitterMessage(emitter),
                  _ => format.description,
                },
                selected: current.format == format,
                onTap: () => settings.value = current.copyWith(format: format),
              ),
            if (!current.source.is3D) ...[
              const PanelHeading('Depth'),
              PanelSlider(
                label: '3D strength',
                value: current.strength,
                onChanged: (v) =>
                    settings.value = current.copyWith(strength: v),
              ),
              PanelSlider(
                label: 'Pop-out',
                value: current.popOut,
                onChanged: (v) => settings.value = current.copyWith(popOut: v),
              ),
            ],
            ..._buildSource(current.source),
            const PanelHeading('Glasses'),
            PanelSlider(
              label: 'Ghosting reduction',
              value: current.ghostReduction,
              max: 0.1,
              onChanged: (v) =>
                  settings.value = current.copyWith(ghostReduction: v),
            ),
            PanelSwitch(
              label: 'Swap left and right eyes',
              value: current.swapEyes,
              onChanged: (v) => settings.value = current.copyWith(swapEyes: v),
            ),
            const Divider(height: 24),
            if (!current.source.is3D)
              PanelSwitch(
                label: 'Show depth map',
                value: ui.showDepth,
                onChanged: (_) => ui.toggleDepth(),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: TextButton(
                onPressed: onCalibrate,
                child: const Text('Set up and test 3D screen'),
              ),
            ),
          ],
        );
      },
    );
  }

  List<Widget> _buildSource(StereoSource source) {
    final manual = session.manualSource.value;
    return [
      const PanelHeading('Source video'),
      if (session.isMvc)
        PanelOption(
          label: 'Blu-ray 3D (MVC)',
          description: 'Full resolution for both eyes.',
          selected: true,
          onTap: () {},
        )
      else ...[
        PanelOption(
          label: 'Automatic',
          description: manual == null
              ? 'Detected: ${source.layout.label}'
              : null,
          selected: manual == null,
          onTap: () => session.selectSource(null),
        ),
        for (final layout in SourceLayout.values)
          PanelOption(
            label: layout.label,
            selected: manual?.layout == layout,
            onTap: () => session.selectSource(StereoSource(layout)),
          ),
      ],
      if (source.is3D)
        PanelSwitch(
          label: 'Right eye comes first in the video',
          value: source.rightEyeFirst,
          onChanged: (v) => session.selectSource(
            StereoSource(source.layout, rightEyeFirst: v),
          ),
        ),
    ];
  }
}
