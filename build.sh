#!/bin/sh
set -eu
cd "$(dirname "$0")"
workdir=$(mktemp -d "${TMPDIR:-/tmp}/capture-ocr-build.XXXXXX")
trap 'rm -rf "$workdir"' EXIT
name=$(plutil -extract CFBundleDisplayName raw Info.plist)
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
minimum=$(plutil -extract LSMinimumSystemVersion raw Info.plist)
app="$workdir/$name.app"
exe="$app/Contents/MacOS/CaptureOCR"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/module-cache
cp Info.plist "$app/Contents/Info.plist"
cp AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
for arch in arm64 x86_64; do
    swiftc -target "$arch-apple-macosx$minimum" -module-cache-path build/module-cache -O \
        main.swift CaptureSelection.swift MenuIcon.swift Editor.swift Shortcuts.swift FloatingBar.swift English.swift \
        -o "$workdir/$arch"
done
lipo -create "$workdir/arm64" "$workdir/x86_64" -output "$exe"
lipo "$exe" -verify_arch arm64 x86_64
case "${1:-local}" in
    local)
        codesign --force --sign - "$app"
        suffix=local
        ;;
    release)
        : "${DEVELOPER_ID:?Specify a Developer ID Application signing identity}"
        : "${NOTARY_PROFILE:?Specify a notarytool keychain profile}"
        codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" "$app"
        codesign --verify --deep --strict "$app"
        codesign -dv --verbose=4 "$app" 2>&1 | grep '^Authority=Developer ID Application:'
        ditto -c -k --keepParent "$app" "$workdir/submit.zip"
        xcrun notarytool submit "$workdir/submit.zip" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$app"
        xcrun stapler validate "$app"
        spctl -a -t exec -vv "$app"
        suffix=notarized
        ;;
    *) echo "Usage: sh build.sh [local|release]" >&2; exit 2 ;;
esac
codesign --verify --all-architectures --strict --deep "$app"
out="build/$name-$version-universal-$suffix.zip"
ditto -c -k --norsrc --keepParent "$app" "$workdir/final.zip"
ditto -x -k "$workdir/final.zip" "$workdir/unpacked"
codesign --verify --all-architectures --strict --deep "$workdir/unpacked/$name.app"
if [ "$suffix" = notarized ]; then
    xcrun stapler validate "$workdir/unpacked/$name.app"
    spctl -a -t exec -vv "$workdir/unpacked/$name.app"
fi
mv "$workdir/final.zip" "$out"
printf '生成完成：%s\n' "$out"
