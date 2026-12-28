import 'dart:typed_data';

/// Piksel başına tek baytlık derinlik haritası: 0 en uzak, 255 en yakın.
class DepthMap {
  const DepthMap({
    required this.values,
    required this.width,
    required this.height,
    required this.sceneCut,
  });

  final Uint8List values;
  final int width;
  final int height;
  final bool sceneCut;
}

/// Tek bir 2D kareden derinlik üreten her yöntem bu arayüzü uygular.
///
/// Kareler gösterim sırasıyla gelir; uygulayan sınıf zamansal durum tutabilir.
abstract interface class DepthSource {
  /// [rgba] satır boşluğu olmayan RGBA8888 verisidir. [elapsed] bir önceki
  /// kareden bu yana geçen süredir.
  Future<DepthMap> estimate(
    Uint8List rgba,
    int width,
    int height,
    Duration elapsed,
  );

  void dispose();
}
