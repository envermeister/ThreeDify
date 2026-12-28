import '../core/stereo_settings.dart';

/// Dosya adındaki 3D etiketlerinden düzeni çıkarır, emin değilse `null` döner.
///
/// "SBS" ve "TAB" gibi kısaltmaların başka anlamları da vardır (örneğin bir
/// televizyon kanalı); bunlar yalnızca adda "3D" de geçiyorsa sayılır.
StereoSource? layoutFromFileName(String name) {
  final tags = name
      .toLowerCase()
      .split(RegExp(r'[^a-z0-9]+'))
      .where((tag) => tag.isNotEmpty)
      .toList();
  final words = ' ${tags.join(' ')} ';
  bool has(String pattern) => RegExp(' (?:$pattern) ').hasMatch(words);

  final says3D = has('3d|3dbd|bd3d|3dbluray');
  final rightFirst = has('rl|r l|right first|sbs2r|ab2r');
  if (has('h ?sbs|half ?sbs|f ?sbs|full ?sbs|sbs2[lr]') ||
      says3D && has('sbs|side by side|sidebyside')) {
    return StereoSource(SourceLayout.sideBySide, rightEyeFirst: rightFirst);
  }
  if (has('h ?ou|half ?ou|f ?ou|full ?ou|h ?tab|half ?tab|f ?tab|full ?tab') ||
      has('half ?tb|ab2[lr]') ||
      says3D &&
          has(
            'ou|tab|tb|abl|over ?under|top ?bottom|top (?:and|n) bottom|'
            'above ?below',
          )) {
    return StereoSource(SourceLayout.topBottom, rightEyeFirst: rightFirst);
  }
  return null;
}
