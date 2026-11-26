#!/bin/bash
# Makes a Windows distribution folder self-contained: Qt plugins via windeployqt, then every DLL
# the programs and plugins need from the MSYS2 MinGW tree. Usage: bundle_windows_qt.sh <dist dir>
# Run from the MSYS2 MINGW64 shell.
set -e
DIR="$1"
for exe in "$DIR"/*.exe; do
    windeployqt6 --release --no-translations --no-system-d3d-compiler --no-opengl-sw --compiler-runtime "$exe" > /dev/null
done
while :; do
    n=$(ls "$DIR" | wc -l)
    for f in $(find "$DIR" -name "*.exe" -o -name "*.dll"); do
        # Imported DLLs, read from the PE header (ldd can hang on Windows)
        objdump -p "$f" | awk '/DLL Name:/ {print $3}' | while read l; do
            [ -f "$DIR/$l" ] || [ ! -f "/mingw64/bin/$l" ] || cp "/mingw64/bin/$l" "$DIR/"
        done
    done
    [ "$(ls "$DIR" | wc -l)" = "$n" ] && break
done
echo "Bundled: $(ls "$DIR"/*.dll | wc -l) DLLs"
