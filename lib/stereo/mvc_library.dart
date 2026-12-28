import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
// libmpv'nin hangi adla yüklendiğini yalnızca bu sınıf biliyor.
// ignore: implementation_imports
import 'package:media_kit/src/player/native/core/native_library.dart';

/// `native/src/mvc_stream.h` içindeki `MvcInfo`.
final class _MvcInfo extends Struct {
  @Int32()
  external int hasMvc;
  @Int32()
  external int stereoMode;
  @Double()
  external double fps;
  @Double()
  external double duration;
}

typedef _OpenStream = Int Function(Pointer<Void>, Pointer<Char>, Pointer<Void>);

@Native<Int32 Function(Pointer<Utf8>, Pointer<_MvcInfo>)>(symbol: 'mvc_probe')
external int _mvcProbe(Pointer<Utf8> path, Pointer<_MvcInfo> info);

@Native<_OpenStream>(symbol: 'mvc_stream_open')
external int _mvcStreamOpen(
  Pointer<Void> userData,
  Pointer<Char> uri,
  Pointer<Void> callbacks,
);

/// İki gözü de içeren bir Blu-ray 3D videosu.
typedef MvcVideo = ({String path, bool rightEyeFirst});

/// Blu-ray 3D dosyalarındaki ikinci gözü çözen yerel kitaplık.
abstract final class MvcLibrary {
  static const _protocol = 'mvc3d';
  static const _extensions = {
    'mkv', 'mk3d', 'ssif', 'm2ts', 'mts', 'm2t', 'ts', //
  };

  /// Matroska StereoMode: iki göz tek blokta, sağ göz önce.
  static const _rightEyeFirstMode = 14;

  static final bool isSupported =
      !Platform.isWindows &&
      const {
        Abi.macosArm64, Abi.macosX64, Abi.iosArm64, Abi.iosX64, //
        Abi.androidArm64, Abi.androidX64, Abi.linuxArm64, Abi.linuxX64,
      }.contains(Abi.current());

  /// [path] MVC içeriyorsa iki gözün okunacağı dosyayı, içermiyorsa `null` döner.
  static Future<MvcVideo?> probe(String path) async {
    final extension = path.split('.').last.toLowerCase();
    if (!isSupported || !_extensions.contains(extension)) return null;
    try {
      return await Isolate.run(() {
        for (final candidate in [path, ?_interleavedSibling(path)]) {
          final found = _probe(candidate);
          if (found != null) return found;
        }
        return null;
      });
    } on Object catch (error) {
      debugPrint('MVC check failed: $error');
      return null;
    }
  }

  /// Blu-ray klasöründe `STREAM/00001.m2ts` yalnızca sol gözü taşır; ikisi
  /// birlikte `STREAM/SSIF/00001.ssif` içindedir.
  static String? _interleavedSibling(String path) {
    final file = File(path);
    final name = file.uri.pathSegments.last;
    if (!name.toLowerCase().endsWith('.m2ts')) return null;
    final base = name.substring(0, name.length - '.m2ts'.length);
    final directory = '${file.parent.path}${Platform.pathSeparator}SSIF';
    for (final extension in ['ssif', 'SSIF']) {
      final sibling = File(
        '$directory${Platform.pathSeparator}$base.$extension',
      );
      if (sibling.existsSync()) return sibling.path;
    }
    return null;
  }

  static MvcVideo? _probe(String path) => using((arena) {
    final info = arena<_MvcInfo>();
    final readable = _mvcProbe(path.toNativeUtf8(allocator: arena), info) != 0;
    return readable && info.ref.hasMvc != 0
        ? (path: path, rightEyeFirst: info.ref.stereoMode == _rightEyeFirstMode)
        : null;
  });

  /// [path] için iki gözü üst üste veren adres. Önce [register] çağrılmalıdır.
  static String streamUri(String path) => '$_protocol://$path';

  /// `mvc3d://` adreslerini bu mpv örneğine tanıtır.
  static Future<bool> register(NativePlayer player) async {
    final addStream = DynamicLibrary.open(NativeLibrary.path)
        .lookupFunction<
          Int Function(
            Pointer<Void>,
            Pointer<Utf8>,
            Pointer<Void>,
            Pointer<NativeFunction<_OpenStream>>,
          ),
          int Function(
            Pointer<Void>,
            Pointer<Utf8>,
            Pointer<Void>,
            Pointer<NativeFunction<_OpenStream>>,
          )
        >('mpv_stream_cb_add_ro');
    final handle = Pointer<Void>.fromAddress(await player.handle);
    return using(
      (arena) =>
          addStream(
            handle,
            _protocol.toNativeUtf8(allocator: arena),
            nullptr,
            Native.addressOf<NativeFunction<_OpenStream>>(_mvcStreamOpen),
          ) >=
          0,
    );
  }
}
