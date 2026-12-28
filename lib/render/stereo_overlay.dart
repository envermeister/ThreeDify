import 'package:flutter/widgets.dart';

import '../core/stereo_settings.dart';

/// Draws the interface separately in each half when the TV splits the screen
/// between the eyes. In the TV's 3D mode the halves overlap and look normal.
/// Both copies respond to input.
class StereoOverlay extends StatelessWidget {
  const StereoOverlay({super.key, required this.format, required this.builder});

  final OutputFormat format;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    if (!format.splitsScreen) return builder(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final eye = Expanded(
          child: ClipRect(
            child: FittedBox(
              fit: BoxFit.fill,
              child: SizedBox.fromSize(
                size: constraints.biggest,
                child: Builder(builder: builder),
              ),
            ),
          ),
        );
        return Flex(
          direction: format == OutputFormat.sideBySide
              ? Axis.horizontal
              : Axis.vertical,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [eye, eye],
        );
      },
    );
  }
}
