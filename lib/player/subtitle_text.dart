import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

class SubtitleText extends StatelessWidget {
  const SubtitleText({super.key, required this.player, required this.raised});

  final Player player;

  /// Subtitles move up while the controls are visible.
  final bool raised;

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    return IgnorePointer(
      child: StreamBuilder(
        stream: player.stream.subtitle,
        initialData: player.state.subtitle,
        builder: (context, snapshot) {
          final text = (snapshot.data ?? const <String>[])
              .where((line) => line.trim().isNotEmpty)
              .join('\n');
          if (text.isEmpty) return const SizedBox.shrink();
          return AnimatedPadding(
            duration: const Duration(milliseconds: 180),
            padding: EdgeInsets.fromLTRB(
              48,
              0,
              48,
              raised ? 120 : height * 0.06,
            ),
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Text(
                text,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: (height * 0.045).clamp(16, 56),
                  height: 1.3,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                  shadows: const [
                    Shadow(blurRadius: 3, offset: Offset(0, 1)),
                    Shadow(blurRadius: 10),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
