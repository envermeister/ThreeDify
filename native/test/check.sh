#!/bin/bash
# Yerel MVC katmanını uygulama olmadan sınar. ffmpeg (libx264 ile) gerekir.
#   native/test/check.sh [çalışma klasörü]     SANITIZE=address,undefined eklenebilir
set -euo pipefail
cd "$(dirname "$0")/../.."
work=${1:-$(mktemp -d)}
mkdir -p "$work"
flags=(-std=gnu11 -fwrapv -flax-vector-conversions -Wno-override-init -pthread)
[ -n "${SANITIZE:-}" ] && flags+=(-fsanitize="$SANITIZE" -fno-omit-frame-pointer)

clang -O3 -DNDEBUG -w "${flags[@]}" -c native/third_party/edge264mvc/src/edge264mvc.c -o "$work/edge.o"
clang -O2 -g -Wall -Wextra "${flags[@]}" native/test/mvc_tool.c native/src/demux*.c native/src/mvc_stream.c "$work/edge.o" -lm -o "$work/tool"

if [ ! -f "$work/film.mkv" ]; then
  # Sağ göz, sol gözün 24 piksel kaydırılmış hali; ikisi de 1080p, B kareli.
  source="testsrc2=size=1968x1080:rate=24000/1001:duration=${SECONDS_LONG:-20}"
  x264="keyint=24:min-keyint=24:scenecut=0:bframes=3:b-adapt=0:ref=4:slices=4:annexb=1:repeat-headers=1"
  for eye in "sol 0 0" "sag 24 1"; do
    read -r name shift id <<< "$eye"
    ffmpeg -v error -y -f lavfi -i "$source" -vf "crop=1920:1080:$shift:0,format=yuv420p" \
      -c:v libx264 -preset fast -b:v 12M -x264-params "$x264:sps-id=$id" "$work/$name.264"
  done
  ffmpeg -v error -y -f lavfi -i "sine=frequency=440:duration=${SECONDS_LONG:-20}" -ac 2 -ar 48000 \
    -c:a ac3 -b:a 192k "$work/ses.ac3"
  python3 tool/make_mvc_fixture.py merge "$work/sol.264" "$work/sag.264" "$work/film.264"
  "$work/tool" order "$work/film.264" > "$work/film.txt"
  python3 tool/make_mvc_fixture.py mkv "$work/film.264" "$work/film.txt" 24000/1001 "$work/film.mkv" "$work/ses.ac3"
  python3 tool/make_mvc_fixture.py ssif "$work/film.264" "$work/film.txt" 24000/1001 "$work/film.ssif"
fi

# Sanal dosya 0 örneklerini 1 yapar; beklenen değere de aynı kural uygulanır.
hash() { ffmpeg -v error -i "$1" -vf "$2format=yuv420p,lutyuv=y='max(val,1)':u='max(val,1)':v='max(val,1)'" -fps_mode passthrough -f rawvideo - | shasum -a 256 | cut -c1-16; }
status=0
for file in film.mkv film.ssif; do
  echo "== $file"
  "$work/tool" probe "$work/$file"
  "$work/tool" dump "$work/$file" "$work/virtual.mkv"
  for eye in "sol 0" "sag 1080"; do
    read -r name top <<< "$eye"
    expected=$(hash "$work/$name.264" "")
    actual=$(hash "$work/virtual.mkv" "crop=1920:1080:0:$top,")
    [ "$expected" = "$actual" ] && echo "$name göz: birebir aynı" || { echo "$name göz: FARKLI $expected $actual"; status=1; }
  done
  "$work/tool" seek "$work/$file" || status=1
done
exit $status
