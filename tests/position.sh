#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p build/position build/module-cache
sed '/^app.run()/d' main.swift > build/position/main.swift
cat tests/position.swift >> build/position/main.swift
swiftc -module-cache-path build/module-cache build/position/main.swift CaptureSelection.swift MenuIcon.swift Editor.swift Shortcuts.swift FloatingBar.swift English.swift -o build/position/test
build/position/test
