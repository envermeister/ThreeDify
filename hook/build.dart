import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

/// Builds the C code together with the app.
void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;
    await _buildMvc(input, output);
    await _buildSerial(input, output);
  });
}

/// The Blu-ray 3D (MVC) layer.
///
/// The decoder uses GCC/Clang vector extensions, so MSVC can't build it. It is
/// skipped on Windows and on 32-bit devices, where `MvcLibrary.isSupported` is
/// false.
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
      // Android only has aligned_alloc since API 28; free() works with both.
      if (code.targetOS == OS.android) ...[
        '-D_GNU_SOURCE',
        '-include',
        'malloc.h',
        '-Daligned_alloc=memalign',
      ],
    ],
    libraries: [
      if (code.targetOS == OS.linux || code.targetOS == OS.android) 'm',
    ],
  );
  await builder.run(input: input, output: output);
  // This file includes the others with #include; watch them for changes too.
  output.dependencies.addAll([
    for (final name in [
      'native/src/demux.h',
      'native/src/mvc_stream.h',
      'native/third_party/edge264mvc/edge264mvc.h',
    ])
      input.packageRoot.resolve(name),
  ]);
}

/// The USB connection to the active shutter emitter; desktop only.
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
