<p align="center">
  <img src="docs/banner.jpg" alt="MacFaceUnlock" width="100%">
</p>

# MacFaceUnlock

[English](README.md) | **한국어**

Touch ID가 없는 Mac, 구형 MacBook, 클램셸(외부 모니터) 등 **일반 macOS 환경**을 위한 경량 로컬 얼굴 인식 잠금 해제 유틸리티 및 설정 마법사입니다.

**Swift + Apple Frameworks**(`AVFoundation`, `Vision`, `CoreGraphics`, `AppKit`, `SwiftUI`, `Security`, `CryptoKit`, `ServiceManagement`)만으로 동작하며, Python·OpenCV 상주 프로세스나 외부 서버 전송이 없습니다. 배포 ZIP 크기는 약 **312KB**입니다.

---

## 데모

<p align="center">
  <img src="docs/demo.gif" alt="MacFaceUnlock 설정 마법사 데모" width="540">
</p>

---

## 주요 기능

- **5단계 SwiftUI 설정 마법사:** 터미널 없이 `시작 → 권한 → 얼굴 등록 → 암호 저장 → 완료/감시`
- **실시간 원형 카메라 프리뷰 + 진행 게이지:** 좌우 반전 프리뷰, 얼굴 정렬 가이드, 원형 진행 링
- **메뉴 막대(Menu Bar) 상시 제어:** 감시 시작/중지, `dry-run` 검증, 업데이트 확인, 쿨다운 해제, 설정 창 열기
- **로그인 시 자동 실행:** `SMAppService.mainApp` 기반 토글 지원
- **한/영 자동 분기 + 실시간 전환:** macOS 시스템 언어를 따르며 상단 `한국어 | EN` 토글로 즉시 변경 가능
- **로컬 암호화 저장:**
  - 얼굴 특징 벡터(14차원 정규화 비율): `AES-256-GCM` 암호화 저장 (`template.enc`, `0600`)
  - 암호 및 암호화 키: macOS Keychain 저장 (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`)
  - 원본 카메라 프레임 미저장 · 평문 암호 로그 미출력
- **계정 잠금·오입력 방지 안전장치:**
  - 연속 실패 **2회 시 자동 비활성화 + 15분 쿨다운** (`state.json`, `0600`)
  - **WindowServer 잠금 상태(`CGSSessionScreenIsLocked`)**를 카메라 실행 전과 `CGEvent` 타이핑 직전에 이중 검증 (안 잠긴 창에 암호 오입력 방지)
  - **신뢰 네트워크 가드 (ON/OFF 토글):** 위치 권한 없이 공유기 `IP + ARP MAC` 단방향 `SHA-256` 해시만 비교해 미등록 외부 Wi-Fi에서는 얼굴 인식을 자동 생략 (`trusted_networks.json`, `0600`)
  - 감시 시작 시 Keychain ACL 사전 확인 (잠금화면 뒤 팝업 방지)
- **무서버 업데이트 체크:** GitHub Releases API(`releases/latest`) 직접 조회
- **CLI 모드 병행 지원:** `enroll`, `verify [--dry-run]`, `listen [--dry-run]`, `status`, `reset`

---

## 설치 및 실행 (macOS Apple Silicon)

1. [Releases](https://github.com/tjdworud12/MacFaceUnlock/releases)에서 최신 `MacFaceUnlock-*-macOS-arm64.zip` 다운로드 후 압축 해제
2. `MacFaceUnlock.app`을 `/Applications` 폴더로 이동
3. 무료 배포(ad-hoc 서명) 특성상 첫 실행 시 *"확인되지 않은 개발자"* 경고가 뜨면 아래 중 하나 수행:
   - `시스템 설정 > 개인정보 보호 및 보안` 하단 **[그래도 열기]** 클릭
   - 또는 터미널 1줄:
     ```bash
     xattr -dr com.apple.quarantine /Applications/MacFaceUnlock.app
     ```
4. `MacFaceUnlock.app`을 실행해 **5단계 설정 마법사**를 따라 진행:
   - **카메라** 및 **손쉬운 사용(Accessibility)** 권한 허용
   - 원형 가이드 안에서 얼굴 등록 (정면 유지 후 살짝 2~5° 움직임)
   - macOS 로그인 암호 Keychain 저장 (건너뛰기 시 `dry-run` 검증만 가능)
   - **감시 시작** 클릭 시 Keychain 팝업이 뜨면 **[항상 허용]** 클릭

> 창을 닫아도 상단 메뉴 막대 아이콘에서 감시 상태를 제어할 수 있습니다.

---

## 보안 및 동작 한계 (필독)

- **2D 웹캠 기반 프로토타입 휴리스틱:** Apple Vision은 Face ID / ArcFace 공개 임베딩 API를 제공하지 않습니다. 본 앱의 14차원 랜드마크 비율 매칭과 미세 움직임 검사는 정지 사진 1차 완화 수준이며, 동영상이나 정교한 모형에는 취약합니다. **고보안 환경의 단독 인증 수단으로 사용하지 마세요.**
- **잠금화면 동작 범위:** `Ctrl + Cmd + Q` 등 **활성 세션의 잠금화면**에서 동작합니다. FileVault 부팅 전, 완전 로그아웃, Keychain 자체가 잠긴 상태(`errSecInteractionNotAllowed`)에서는 즉시 폴백 종료됩니다.
- **업데이트 시 권한 재허용:** Apple Developer ID 공증 없는 무료 ad-hoc 배포는 새 버전으로 덮어쓸 때 **카메라·손쉬운 사용·Keychain 권한을 다시 허용**해야 합니다.

---

## 소스에서 빌드

요구 사항: macOS 14+, Swift 5.9+ (Xcode 또는 Command Line Tools)

```bash
git clone https://github.com/tjdworud12/MacFaceUnlock.git
cd MacFaceUnlock
chmod +x scripts/build_and_sign.sh scripts/package_release.sh

# 빌드 및 서명 -> dist/MacFaceUnlock.app
./scripts/build_and_sign.sh

# 배포용 ZIP + SHA-256 생성 -> dist/MacFaceUnlock-<version>-macOS-arm64.zip
VERSION=0.4.0 ./scripts/package_release.sh
```

---

## 라이선스

[MIT License](LICENSE)
