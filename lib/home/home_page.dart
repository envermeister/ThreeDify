import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../app.dart';
import '../calibration/calibration_page.dart';
import '../core/recents_store.dart';
import '../player/player_page.dart';

const _videoTypes = XTypeGroup(
  label: 'Video',
  extensions: [
    'mp4', 'mkv', 'mk3d', 'mov', 'm4v', 'webm', 'avi', 'ts', 'm2ts', 'mts',
    'm2t', 'ssif', 'mpg', 'mpeg', 'wmv', 'flv', '3gp', 'ogv', 'm3u8', 'm3u', //
  ],
  mimeTypes: ['video/*', 'application/x-matroska'],
  uniformTypeIdentifiers: [
    'public.movie',
    'public.video',
    'org.matroska.mkv',
    'public.data',
  ],
);

class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.services});

  final AppServices services;

  Future<void> _openFile(BuildContext context) async {
    final file = await openFile(acceptedTypeGroups: const [_videoTypes]);
    if (file == null || !context.mounted) return;
    _play(context, RecentItem.fromUri(file.path));
  }

  Future<void> _openUrl(BuildContext context) async {
    final url = await showDialog<String>(
      context: context,
      builder: (_) => const _UrlDialog(),
    );
    if (url == null || !context.mounted) return;
    _play(context, RecentItem.fromUri(url));
  }

  void _play(BuildContext context, RecentItem item) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayerPage(services: services, item: item),
      ),
    );
  }

  void _openCalibration(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CalibrationPage(services: services),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final intro = _Intro(
      onOpenFile: () => _openFile(context),
      onOpenUrl: () => _openUrl(context),
      onCalibrate: () => _openCalibration(context),
    );
    final recents = _Recents(
      store: services.recents,
      onOpen: (item) => _play(context, item),
    );
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 760) {
              return ListView(
                padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
                children: [intro, const SizedBox(height: 48), recents],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(48),
                      child: intro,
                    ),
                  ),
                ),
                const VerticalDivider(width: 1, color: AppColors.line),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(40, 56, 40, 40),
                    child: recents,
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

class _Intro extends StatelessWidget {
  const _Intro({
    required this.onOpenFile,
    required this.onOpenUrl,
    required this.onCalibrate,
  });

  final VoidCallback onOpenFile;
  final VoidCallback onOpenUrl;
  final VoidCallback onCalibrate;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 400),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Offset the artwork's transparent margin so it lines up with the
          // text.
          Transform.translate(
            offset: const Offset(-14, 0),
            child: Image.asset(
              'threedify-logo.png',
              width: 148,
              height: 148,
              cacheWidth: 444,
              filterQuality: FilterQuality.medium,
              excludeFromSemantics: true,
            ),
          ),
          const SizedBox(height: 12),
          const Wordmark(),
          const SizedBox(height: 20),
          const Text(
            'Turns ordinary videos into 3D as they play, and plays 3D movies '
            'as they are. Connect your 3D screen, put on your glasses and '
            'watch.',
            style: TextStyle(fontSize: 16, height: 1.5, color: AppColors.muted),
          ),
          const SizedBox(height: 36),
          FilledButton.icon(
            onPressed: onOpenFile,
            icon: const Icon(Icons.folder_open_rounded),
            label: const Text('Open video'),
            style: _buttonStyle,
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: onOpenUrl,
            icon: const Icon(Icons.link_rounded),
            label: const Text('Open link or stream'),
            style: _buttonStyle.copyWith(
              side: const WidgetStatePropertyAll(
                BorderSide(color: AppColors.line),
              ),
              foregroundColor: const WidgetStatePropertyAll(AppColors.text),
            ),
          ),
          const SizedBox(height: 12),
          TextButton.icon(
            onPressed: onCalibrate,
            icon: const Icon(Icons.visibility_outlined),
            label: const Text('Set up and test 3D screen'),
            style: _buttonStyle.copyWith(
              side: const WidgetStatePropertyAll(BorderSide.none),
              foregroundColor: const WidgetStatePropertyAll(AppColors.muted),
            ),
          ),
        ],
      ),
    );
  }

  static final _buttonStyle = ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size.fromHeight(52)),
    alignment: Alignment.centerLeft,
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 20)),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    textStyle: const WidgetStatePropertyAll(
      TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
    ),
  );
}

/// The name, drawn like the pictures for the two eyes drifting apart.
class Wordmark extends StatelessWidget {
  const Wordmark({super.key});

  @override
  Widget build(BuildContext context) {
    Widget layer(Color color, double offset) => Transform.translate(
      offset: Offset(offset, 0),
      child: Text(
        'ThreeDify',
        style: TextStyle(
          fontSize: 52,
          height: 1,
          fontWeight: FontWeight.w800,
          letterSpacing: -1.5,
          color: color,
        ),
      ),
    );
    return Semantics(
      label: 'ThreeDify',
      excludeSemantics: true,
      child: Stack(
        children: [
          layer(AppColors.leftEye, -3),
          layer(AppColors.rightEye, 3),
          layer(AppColors.text, 0),
        ],
      ),
    );
  }
}

class _Recents extends StatelessWidget {
  const _Recents({required this.store, required this.onOpen});

  final RecentsStore store;
  final ValueChanged<RecentItem> onOpen;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: store,
      builder: (context, items, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Recently watched',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 16),
          if (items.isEmpty)
            const Text(
              'Videos you open appear here and resume where you left off.',
              style: TextStyle(height: 1.5, color: AppColors.muted),
            ),
          for (final item in items)
            _RecentTile(
              item: item,
              onOpen: () => onOpen(item),
              onRemove: () => store.remove(item.uri),
            ),
        ],
      ),
    );
  }
}

class _RecentTile extends StatelessWidget {
  const _RecentTile({
    required this.item,
    required this.onOpen,
    required this.onRemove,
  });

  final RecentItem item;
  final VoidCallback onOpen;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onOpen,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        child: Row(
          children: [
            Icon(
              RecentItem.isNetworkUri(item.uri)
                  ? Icons.language_rounded
                  : Icons.movie_outlined,
              color: AppColors.muted,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (item.progress > 0) ...[
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: item.progress,
                      minHeight: 3,
                      borderRadius: BorderRadius.circular(2),
                      backgroundColor: AppColors.line,
                    ),
                  ],
                ],
              ),
            ),
            IconButton(
              onPressed: onRemove,
              tooltip: 'Remove from list',
              icon: const Icon(Icons.close_rounded, size: 18),
              color: AppColors.muted,
            ),
          ],
        ),
      ),
    );
  }
}

class _UrlDialog extends StatefulWidget {
  const _UrlDialog();

  @override
  State<_UrlDialog> createState() => _UrlDialogState();
}

class _UrlDialogState extends State<_UrlDialog> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final url = _controller.text.trim();
    if (!RecentItem.isNetworkUri(url) ||
        (Uri.tryParse(url)?.host ?? '').isEmpty) {
      setState(() => _error = 'Enter a full address starting with https://.');
      return;
    }
    Navigator.of(context).pop(url);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: const Text('Open link or stream'),
      content: SizedBox(
        width: 440,
        child: TextField(
          controller: _controller,
          autofocus: true,
          keyboardType: TextInputType.url,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            hintText: 'https://…/video.mp4 or .m3u8',
            helperText:
                'Must be a direct video address. DRM-protected sites won’t open.',
            helperMaxLines: 2,
            errorText: _error,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Play')),
      ],
    );
  }
}
