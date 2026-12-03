#!/usr/bin/env bash
# Unit tests: no app, no window, no socket. Fast enough to run on every change.
#   web:   node --test over tests/unit/web (Resources/web's DOM-free helpers)
#   swift: tests/unit/swift compiled with the Shared sources, Git.swift and Format.swift
set -euo pipefail
cd "$(dirname "$0")/.."

NODE=${NODE:-$(command -v node || echo /opt/homebrew/bin/node)}
[[ -x "$NODE" ]] || { echo "node not found (set NODE=/path/to/node)"; exit 1; }

echo "== web"
"$NODE" --test tests/unit/web/*.test.js

echo "== swift"
mkdir -p build
xcrun swiftc -swift-version 5 -o build/unit-swift \
  tests/unit/swift/main.swift Sources/Shared/*.swift Sources/App/Git.swift Sources/CLI/Format.swift -lsqlite3
build/unit-swift
