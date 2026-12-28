# Contributing

Issues and pull requests are welcome. Before opening a pull request, run:

```sh
dart format lib test integration_test hook
flutter analyze
flutter test
```

## How the code works

### 2D to 3D

1. `media_kit` (libmpv) decodes the video, and `StereoPipeline` captures every frame on the GPU.
2. The frame is scaled down to 160 pixels. `HeuristicDepthEstimator` estimates its depth in a separate isolate.
3. `depth_refine.frag` enlarges the depth and fits it to the object edges in the video.
4. `stereo.frag` shifts the picture for each eye and draws it in the selected layout.

The picture is delayed by 50 ms so that every frame is drawn with its own depth, and audio is delayed by the same amount. To add another depth method, such as an AI model, implement `DepthSource`.

### 3D files

`SourceDetector` checks the file name (`file_name_layout.dart`), then the 3D tag mpv reads, then the picture itself (`LayoutClassifier`). No depth is estimated; `stereo.frag` reads both eyes from the file.

FFmpeg can't decode the second eye of Blu-ray 3D (MVC), so the C code in `native/` does it:

1. `demux_matroska.c` and `demux_transport_stream.c` read the packets of both eyes.
2. [edge264-mvc](https://github.com/jens-duttke/edge264-mvc) decodes them together.
3. `mvc_stream.c` stacks the two eyes and serves them to mpv at an `mvc3d://` address, as a virtual Matroska file of uncompressed H.264 (I_PCM). All frames have the same size, so seeking only decodes the frames it needs.

mpv takes audio and subtitles from the original file and the picture from the virtual one. `hook/build.dart` builds the C code with the app. MSVC can't build the decoder, so Windows goes without it.

### Active shutter

`EyeClock` decides which eye to show. It counts screen refreshes rather than drawn frames, so a skipped frame never swaps the eyes. `Emitter` sends text commands to the emitter over a USB serial port, which `native/src/serial_port.c` opens.

Open3DOLED is licensed under CC BY-NC-SA. Please don't copy its code or firmware into this project.

### macOS sandbox

App Sandbox is off, because the app reopens recent files and looks for subtitles next to the video. A Mac App Store release would need the sandbox and security-scoped bookmarks.

## Tests

| Command | What it checks |
| --- | --- |
| `flutter test` | Logic, without a video or GPU |
| `flutter test integration_test/smoke_test.dart -d <device> --dart-define=VIDEO=/path/to/video.mp4` | The app opens a video and draws it in 3D |
| `flutter test integration_test/stereo_playback_test.dart -d macos --dart-define=VIDEO=/path/to/video.mp4` | Eye separation, smoothness and memory use on a real GPU |
| `native/test/check.sh` | Builds an MVC film with ffmpeg and compares both decoded eyes with the source, byte by byte |

The integration tests also accept these `--dart-define` values:

- `OUTPUT=/folder` saves screenshots.
- `MVC=/path/to/film.mkv` and `SBS=/path/to/film.mkv` test existing 3D files.
- `EMITTER=/dev/cu.usbmodem...` tests a connected emitter.

The **Smoke test** workflow runs the smoke test on GitHub for every platform except macOS, because GitHub's virtual Macs lack the accelerated OpenGL that media_kit needs. Run it on a real Mac before a release.

## Images

- `tool/make_icons.py` builds the app icons from `threedify-logo.png`.
- `tool/make_walkthrough.sh /path/to/video.mp4` records the README images from the app itself.

## Releasing

1. Raise the version in `pubspec.yaml` and write the notes in `docs/releases/vX.Y.Z.md`.
2. Run `git tag vX.Y.Z && git push origin main vX.Y.Z`.

The **Release** workflow builds all packages and publishes them. It signs the Android packages with the `ANDROID_KEYSTORE_BASE64` and `ANDROID_KEYSTORE_PASSWORD` secrets. Local builds use the key named in `android/key.properties`, or the debug key if that file is missing.
