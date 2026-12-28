<p align="center">
  <img src="threedify-logo.png" alt="ThreeDify logo" width="150">
</p>

<h1 align="center">ThreeDify</h1>

<p align="center">
  <strong>Watch any 2D video in 3D, live. Play your 3D movies as they are.</strong>
</p>

<p align="center">
  <a href="https://github.com/envermeister/ThreeDify/releases/latest"><img src="https://img.shields.io/github/v/release/envermeister/ThreeDify?label=release&color=45D3CB" alt="Latest release"></a>
  <a href="https://github.com/envermeister/ThreeDify/actions/workflows/check.yml"><img src="https://github.com/envermeister/ThreeDify/actions/workflows/check.yml/badge.svg" alt="Checks"></a>
  <img src="https://img.shields.io/badge/platforms-macOS%20%C2%B7%20Windows%20%C2%B7%20Linux%20%C2%B7%20Android%20%C2%B7%20iOS-FF6B5E" alt="Platforms: macOS, Windows, Linux, Android, iOS">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT license"></a>
</p>

<p align="center">
  <a href="#download">Download</a> · <a href="#which-layout-do-i-need">Set up your screen</a> · <a href="#how-it-works">How it works</a> · <a href="README.tr.md">Türkçe</a>
</p>

<p align="center">
  <img src="docs/images/walkthrough.gif" alt="Walkthrough: a 2D video is opened, turned into 3D, its depth is adjusted, the depth map is shown, and the test card is used to check the glasses" width="800">
</p>

ThreeDify is a video player for 3D TVs, monitors and projectors. It estimates the depth of every scene while the video plays and draws a separate picture for each eye. There is nothing to convert beforehand, and no video leaves your device.

<p align="center">
  <img src="docs/images/conversion.jpg" alt="The same frame as 2D video, as an estimated depth map, and as red-cyan 3D">
  <br>
  <em>The 2D frame, the depth ThreeDify estimates for it, and the 3D result (red-cyan).</em>
</p>

## Features

- **2D to 3D while you watch.** Files and network streams, with adjustable strength and pop-out.
- **Real 3D movies.** Side by side, top and bottom, Blu-ray 3D (MVC), HDMI frame packing and row interleaved, detected automatically.
- **Any 3D screen.** Row interleaved for passive screens, side by side or top and bottom for 3D TVs and projectors, red-cyan for everything else.
- **Active shutter glasses.** Drives an [Open3DOLED](https://github.com/open3doled/open-3d-oled) emitter over USB on fast 120 Hz screens.
- **A test card** that shows whether each eye gets the right picture.
- **A proper player.** Subtitles, audio tracks, resume, keyboard shortcuts.

## Download

| Platform | Package | Notes |
| --- | --- | --- |
| **Windows** 10+ | [Installer](https://github.com/envermeister/ThreeDify/releases/latest/download/threedify-windows-x64-setup.exe) · [Portable zip](https://github.com/envermeister/ThreeDify/releases/latest/download/threedify-windows-x64.zip) | If SmartScreen appears, choose **More info → Run anyway** |
| **macOS** | [DMG](https://github.com/envermeister/ThreeDify/releases/latest/download/threedify-macos-universal.dmg) | Apple silicon and Intel. On first launch, allow it in **System Settings → Privacy & Security → Open Anyway** |
| **Linux** x64 | [.deb](https://github.com/envermeister/ThreeDify/releases/latest/download/threedify-linux-amd64.deb) · [tar.gz](https://github.com/envermeister/ThreeDify/releases/latest/download/threedify-linux-x64.tar.gz) | Ubuntu 24.04, Debian 13 or newer. The tar.gz needs `libmpv2` |
| **Android** | [Universal APK](https://github.com/envermeister/ThreeDify/releases/latest/download/threedify-android-universal.apk) | Smaller builds per processor are on the [release page](https://github.com/envermeister/ThreeDify/releases/latest) |
| **iPhone, iPad** | [Unsigned IPA](https://github.com/envermeister/ThreeDify/releases/latest/download/threedify-ios-unsigned.ipa) | Sign it with your own Apple ID using AltStore or Sideloadly |

The packages aren't signed with a paid certificate, which is why Windows and macOS ask before the first launch.

## Which layout do I need?

Open **Set up and test 3D screen**, pick a layout and close one eye at a time. Your left eye should see only LEFT and your right eye only RIGHT.

| You have | Layout | On the TV or monitor |
| --- | --- | --- |
| A computer and a passive (polarized) 3D screen | Row interleaved | 3D mode off, native resolution, Just Scan / 1:1, input type PC |
| A computer and any 3D TV or projector | Top and bottom, or side by side | The same mode in its 3D menu, with its own glasses |
| An iPhone or Android phone sent to a 3D TV | Side by side | Side by Side in its 3D menu |
| An iPad sent to a 3D TV | Top and bottom | Top & Bottom in its 3D menu |
| A fast 120 Hz screen and an Open3DOLED emitter | Active shutter | See [below](#active-shutter-glasses) |
| No 3D screen | Anaglyph | Red-cyan glasses |

Polarized glasses only work on screens with a passive 3D panel.

## 3D files

| Content | How it is recognised |
| --- | --- |
| Side by side or top and bottom, half or full | File name, the file's 3D tag, or by comparing the two halves of the picture |
| Blu-ray 3D (MVC): `.mkv`, `.mk3d`, `.ssif`, `.m2ts` | The second eye's stream in the file |
| HDMI frame packing (1920×2205, 1280×1470) | Frame size |
| Row interleaved | The file's 3D tag, otherwise choose it by hand |

If the guess is wrong, choose the right one under **Source video** in the 3D panel. ThreeDify remembers it for that video. To open a Blu-ray 3D folder, pick `BDMV/STREAM/SSIF/00001.ssif`.

**Not supported:** encrypted discs, ISO files (mount them first), MVC over the network, MVC on Windows, and Apple spatial video (MV-HEVC). MVC and spatial videos that can't be decoded play as 2D and are converted.

## Active shutter glasses

The screen shows the left and right eye in turn, and the glasses darken the other eye. You need:

1. A screen that runs at 100 Hz or more **and** changes its pixels completely within one refresh. The built-in **Screen speed test** shows whether yours does. MacBook Pro mini-LED screens are far too slow.
2. An Open3DOLED emitter with firmware 21 or later.
3. Glasses the emitter supports: Panasonic, Sony, Sharp, Samsung (2007), NVIDIA 3D Vision, XpanD or DLP-Link.

Plug the emitter in over USB and ThreeDify finds and configures it. It can follow the marks in the corner of the screen with its sensor, or get its timing straight from USB.

> **Warning:** this mode and the speed test flash rapidly. Don't use them if flashing lights affect you.

## Keyboard

| Key | Action | Key | Action |
| --- | --- | --- | --- |
| `Space` | Play or pause | `M` | Next screen layout |
| `←` `→` | Skip 10 seconds | `-` `+` | 3D strength |
| `↑` `↓` | Volume | `S` | Swap left and right eyes |
| `F` | Full screen | `D` | Show the depth map |
| `Esc` | Close, exit full screen, go back | | |

## How it works

```mermaid
flowchart LR
  A[Video<br>libmpv] --> B[Frame<br>on the GPU]
  B --> C[160 px copy]
  C --> D[Depth estimate<br>separate isolate]
  D --> E[Refine to<br>object edges]
  B --> F[Shift pixels<br>for each eye]
  E --> F
  F --> G[Your screen's<br>layout]
```

Depth comes from classic visual cues: the ground plane, motion, sharpness, skin tones and sky. There is no neural network, so it runs on modest hardware: an M3 MacBook Pro holds 120 fps while computing 30 depth maps a second. It is an estimate, so some scenes look better than others. A different method, such as an AI model, can be added by implementing [`DepthSource`](lib/depth/depth_source.dart).

FFmpeg can't decode the second eye of Blu-ray 3D. A small C layer in [`native/`](native) reads both streams, decodes them with [edge264-mvc](https://github.com/jens-duttke/edge264-mvc) and hands them to the player.

## Build from source

You need [Flutter](https://docs.flutter.dev/get-started/install) 3.44 or later and your platform's usual Flutter toolchain. On Linux also install `libmpv-dev`.

```sh
git clone https://github.com/envermeister/ThreeDify.git
cd ThreeDify
flutter run            # add -d macos, windows, linux or a device name
flutter test
```

To try it on a real GPU, run `flutter test integration_test/smoke_test.dart -d macos --dart-define=VIDEO=/path/to/video.mp4`. The [Turkish README](README.tr.md) describes the internals and the longer tests in more detail. Code comments are in Turkish.

Issues and pull requests are welcome in English or Turkish. Reports from real 3D screens and shutter glasses help the most: please include the model and the layout you used.

## License

ThreeDify is released under the [MIT license](LICENSE). The packages also contain components under their own licenses, such as libmpv and FFmpeg (LGPL) and edge264-mvc (BSD). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

The pictures on this page show *Big Buck Bunny*, © 2008 Blender Foundation, [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/), [peach.blender.org](https://peach.blender.org).
