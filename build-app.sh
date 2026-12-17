#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")" && pwd)"
scratch_dir="${SWIFT_BUILD_DIR:-$project_dir/.build}"
app_dir="${1:-$project_dir/dist/Chess Board Warning.app}"
case "$app_dir" in
    *.app) ;;
    *) echo 'The output path must end in .app.' >&2; exit 2 ;;
esac

build_args=(--package-path "$project_dir" --scratch-path "$scratch_dir" -c release)
xcrun swift build "${build_args[@]}" --product ChessBoardMenu
bin_dir="$(xcrun swift build "${build_args[@]}" --show-bin-path)"
engine_dir="$scratch_dir/stockfish-runtime"
expected_engine_sha256="8eed61129d1493c5d1f2fd9323f0c54c47ac49319911fbde18c6b9c87e8b13c5"
actual_engine_sha256=""
if [ -x "$engine_dir/stockfish" ]; then
    actual_engine_sha256="$(/usr/bin/shasum -a 256 "$engine_dir/stockfish" | /usr/bin/awk '{print $1}')"
fi
if [ "$actual_engine_sha256" != "$expected_engine_sha256" ] ||
    [ ! -f "$engine_dir/Copying.txt" ] ||
    [ ! -f "$engine_dir/AUTHORS" ] ||
    [ ! -f "$engine_dir/LICENSE-AND-SOURCE.md" ]; then
    "$project_dir/App/Stockfish/install-stockfish.sh" "$engine_dir"
fi
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources/Stockfish"
vision_bundle="$bin_dir/ChessBoardMenu_BoardVision.bundle"
if [ ! -d "$vision_bundle" ]; then
    echo 'The build is missing its chess piece templates.' >&2
    exit 1
fi
/usr/bin/ditto "$vision_bundle" "$app_dir/Contents/Resources/$(basename "$vision_bundle")"
install -m 755 "$bin_dir/ChessBoardMenu" "$app_dir/Contents/MacOS/ChessBoardMenu"
install -m 644 "$project_dir/App/Info.plist" "$app_dir/Contents/Info.plist"
if [ -f "$app_dir/Contents/Resources/AppIcon.icns" ]; then
    /bin/unlink "$app_dir/Contents/Resources/AppIcon.icns"
fi
icon_info="$scratch_dir/BoardWarning-icon-info.plist"
xcrun actool "$project_dir/App/BoardWarning.icon" \
    --compile "$app_dir/Contents/Resources" \
    --app-icon BoardWarning \
    --platform macosx \
    --minimum-deployment-target 14.0 \
    --target-device mac \
    --output-partial-info-plist "$icon_info" \
    --development-region en \
    --enable-on-demand-resources NO
bundle_info="$app_dir/Contents/Info.plist"
for icon_key in CFBundleIconFile CFBundleIconName; do
    icon_value="$(/usr/libexec/PlistBuddy -c "Print :$icon_key" "$icon_info")"
    /usr/libexec/PlistBuddy -c "Set :$icon_key $icon_value" "$bundle_info" \
        || /usr/libexec/PlistBuddy -c "Add :$icon_key string $icon_value" "$bundle_info"
done
install -m 755 "$engine_dir/stockfish" "$app_dir/Contents/Resources/Stockfish/stockfish"
install -m 644 "$engine_dir/Copying.txt" "$app_dir/Contents/Resources/Stockfish/Copying.txt"
install -m 644 "$engine_dir/AUTHORS" "$app_dir/Contents/Resources/Stockfish/AUTHORS"
install -m 644 "$project_dir/App/Stockfish/LICENSE-AND-SOURCE.md" "$app_dir/Contents/Resources/Stockfish/LICENSE-AND-SOURCE.md"
# Stockfish stays an independently launched UCI program, with its own code signature.
/usr/bin/codesign --force --sign - --identifier local.chessboardmenu.stockfish \
    "$app_dir/Contents/Resources/Stockfish/stockfish"
# Finder can attach metadata to an existing app in an iCloud Documents folder.
if /usr/bin/xattr -p com.apple.FinderInfo "$app_dir" >/dev/null 2>&1; then
    /usr/bin/xattr -d com.apple.FinderInfo "$app_dir"
fi
/usr/bin/codesign --force --sign "${CODE_SIGN_IDENTITY:--}" --timestamp=none \
    --identifier local.chessboardmenu.app "$app_dir"
/usr/bin/codesign --verify --deep --strict "$app_dir"
echo "$app_dir"
