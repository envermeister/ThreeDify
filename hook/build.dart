import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

/// C kodunu uygulamayla birlikte derler.
void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;
    await _buildMvc(input, output);
    await _buildSerial(input, output);
  });
}

/// Blu-ray 3D (MVC) katmanı.
///
/// Çözücü GCC/Clang vektör uzantıları kullandığı için MSVC ile derlenemez;
/// Windows'ta ve 32 bit cihazlarda atlanır, `MvcLibrary.isSupported` false olur.
Future<void> _buildMvc(BuildInput input, BuildOutputBuilder output) async {
  final code = input.config.code;
  final supported =
      code.targetOS != OS.windows &&
      (code.targetArchitecture == Architecture.arm64 ||
          code.targetArchitecture == Architecture.x64);
  if (!supported) return;

  final builder = CBuilder.library(
    name: 'threedify_mvc',
    assetName: 'stereo/mvc_library.dart',
    sources: [
      'native/src/demux.c',
      'native/src/demux_matroska.c',
      'native/src/demux_transport_stream.c',
      'native/src/mvc_stream.c',
      'native/third_party/edge264mvc/src/edge264mvc.c',
    ],
    std: 'gnu11',
    optimizationLevel: OptimizationLevel.o3,
    defines: {'NDEBUG': null},
    flags: [
      '-fwrapv',
      '-flax-vector-conversions',
      '-fvisibility=hidden',
      '-w',
      if (code.targetArchitecture == Architecture.x64) '-march=x86-64-v2',
      if (code.targetOS == OS.linux) '-pthread',
    ],
    libraries: [
      if (code.targetOS == OS.linux || code.targetOS == OS.android) 'm',
    ],
  );
  await builder.run(input: input, output: output);
  // Bu dosya diğerlerini #include ile içerir; değişiklikleri de izlenmeli.
  output.dependencies.addAll([
    for (final name in [
      'native/src/demux.h',
      'native/src/mvc_stream.h',
      'native/third_party/edge264mvc/edge264mvc.h',
    ])
      input.packageRoot.resolve(name),
  ]);
}

/// Aktif gözlük vericisinin USB bağlantısı; yalnızca masaüstünde vardır.
Future<void> _buildSerial(BuildInput input, BuildOutputBuilder output) async {
  final os = input.config.code.targetOS;
  if (os != OS.macOS && os != OS.windows && os != OS.linux) return;

  final builder = CBuilder.library(
    name: 'threedify_serial',
    assetName: 'emitter/serial_port.dart',
    sources: ['native/src/serial_port.c'],
    std: os == OS.windows ? 'c11' : 'gnu11',
    flags: [
      if (os == OS.macOS) ...[
        '-framework',
        'IOKit',
        '-framework',
        'CoreFoundation',
      ],
    ],
    libraries: [
      if (os == OS.windows) ...['setupapi', 'advapi32'],
    ],
  );
  await builder.run(input: input, output: output);
  output.dependencies.add(
    input.packageRoot.resolve('native/src/serial_port.h'),
  );
}
