#!/bin/bash
# Renders the popover in several states (light and dark) to PNGs, for visual review.
# Usage: scripts/preview.sh <output-dir>
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:?usage: scripts/preview.sh <output-dir>}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
xcrun swiftc -swift-version 5 -target arm64-apple-macos14.2 \
  $(find "$ROOT/Sources" -name '*.swift' ! -path '*/App/*' | sort) \
  "$ROOT/Tests/Preview/main.swift" -o "$WORK/preview"
"$WORK/preview" "$OUT"
