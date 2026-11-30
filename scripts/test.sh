#!/bin/bash
# Builds and runs the logic tests (session timing, ownership checks, status mapping).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
xcrun swiftc -swift-version 5 -target arm64-apple-macos14.2 \
  "$ROOT"/Sources/Core/*.swift "$ROOT/Tests/main.swift" -o "$WORK/tests"
"$WORK/tests"
