#!/bin/sh
set -eu
src=$(cd "$(dirname "$0")" && pwd)
out=${1:?Supply an output directory}
dest="$out/SAT Agent Computer.app"
mkdir -p "$dest/Contents/MacOS"
scratch=$(mktemp -d)
trap 'rm -f "$scratch/arm64" "$scratch/x86_64"; rmdir "$scratch"' EXIT
for arch in arm64 x86_64; do
  xcrun swiftc -parse-as-library -O -target "$arch-apple-macos14.0" "$src/AgentComputer.swift" "$src/StableControls.swift" "$src/ReviewedWindow.swift" -o "$scratch/$arch"
done
xcrun lipo -create "$scratch/arm64" "$scratch/x86_64" -output "$dest/Contents/MacOS/SATComputer"
cp "$src/Info.plist" "$dest/Contents/Info.plist"
codesign --force --sign "${SAT_SIGN_IDENTITY:--}" "$dest"
