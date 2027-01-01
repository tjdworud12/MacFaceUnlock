# NeoGlance (Prototype)

MacBook Neo(`A18 Pro`, `8GB RAM`, `256GB SSD`, Touch ID 미탑재)용 **로컬 얼굴 인식 잠금 해제 프로토타입**입니다.  
**Swift + Apple Frameworks**(`AVFoundation`, `Vision`, `CoreGraphics`, `AppKit`, `Security`, `CryptoKit`)만 사용하며 Python/OpenCV 상주 프로세스가 없습니다.

---

## ⚠️ 구현 전 반드시 인지해야 할 한계 (냉정한 현실 체크)

1. **Keychain `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` 제약**
   - 요청대로 가장 엄격한 접근성 속성을 사용했습니다.
   - 다만 **macOS 화면이 실제로 잠긴 상태에서는 Keychain이 `errSecInteractionNotAllowed`(-25308)를 반환**합니다. 즉, 잠금 중에는 비밀번호·AES 키 복호화가 차단되며 본 프로토타입은 이를 우회(디스크 평문 저장 등)하지 않고 **즉시 폴백 종료**합니다.
2. **macOS `LoginWindow` / Secure Input 제약**
   - FileVault 부팅 전, 공식 `LoginWindow`, `EnableSecureEventInput`이 활성화된 보안 입력 필드는 **사용자 영역 에이전트의 합성 `CGEvent` 키 입력을 OS 차원에서 차단**합니다.
   - 따라서 본 프로토타입은 **비보안 테스트 입력창 / `verify --dry-run` / 일부 화면보호기·잠금 해제 직전 컨텍스트** 검증용입니다.
3. **2D 웹캠 + Vision 랜드마크 한계**
   - Apple Vision은 Face ID / ArcFace 같은 **공개 신원 임베딩 API를 제공하지 않습니다.**
   - 본 코드는 `VNFaceLandmarks2D`에서 뽑은 **14차원 정규화 기하 비율 벡터**로 동작하는 프로토타입 휴리스틱입니다.
   - `yaw` 변화(`>= 0.10~0.14 rad`) + 연속 4프레임 일치 + 캡처 품질 필터는 **정지 사진 1차 완화** 수준일 뿐이며, 동영상/고정밀 3D 마스크에는 취약합니다. **Touch ID / FileVault의 대체 보안 수단으로 사용하지 마세요.**

---

## 파일 구조

```text
NeoGlance/
├── Package.swift
├── scripts/build_and_sign.sh
├── launchd/com.neoglance.agent.plist
├── README.md
└── Sources/NeoGlance/
    ├── GuardState.swift          # 연속 실패 2회 자동 비활성화 + 15분 쿨다운 상태 저장
    ├── KeychainStore.swift       # 로그인 비밀번호·AES 키 Keychain 저장/조회
    ├── FaceTemplateStore.swift   # 14D 얼굴 특징 벡터 AES-256-GCM 암호화 저장/로드
    ├── CameraFaceVerifier.swift  # AVFoundation 캡처 + Vision 랜드마크/yaw 검증 + 자동 종료
    ├── UnlockInjector.swift      # Accessibility 기반 CGEvent 유니코드 입력 + Return
    └── main.swift                # enroll / verify / listen / status / reset CLI
```

---

## 1. 로컬 self-signed 인증서 생성 (최초 1회, 권장)

ad-hoc(`-`) 서명으로도 빌드는 되지만, 재빌드할 때마다 macOS TCC(카메라·손쉬운 사용 권한)가 초기화됩니다.  
로컬 self-signed 인증서를 쓰면 권한이 유지됩니다.

1. **키체인 접근(Keychain Access)** 실행
2. 메뉴: `키체인 접근 > 인증서 지원 > 인증서 생성...`
3. 설정:
   - 이름: `NeoGlance Local`
   - 신원 유형: `자체 서명 루트`
   - 인증서 유형: `코드 서명`
4. 생성 완료 후 확인:
   ```bash
   security find-identity -v -p codesigning
   ```

---

## 2. 빌드 및 서명

```bash
cd ~/Projects/NeoGlance
chmod +x scripts/build_and_sign.sh

# 방법 A: self-signed 인증서 사용 (권장)
SIGN_IDENTITY="NeoGlance Local" ./scripts/build_and_sign.sh

# 방법 B: 빠른 테스트용 ad-hoc 서명
./scripts/build_and_sign.sh
```

> bare CLI 바이너리 대신 최소 `.app` 번들(`dist/NeoGlance.app`)로 감싸는 이유: macOS TCC가 카메라 요청 시 `Info.plist`의 `NSCameraUsageDescription`을 요구하기 때문입니다.

---

## 3. 권한 부여 (TCC)

실행 바이너리 경로:
```text
~/Projects/NeoGlance/dist/NeoGlance.app/Contents/MacOS/NeoGlance
```

1. **카메라 권한:** 최초 `enroll` 실행 시 허용 팝업 또는  
   `시스템 설정 > 개인정보 보호 및 보안 > 카메라`
2. **손쉬운 사용(Accessibility) 권한:** `--dry-run` 없이 실제 키 입력을 테스트할 때만 필요  
   `시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용` → `dist/NeoGlance.app` 추가 및 활성화

---

## 4. 테스트 순서

```bash
BIN=~/Projects/NeoGlance/dist/NeoGlance.app/Contents/MacOS/NeoGlance

# 1) 상태 점검
"$BIN" status

# 2) 얼굴 등록 (고개를 좌우로 약 10° 살짝 이동) + 비밀번호 Keychain 저장(Enter로 건너뛰기 가능)
"$BIN" enroll

# 3) 안전한 dry-run 검증 (카메라 + Vision + yaw + 매칭만 테스트, 키 입력 안 함)
"$BIN" verify --dry-run

# 4) (선택) 메모장 등 일반 포커스 창에서 실제 타이핑 동작 테스트
#    ※ 절대 민감한 계정 창이 아닌 테스트 창에서 확인
sleep 3 && "$BIN" verify

# 5) 이벤트 리스너 모드 테스트 (깨어남/화면잠금 감지)
"$BIN" listen --dry-run

# 6) 2회 연속 실패로 자동 비활성화됐을 때 쿨다운 해제
"$BIN" reset --clear-lockout

# 7) 전체 삭제 (얼굴 템플릿 + Keychain 비밀번호 + 상태 파일)
"$BIN" reset
```

---

## 5. `launchd` Agent (기본 비활성 / 수동 로드)

`launchd/com.neoglance.agent.plist`는 기본적으로 **`Disabled=true`, `RunAtLoad=false`** 상태입니다.  
필요할 때만 `REPLACE_WITH_YOUR_USER`를 실제 계정명으로 바꾼 뒤 수동으로 로드하세요.

```bash
cp launchd/com.neoglance.agent.plist ~/Library/LaunchAgents/com.neoglance.agent.plist
# 경로 수정 후:
launchctl bootstrap "gui/$(id -u)" ~/Library/LaunchAgents/com.neoglance.agent.plist

# 중지 / 제거:
launchctl bootout "gui/$(id -u)/com.neoglance.agent"
```

---

## 6. 무료 배포 안내 (GitHub Releases, 사용자용)

Apple Developer ID 공증 없이 무료로 배포할 때는 `scripts/package_release.sh`로 ZIP을 생성해 GitHub Releases에 업로드하세요.

```bash
cd ~/Projects/NeoGlance
chmod +x scripts/package_release.sh
VERSION=0.2.0 ./scripts/package_release.sh
```

**받는 사용자 설치 순서:**
1. Release ZIP 다운로드 후 압축 해제 → `NeoGlance.app`을 `/Applications`로 이동
2. 처음 실행 시 *"확인되지 않은 개발자"* 경고가 뜨면:
   - `시스템 설정 > 개인정보 보호 및 보안` 하단에서 **[그래도 열기]** 클릭, **또는**
   - 터미널 1줄: `xattr -dr com.apple.quarantine /Applications/NeoGlance.app`
3. 앱이 열리면 **5단계 설정 마법사**(`권한 → 얼굴 등록 → 암호 저장 → 완료/감시`)를 따라 진행
4. *(업데이트 주의)* 무료 ad-hoc 배포는 새 버전으로 덮어쓸 때 **카메라·손쉬운 사용·Keychain 권한을 다시 허용**해야 합니다.

---

## 안전장치 요약

- **연속 실패 2회 자동 비활성화:** `~/Library/Application Support/NeoGlance/state.json`(0600)에 실패 횟수·쿨다운(`15분`) 기록. 계정 잠금 방지.
- **카메라 오류 시 즉시 폴백:** 권한 거부·장치 없음·타임아웃 시 `defer`로 즉시 `stopRunning()` 호출(카메라 LED 상시 점등 방지).
- **평문 비밀번호 미저장/미출력:** `getpass` 입력 → `Keychain` 저장 → `CGEvent` 입력 직후 UTF-16 버퍼 제로화. 로그 출력 없음.
- **얼굴 템플릿 암호화:** `~/Library/Application Support/NeoGlance/template.enc`(0600), AES-256-GCM(키는 Keychain 저장). 원본 프레임 미저장.
