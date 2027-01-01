#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT_BIN="$PROJECT_DIR/.build/core-checks"

mkdir -p "$PROJECT_DIR/.build"
swiftc \
  "$PROJECT_DIR"/Sources/MacFaceUnlockCore/*.swift \
  "$PROJECT_DIR"/scripts/core_checks.swift \
  -o "$OUT_BIN"

"$OUT_BIN"
