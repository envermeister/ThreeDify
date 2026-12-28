import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app.dart';
import '../core/stereo_settings.dart';
import '../player/panel.dart';
import 'emitter.dart';
import 'emitter_settings.dart';

/// The emitter's status and what the user should do about it, if anything.
String emitterMessage(Emitter emitter) => switch (emitter.status) {
  EmitterStatus.off => '',
  EmitterStatus.searching =>
    'No emitter found on USB. Connect your Open3DOLED emitter to set it up '
        'here. If it’s already set up, just place its sensor over the marks in '
        'the top-left corner.',
  EmitterStatus.blocked when Platform.isLinux =>
    'Can’t open the emitter. Close other apps that use it and make sure your '
        'user is in the “dialout” group.',
  EmitterStatus.blocked =>
    'Can’t open the emitter. Close other apps that use it.',
  EmitterStatus.connecting =>
    'Connecting to the emitter… If this takes more than a few seconds, unplug '
        'it and plug it back in.',
  EmitterStatus.outdated =>
    'The emitter’s firmware (version ${emitter.settings!.firmware}) is too '
        'old. Update it to version ${EmitterSettings.oldestFirmware} or later '
        'with the Open3DOLED app.',
  EmitterStatus.connected when emitter.replacesMarks =>
    'Emitter connected. Left and right are sent over USB, so its sensor isn’t '
        'needed.',
  EmitterStatus.connected => switch (emitter.sensorStatus) {
    SensorStatus.waiting => 'Emitter connected.',
    SensorStatus.noLight =>
      'Emitter connected, but its sensor sees no light. Place it over the '
          'marks in the top-left corner.',
    SensorStatus.onlyLeft =>
      'The sensor sees only the left mark. Adjust its position or the screen '
          'size until it sees both.',
    SensorStatus.onlyRight =>
      'The sensor sees only the right mark. Adjust its position or the screen '
          'size until it sees both.',
    SensorStatus.unsteady =>
      'The sensor sees light but can’t follow the marks. Cover them completely '
          'and check the screen size.',
    SensorStatus.slowScreen =>
      'In sync, but black marks keep '
          '${(emitter.sensor!.darkest * 100).round()}% of the light of white '
          'ones. The screen is too slow, or room light reaches the sensor.',
    SensorStatus.synced =>
      'In sync: the glasses switch '
          '${emitter.sensor!.rate.round()} times a second.',
  },
};

/// The emitter's settings on the setup page.
class EmitterSetup extends StatelessWidget {
  const EmitterSetup({super.key, required this.emitter, required this.store});

  final Emitter emitter;
  final StereoSettingsStore store;

  static const _sliderPadding = EdgeInsets.fromLTRB(0, 12, 8, 0);

  static String _milliseconds(double microseconds) =>
      '${(microseconds / 1000).toStringAsFixed(2)} ms';

  static int _rounded(double microseconds) => (microseconds / 10).round() * 10;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: emitter,
      builder: (context, _) {
        final settings = emitter.isConnected ? emitter.settings : null;
        final ready =
            emitter.replacesMarks ||
            emitter.sensorStatus == SensorStatus.synced;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  ready ? Icons.check_circle_rounded : Icons.sensors_rounded,
                  size: 20,
                  color: ready ? AppColors.rightEye : AppColors.muted,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    emitterMessage(emitter),
                    style: const TextStyle(height: 1.4),
                  ),
                ),
              ],
            ),
            if (settings != null) _buildChoices(settings),
            _buildSliders(settings),
          ],
        );
      },
    );
  }

  Widget _buildChoices(EmitterSettings settings) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(
        spacing: 24,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _Labeled(
            label: 'Glasses',
            child: DropdownButton(
              value: settings.glasses,
              isDense: true,
              underline: const SizedBox(),
              borderRadius: BorderRadius.circular(8),
              items: [
                for (final glasses in GlassesType.values)
                  DropdownMenuItem(value: glasses, child: Text(glasses.label)),
              ],
              onChanged: (glasses) => emitter.update(glasses: glasses),
            ),
          ),
          _Labeled(
            label: 'Sync',
            child: DropdownButton(
              value: settings.syncsOverUsb,
              isDense: true,
              underline: const SizedBox(),
              borderRadius: BorderRadius.circular(8),
              items: const [
                DropdownMenuItem(value: false, child: Text('Screen sensor')),
                DropdownMenuItem(value: true, child: Text('USB, no sensor')),
              ],
              onChanged: (usb) => emitter.update(syncsOverUsb: usb),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSliders(EmitterSettings? settings) {
    final frame = math.max(settings?.frameTime ?? 0, 5000);
    return Row(
      children: [
        if (!emitter.replacesMarks)
          Expanded(
            child: PanelSlider(
              padding: _sliderPadding,
              label: 'Screen size',
              value: store.value.screenInches,
              min: StereoSettings.minScreenInches,
              max: StereoSettings.maxScreenInches,
              format: (v) => '${v.round()} in',
              onChanged: (v) => store.value = store.value.copyWith(
                screenInches: v.roundToDouble(),
              ),
            ),
          ),
        if (settings != null) ...[
          Expanded(
            child: PanelSlider(
              padding: _sliderPadding,
              label: 'Shutter delay',
              value: settings.openDelay.toDouble(),
              max: math.max(frame, settings.openDelay).toDouble(),
              format: _milliseconds,
              onChanged: (v) => emitter.update(openDelay: _rounded(v)),
            ),
          ),
          Expanded(
            child: PanelSlider(
              padding: _sliderPadding,
              label: 'Open time',
              value: settings.openTime.toDouble(),
              min: 1000,
              max: math.max(frame, settings.openTime).toDouble(),
              format: _milliseconds,
              onChanged: (v) => emitter.update(openTime: _rounded(v)),
            ),
          ),
        ],
      ],
    );
  }
}

class _Labeled extends StatelessWidget {
  const _Labeled({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: const TextStyle(color: AppColors.muted)),
        const SizedBox(width: 10),
        child,
      ],
    );
  }
}
