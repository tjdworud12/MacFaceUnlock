#!/usr/bin/env bash
set -euo pipefail

# MacFaceUnlock 로컬 빌드 + 최소 .app 번들 포장 + self-signed 서명 스크립트
# 사용법:
#   ./scripts/build_and_sign.sh                  # ad-hoc(-) 서명
#   SIGN_IDENTITY="MacFaceUnlock Local" ./scripts/build_and_sign.sh

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="MacFaceUnlock"
VERSION="${VERSION:-0.5.0}"
DIST_DIR="$PROJECT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

cd "$PROJECT_DIR"

echo "[1/4] swift build -c release"
swift build -c release

BIN_PATH="$PROJECT_DIR/.build/release/$APP_NAME"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "오류: 빌드 산출물을 찾을 수 없습니다: $BIN_PATH" >&2
  exit 1
fi

echo "[2/4] 최소 .app 번들 생성 (TCC 카메라 권한용 Info.plist 포함, v${VERSION})"
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"
if [[ -f "$PROJECT_DIR/Resources/MacFaceUnlock.icns" ]]; then
  cp "$PROJECT_DIR/Resources/MacFaceUnlock.icns" "$RESOURCES_DIR/MacFaceUnlock.icns"
fi

cat > "$CONTENTS_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>MacFaceUnlock</string>
  <key>CFBundleIconFile</key>
  <string>MacFaceUnlock.icns</string>
  <key>CFBundleIdentifier</key>
  <string>com.macfaceunlock.local</string>
  <key>CFBundleName</key>
  <string>MacFaceUnlock</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${VERSION}</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSCameraUsageDescription</key>
  <string>로컬 얼굴 특징 검증 및 스푸핑 1차 완화(고개 회전 확인)를 위해 전면 카메라를 사용합니다. 영상은 저장되거나 외부로 전송되지 않습니다.</string>
  <key>NSLocalNetworkUsageDescription</key>
  <string>신뢰 네트워크 가드 동작 시 현재 연결된 기본 게이트웨이 식별자를 확인하기 위해 로컬 네트워크 정보를 조회합니다. 원본 IP·MAC 주소는 저장하거나 외부로 전송하지 않습니다.</string>
</dict>
</plist>
PLIST

echo "[3/4] 코드 서명 (identity: $SIGN_IDENTITY)"
if [[ "$SIGN_IDENTITY" == "-" ]]; then
  codesign --force --deep --sign - "$APP_BUNDLE"
else
  codesign --force --deep --options runtime --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
fi

echo "[4/4] 서명 검증"
codesign --verify --verbose=2 "$APP_BUNDLE"

echo ""
echo "✓ 완료: $APP_BUNDLE/Contents/MacOS/$APP_NAME"
echo "  상태 확인: \"$APP_BUNDLE/Contents/MacOS/$APP_NAME\" status"
