# Third-party notices

ThreeDify itself is under the [MIT license](LICENSE). It uses the following work by others.

## Included in this repository

| Component | License | Where |
| --- | --- | --- |
| [edge264-mvc](https://github.com/jens-duttke/edge264-mvc), based on [edge264](https://github.com/tvlabs/edge264) | BSD 3-Clause | [`native/third_party/edge264mvc`](native/third_party/edge264mvc) |
| *Big Buck Bunny* frames, © 2008 Blender Foundation, [peach.blender.org](https://peach.blender.org) | [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/) | [`docs/images`](docs/images) |

## Included in the packages

| Component | License | Source |
| --- | --- | --- |
| [Flutter](https://flutter.dev) | BSD 3-Clause | [flutter/flutter](https://github.com/flutter/flutter) |
| [media_kit](https://github.com/media-kit/media-kit) | MIT | [media-kit/media-kit](https://github.com/media-kit/media-kit) |
| [mpv](https://mpv.io) (libmpv) and [FFmpeg](https://ffmpeg.org) | LGPL 2.1 or later, version 3 on Windows | Windows: [libmpv-win32-video-build](https://github.com/media-kit/libmpv-win32-video-build), macOS and iOS: [libmpv-darwin-build](https://github.com/media-kit/libmpv-darwin-build), Android: [libmpv-android-video-build](https://github.com/media-kit/libmpv-android-video-build) |
| [ANGLE](https://chromium.googlesource.com/angle/angle) (Windows) | BSD 3-Clause | [flutter-windows-ANGLE-OpenGL-ES](https://github.com/alexmercerind/flutter-windows-ANGLE-OpenGL-ES) |
| [mimalloc](https://github.com/microsoft/mimalloc) (Linux) | MIT | [microsoft/mimalloc](https://github.com/microsoft/mimalloc) |

libmpv and FFmpeg are separate shared libraries, so you can replace them with your own builds. The Linux packages use the libmpv installed on your system.

The remaining Dart packages are listed in [`pubspec.yaml`](pubspec.yaml).

## Not included

ThreeDify can talk to an [Open3DOLED](https://github.com/open3doled/open-3d-oled) emitter. That project is licensed under CC BY-NC-SA 4.0. No code or firmware from it is included here; only its serial commands and the position of its screen marks were reimplemented. ThreeDify is not affiliated with it.
