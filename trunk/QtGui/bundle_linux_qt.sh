#!/bin/bash
# Adds the Qt libraries and plugins to a Linux distribution archive built by "make qt_gui_dist",
# so that it runs without Qt installed. Usage: bundle_linux_qt.sh <archive.tgz> <Qt dir, e.g. .../6.9.3/gcc_64>
# Needs patchelf (pip install patchelf).
set -e
TGZ="$(realpath "$1")"; QT="$(realpath "$2")"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
tar -C "$WORK" -xzf "$TGZ"
TOP="$WORK/$(ls "$WORK" | head -1)"
mkdir -p "$TOP/lib" "$TOP/plugins"
for d in platforms xcbglintegrations imageformats iconengines platforminputcontexts platformthemes; do
    mkdir -p "$TOP/plugins/$d"
done
cp "$QT"/plugins/platforms/libqxcb.so "$TOP/plugins/platforms/"
cp "$QT"/plugins/xcbglintegrations/*.so "$TOP/plugins/xcbglintegrations/"
cp "$QT"/plugins/imageformats/*.so "$TOP/plugins/imageformats/"
cp "$QT"/plugins/iconengines/*.so "$TOP/plugins/iconengines/"
cp "$QT"/plugins/platforminputcontexts/*.so "$TOP/plugins/platforminputcontexts/"
cp "$QT"/plugins/platformthemes/libqxdgdesktopportal.so "$TOP/plugins/platformthemes/"
# Every Qt library the programs and plugins need, followed until nothing new appears
BINS=$(find "$TOP" -maxdepth 1 -type f -perm -u+x -exec sh -c 'file -b "$1" | grep -q ELF' _ {} \; -print)
while :; do
    n=$(ls "$TOP/lib" | wc -l)
    for f in $BINS $(find "$TOP/plugins" "$TOP/lib" -name "*.so*"); do
        LD_LIBRARY_PATH="$QT/lib" ldd "$f" | awk -v q="$QT/lib/" 'index($3, q)==1 {print $3}' | while read l; do
            cp -n "$l" "$TOP/lib/"
        done
    done
    [ "$(ls "$TOP/lib" | wc -l)" = "$n" ] && break
done
for f in $BINS; do patchelf --set-rpath '$ORIGIN/lib' "$f"; done
for f in "$TOP"/lib/*.so*; do patchelf --set-rpath '$ORIGIN' "$f"; done
for f in $(find "$TOP/plugins" -name "*.so"); do patchelf --set-rpath '$ORIGIN/../../lib' "$f"; done
printf '[Paths]\nPrefix = .\nPlugins = plugins\n' > "$TOP/qt.conf"
tar -C "$WORK" -czf "$TGZ" "$(basename "$TOP")"
echo "Bundled: $(ls "$TOP/lib" | wc -l) libraries"
