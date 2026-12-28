#!/bin/bash
# Builds the .tar.gz and .deb from the output of `flutter build linux --release`.
#   packaging/linux/package.sh <output folder>
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$1
mkdir -p "$out"
bundle=build/linux/x64/release/bundle
id=com.enveran.threedify
version=$(sed -n 's/^version: \([^+]*\).*/\1/p' pubspec.yaml)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir "$work/threedify"
cp -R "$bundle/." LICENSE THIRD_PARTY_NOTICES.md "$work/threedify/"
tar -C "$work" -czf "$out/threedify-linux-x64.tar.gz" threedify

root=$work/deb
install -d "$root/DEBIAN" "$root/usr/bin" "$root/usr/lib" "$root/usr/share/doc/threedify"
cp -R "$bundle" "$root/usr/lib/threedify"
ln -s ../lib/threedify/threedify "$root/usr/bin/threedify"
install -Dm644 "packaging/linux/$id.desktop" "$root/usr/share/applications/$id.desktop"
install -Dm644 macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_512.png \
  "$root/usr/share/icons/hicolor/512x512/apps/$id.png"
install -m644 LICENSE "$root/usr/share/doc/threedify/copyright"
install -m644 THIRD_PARTY_NOTICES.md "$root/usr/share/doc/threedify/"
# Flutter opens libEGL and libGLESv2 at run time, so ldd doesn't list them.
cat > "$root/DEBIAN/control" <<EOF
Package: threedify
Version: $version
Architecture: amd64
Maintainer: Enver Anil Karakoc <info@mrkzytsz.xyz>
Installed-Size: $(du -sk "$root/usr" | cut -f1)
Depends: libgtk-3-0t64 | libgtk-3-0, libmpv2, libepoxy0, libegl1, libgles2, libstdc++6
Section: video
Priority: optional
Homepage: https://github.com/envermeister/ThreeDify
Description: Video player that turns 2D videos into 3D as they play
 Plays files and streams on 3D TVs, monitors and projectors, estimates depth
 live, and plays side-by-side, top-and-bottom and Blu-ray 3D movies.
EOF
dpkg-deb --root-owner-group --build "$root" "$out/threedify-linux-amd64.deb"
