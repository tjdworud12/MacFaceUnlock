#!/usr/bin/env bash
set -euo pipefail

# MacFaceUnlock 무료 배포용 릴리즈 패키징 스크립트 (GitHub Releases 업로드용 ZIP 생성)
# 사용법:
#   ./scripts/package_release.sh            # 기본 버전 0.2.0
#   VERSION=0.2.1 ./scripts/package_release.sh

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${VERSION:-0.5.0}"
ARCH="$(uname -m)"
DIST_DIR="$PROJECT_DIR/dist"
APP_BUNDLE="$DIST_DIR/MacFaceUnlock.app"
ZIP_NAME="MacFaceUnlock-${VERSION}-macOS-${ARCH}.zip"
ZIP_PATH="$DIST_DIR/$ZIP_NAME"

VERSION="$VERSION" "$PROJECT_DIR/scripts/build_and_sign.sh"

echo ""
echo "[release] ZIP 패키징 중: $ZIP_NAME"
rm -f "$ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

SHA256="$(shasum -a 256 "$ZIP_PATH" | awk '{print $1}')"
SIZE="$(du -h "$ZIP_PATH" | awk '{print $1}')"

echo "✓ 릴리즈 파일 생성 완료"
echo "  파일: $ZIP_PATH ($SIZE)"
echo "  SHA-256: $SHA256"
echo ""
echo "GitHub Releases에 위 ZIP 파일과 SHA-256 해시를 함께 업로드하세요."
