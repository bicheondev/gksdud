# gksdud

Caps Lock 전환만 남긴 개인용 포크입니다. 원본 프로젝트의 공식 배포가 아닙니다.

**기존 시험판 배포 중단 안내:** macOS에서 악성코드 차단 및 휴지통 이동이 보고됐습니다. 기존 DMG의 서명 검사에서 `CSSMERR_TP_CERT_REVOKED`가 확인됐습니다. 인증서 폐기 사유와 별도 탐지 여부는 아직 확정되지 않았습니다. 기존 DMG의 실행을 우회하지 마세요. Developer ID 서명과 Apple 공증을 통과한 새 설치파일은 아직 배포하지 않았습니다.

이 배포는 Apple 개발 인증서로 서명했으며 Developer ID 배포 서명이나 Apple 공증을 받지 않았습니다. 다른 Mac에서 실행이 차단될 수 있습니다. 실제 설치 환경의 권한 허용과 연속 타이핑 검증은 아직 완료하지 않았습니다.

Apple Silicon Mac에서 Caps Lock으로 한국어와 영어를 전환합니다.

## 설치

1. 실행 중인 이전 gksdud를 종료합니다. 창이 없으면 활성 상태 보기에서 종료합니다.
2. `gksdud-apple-silicon.dmg`를 열고 앱을 Applications 폴더로 끌어놓습니다.
3. Applications의 gksdud를 실행하고 키보드 제어 권한을 허용합니다.

서명이 바뀐 이전 버전의 권한은 켜져 보여도 적용되지 않을 수 있습니다. 이 경우 시스템 설정의 키보드 제어/접근성 권한 목록에서 기존 gksdud를 제거한 뒤, Applications의 새 앱을 다시 추가합니다. 앱은 권한과 이벤트 처리 준비를 매초 확인하고, 전환을 시작한 뒤 안내 창을 닫습니다. 권한 목록을 앱이 임의로 초기화하지 않습니다.

한국어와 영어 입력 소스가 모두 필요합니다. 앱 안내 창의 ‘로그인 시 자동 실행’ 체크박스로 등록하거나 해제합니다. macOS가 승인을 요청하면 시스템 설정의 로그인 항목에서 허용합니다. 앱을 다시 열면 준비 완료 화면에서도 옵션을 변경할 수 있습니다. 새 설치에서는 자동 등록하지 않으며 기존 등록 상태는 유지합니다.

설정 창, 메뉴바 아이콘, 자동 업데이트, 언어별 키, 특수문자 기능, 명령행 인터페이스는 없습니다.

## 전환과 종료

앱이 실행되는 동안 Caps Lock을 F19에 연결하고, 키를 누르는 순간 시스템의 이전 입력 소스 단축키를 누름/뗌 한 쌍으로 보냅니다. 일반 문자 키를 기록하거나 버퍼링하지 않습니다. 한국어와 영어가 아닌 입력기는 전환 대상으로 선택하지 않습니다.

입력기가 두 개일 때는 준비용 입력 소스 선택 없이 시스템 단축키를 즉시 보냅니다. 다른 입력기가 설치돼 있어 이전 입력 소스 이력을 준비해야 할 때만 `SwitchSource` 보조 실행 파일을 사용합니다. 이 보조 파일에는 명령행 설정 기능이 없습니다.

정상 종료, SIGTERM, 잠자기, 세션 잠금 시 앱이 소유한 키 매핑과 시스템 단축키를 복구합니다. 다른 앱이나 사용자가 이후 바꾼 매핑은 덮어쓰지 않습니다. 단축키는 키 매핑 복구에 성공한 뒤에만 되돌립니다.

강제 종료나 충돌은 정리 코드를 실행할 수 없습니다. 이때는 F19 매핑과 시스템 단축키가 남습니다. 한국어와 영어 두 입력 소스만 사용하면 macOS 자체 전환으로 동작하도록 구성돼 있습니다. 다른 입력 소스가 함께 있으면 종료 후 한국어·영어 사이에서만 전환된다고 보장하지 않습니다. 다음 실행에서 복구 기록을 다시 사용합니다. 강제 종료 직후에는 원래 Caps Lock 대문자 동작까지 복구된다고 보장하지 않습니다. 재실행 후 정상 종료하면 원래 상태로 복구됩니다.

이전 배포본의 매핑 복구 기록을 처리하는 일회성 이관 코드가 포함돼 있습니다. 기존 설정값을 매번 덮어쓰는 방식은 사용하지 않습니다. 저장하는 값은 키 매핑과 단축키의 복구 기록뿐입니다. 자동 실행 상태는 macOS의 SMAppService에서 직접 확인합니다.

## 구조

- `Sources/AppDelegate.swift`: 실행 수명, 권한, 로그인 자동 시작
- `Sources/PermissionWindow.swift`: 작은 네이티브 권한 안내
- `Sources/SwitchEngine.swift`: Caps Lock 누름과 즉시 전환
- `Sources/KeyboardMapping.swift`, `HIDKeyboard.swift`: 소유권이 있는 키 매핑과 복구
- `Sources/InputShortcut.swift`: 시스템 단축키의 적용과 복구
- `Sources/InputSources.swift`, `SourceSelection.swift`, `Helper/main.swift`: 한국어/영어 쌍과 필요한 입력기 이력 준비
- `Sources/LegacyCleanup.swift`: 이전 빌드가 남긴 복구 기록 이관
- `Tests/main.swift`: 실제 장치를 변경하지 않는 회귀 검증
- `DiskImage.swift`: 앱을 Applications로 끌어놓는 설치 디스크 구성

## 빌드

Apple Silicon Mac과 Xcode 26 이상, 키체인에 영속적인 코드 서명 인증서가 필요합니다.

```sh
GKSDUD_SIGN_IDENTITY='<인증서 지문 또는 이름>' bash build.sh
```

명시하지 않으면 사용 가능한 Apple 개발 서명 인증서를 선택합니다. 인증서를 생성하거나 키체인 신뢰 설정을 변경하지 않습니다. 임시 ad-hoc 서명은 권한이 빌드마다 달라질 수 있어 사용하지 않습니다.

빌드는 회귀 검증, arm64 확인, 앱 서명 확인, DMG 무결성 확인을 수행합니다. 생성물은 `outputs/gksdud-apple-silicon.dmg`입니다. 기본 빌드는 로컬 개발용이며 배포하지 않습니다.

공개 배포는 다음처럼 실행합니다. 유효한 Developer ID Application 인증서와 키체인에 저장된 notarytool 프로필이 필요합니다. 앱과 DMG 공증 및 티켓 첨부가 실패하면 배포 파일을 내보내지 않습니다.

```sh
GKSDUD_RELEASE=1 GKSDUD_SIGN_IDENTITY='Developer ID Application: ...' GKSDUD_NOTARY_PROFILE='프로필 이름' bash build.sh
```

자동 검증과 별도로 실제 설치 후 권한 허용, 연속 타이핑 중 전환, 종료 후 기본 전환을 직접 확인해야 합니다. 자동 검증 통과를 실제 타이핑 지연 측정으로 해석하지 않습니다.

## 출처

원본: [codingnoye/gksdud](https://github.com/codingnoye/gksdud), © 2026 CodingNoye, Apache-2.0. [LICENSE](LICENSE)

디자인 검토: unslop by [Damir Sokolovsky (@heydamir)](https://x.com/heydamir), CC BY 4.0.
