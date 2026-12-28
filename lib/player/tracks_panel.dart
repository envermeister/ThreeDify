import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'panel.dart';

const _subtitleTypes = XTypeGroup(
  label: 'Subtitles',
  extensions: ['srt', 'ass', 'ssa', 'vtt', 'sub'],
  mimeTypes: ['text/*', 'application/x-subrip'],
  uniformTypeIdentifiers: ['public.text', 'public.data'],
);

class TracksPanel extends StatelessWidget {
  const TracksPanel({super.key, required this.player});

  final Player player;

  Future<void> _addSubtitle() async {
    final file = await openFile(acceptedTypeGroups: const [_subtitleTypes]);
    if (file == null) return;
    await player.setSubtitleTrack(
      SubtitleTrack.uri(Uri.file(file.path).toString(), title: file.name),
    );
  }

  static String _name(String id, String? title, String? language) {
    final parts = [
      if (title != null && title.isNotEmpty) title,
      if (language != null && language.isNotEmpty) language.toUpperCase(),
    ];
    return parts.isEmpty ? 'Track $id' : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder(
      stream: player.stream.tracks,
      builder: (context, _) => StreamBuilder(
        stream: player.stream.track,
        builder: (context, _) {
          final selected = player.state.track;
          final subtitles = player.state.tracks.subtitle
              .where((t) => t.id != 'auto' && t.id != 'no')
              .toList();
          final audio = player.state.tracks.audio
              .where((t) => t.id != 'auto' && t.id != 'no')
              .toList();
          return PanelSurface(
            children: [
              const PanelHeading('Subtitles'),
              PanelOption(
                label: 'Off',
                selected: selected.subtitle.id == 'no',
                onTap: () => player.setSubtitleTrack(SubtitleTrack.no()),
              ),
              for (final track in subtitles)
                PanelOption(
                  label: _name(track.id, track.title, track.language),
                  selected:
                      selected.subtitle.id == track.id ||
                      (selected.subtitle.id == 'auto' &&
                          track == subtitles.first),
                  onTap: () => player.setSubtitleTrack(track),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: TextButton(
                  onPressed: _addSubtitle,
                  child: const Text('Add subtitle file'),
                ),
              ),
              const PanelHeading('Audio'),
              for (final track in audio)
                PanelOption(
                  label: _name(track.id, track.title, track.language),
                  selected:
                      selected.audio.id == track.id ||
                      (selected.audio.id == 'auto' && track == audio.first),
                  onTap: () => player.setAudioTrack(track),
                ),
            ],
          );
        },
      ),
    );
  }
}
