#!/bin/sh
set -eu
cd "$(dirname "$0")"
workdir=$(mktemp -d "${TMPDIR:-/tmp}/capture-ocr-build.XXXXXX")
trap 'rm -rf "$workdir"' EXIT
name=$(plutil -extract CFBundleDisplayName raw Info.plist)
app="$workdir/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/Info.plist"
mkdir -p build/module-cache
swiftc -module-cache-path build/module-cache -O main.swift CaptureSelection.swift MenuIcon.swift Editor.swift Shortcuts.swift FloatingBar.swift English.swift -o "$app/Contents/MacOS/CaptureOCR"
cp AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$app"
ditto -c -k --keepParent "$app" "build/$name.zip"
printf '生成完成：%s\n' "build/$name.zip"
