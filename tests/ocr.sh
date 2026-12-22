#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p build/ocr build/module-cache
sed '/^app.run()/d' main.swift > build/ocr/main.swift
cat tests/ocr.swift >> build/ocr/main.swift
swiftc -module-cache-path build/module-cache build/ocr/main.swift CaptureSelection.swift MenuIcon.swift Editor.swift Shortcuts.swift FloatingBar.swift English.swift -o build/ocr/test
build/ocr/test "$@"
