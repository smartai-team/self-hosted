#!/bin/bash
set -euo pipefail
[[ "${EFFECTIVE_PLATFORM_NAME:-}" == "-maccatalyst" ]] || exit 0
kit="$SRCROOT/DesktopKit"
bundle="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/PlugIns/DesktopKit.bundle"
mkdir -p "$bundle/Contents/MacOS"
cp "$kit/Info.plist" "$bundle/Contents/Info.plist"
slices=()
for arch in $ARCHS; do
  binary="$DERIVED_FILE_DIR/DesktopKit-$arch"
  xcrun --sdk macosx swiftc -sdk "$SDKROOT" -target "$arch-apple-macos14.0" -parse-as-library -emit-library -Xlinker -headerpad_max_install_names \
    "$SRCROOT/Smart AI Teams/Core/SATDesktopBridge.swift" "$kit/DesktopBridge.swift" "$kit/MailDraft.swift" "$kit/ToolbarNavigation.swift" "$kit/ReviewedWindow.swift" -o "$binary"
  slices+=("$binary")
done
xcrun lipo -create "${slices[@]}" -output "$bundle/Contents/MacOS/DesktopKit"
if [[ "${CODE_SIGNING_ALLOWED:-YES}" != NO ]]; then
  codesign --force --options runtime --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$bundle"
fi
