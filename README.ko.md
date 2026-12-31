# notes-sync

[English](README.md)

Mac의 Apple 메모를 Markdown 파일로 내보냅니다. 이 파일을 [Syncthing](https://syncthing.net)이 Android 폰으로 직접 동기화합니다. 폰에서 inbox 폴더에 넣은 텍스트 파일은 Apple 메모로 들어갑니다.

```
Apple 메모 --(60초마다)--> ~/NotesSync/notes/  --Syncthing--> Android (읽기)
Apple 메모 <--(60초마다)-- ~/NotesSync/inbox/  <--Syncthing-- Android (쓰기)
```

[Android 앱](#android-앱)도 있고, Syncthing 대신 iCloud Drive를 쓰는 [iPhone·iPad 앱](#iphoneipad-앱)도 있습니다.

macOS에 기본으로 있는 `bash`와 `osascript`만 사용합니다.

## Syncthing을 쓰는 이유

- **Google 없이 작동합니다.** 중국 본토에서는 Google 서비스가 차단됩니다. Syncthing에는 Google 계정도 Play 서비스도 필요 없습니다.
- **P2P 방식입니다.** 기기끼리 암호화된 연결로 직접 통신하며, 메모가 클라우드에 저장되지 않습니다(선택 기능인 [iCloud Drive 폴더](#icloud-drive-폴더)를 쓰는 경우는 예외). 같은 Wi-Fi에서는 인터넷 연결도 필요 없습니다.
- **iCloud 웹보다 빠르게 쓸 수 있습니다.** 메모가 폰 안의 파일이라 바로 열리고 오프라인에서도 볼 수 있습니다.

다른 네트워크에 있을 때는 Syncthing이 공개 탐색 서버와 중계 서버를 사용합니다. 네트워크에 따라 느리거나 연결되지 않을 수 있습니다. 그럴 때는 기기 간 VPN 등을 쓰고 Syncthing에 Mac 주소를 직접 입력하세요.

## Mac에 설치

1. 설치 스크립트를 실행합니다. 업데이트할 때도 다시 실행하면 됩니다.

   ```
   bash install.sh
   ```

2. 메모 앱 제어 권한을 묻는 창이 뜨면 **허용**을 누릅니다. 창을 놓쳤다면 시스템 설정 > 개인정보 보호 및 보안 > 자동화에서 확인하세요. 전체 디스크 접근 권한은 필요 없습니다.
3. Syncthing을 설치하고(예: `brew install syncthing`, `brew services start syncthing`) <http://127.0.0.1:8384>를 엽니다.
4. `~/NotesSync` 폴더를 추가합니다. inbox는 양방향이어야 하므로 폴더 유형은 **송수신(Send & Receive)** 으로 둡니다.

프로그램은 동기화 폴더 밖인 `~/.local/share/notes-sync`에 복사되므로 다른 기기가 바꿀 수 없습니다.

## Android 설정

1. F-Droid나 GitHub 릴리스에서 **Syncthing-Fork**를 설치합니다. 관리자가 바뀐 적이 있으니 F-Droid 페이지에 있는 링크를 따라가세요. 중국에 갈 예정이라면 출국 전에 설치하세요.
2. Syncthing-Fork에서 기기를 추가하고 Mac의 기기 ID를 스캔하거나 입력합니다(Mac: 동작 > ID 보기). Mac에서도 폰을 수락합니다.
3. Mac에서 `NotesSync` 폴더를 폰과 공유하고, 폰에서 수락합니다.
4. [Markor](https://github.com/gsantner/markor)로 열 수 있도록 `/storage/emulated/0/NotesSync` 같은 공유 저장소 폴더를 고릅니다.
5. 백그라운드에서도 동기화되도록 Syncthing-Fork를 배터리 최적화에서 제외합니다.

## 폰에서 메모 보내기

`inbox/`에 `.md`, `.markdown`, `.txt` 파일을 저장합니다.

- 메모 앱의 `Android에서` 폴더에 새 메모가 생깁니다. 첫 줄이 제목입니다.
- 기존 메모에 **덧붙이려면** 파일 이름을 그 메모의 8자리 코드로 끝내거나(예: `아무이름-1a2b3c4d.md`), 내보낸 파일의 `note_id` 머리말을 남겨 두세요. 파일 전체가 덧붙으므로 새로 추가할 내용만 적으세요.
- 가져온 파일은 `inbox/.done/`으로 이동합니다. 빈 파일과 최근 5초 안에 수정된 파일은 다음 실행까지 기다립니다.

Markdown은 일반 텍스트로 들어갑니다.

## Android 앱

`android/`에 있는 앱으로 메모를 둘러보고 검색하고 읽을 수 있으며, 새로 쓴 내용은 `inbox/`에 저장됩니다. Syncthing-Fork가 동기화하는 폴더를 그대로 사용하므로 [Syncthing](#android-설정)을 먼저 설정하세요. Android 8 이상이 필요합니다. Google 서비스를 쓰지 않고, 네트워크를 포함해 어떤 권한도 요구하지 않습니다.

1. JDK 17 이상과 Android SDK(API 35)로 빌드합니다. Android Studio에서 `android/`를 열거나(JDK가 들어 있고 SDK 설치도 안내합니다) 다음을 실행하세요.

   ```
   cd android
   ./gradlew assembleDebug
   ```

   첫 빌드 때 Gradle과 라이브러리를 내려받습니다. 중국에 갈 예정이라면 출국 전에 빌드해 설치하세요.
2. `android/app/build/outputs/apk/debug/app-debug.apk`를 `adb install`로 설치하거나 폰에 복사해 엽니다.
3. 처음 실행하면 `NotesSync` 폴더 자체를 선택합니다. 안에 있는 `notes` 폴더가 아닙니다.

동기화 충돌 사본(`*.sync-conflict-*`)은 **동기화 충돌**에 따로 표시됩니다.

## iPhone·iPad 앱

iOS 앱은 Apple 메모를 읽을 수 없습니다. `ios/`에 있는 앱은 Mac의 notes-sync가 최신 상태로 유지하는 iCloud Drive 폴더를 사용합니다. Mac에만 있는 메모를 보거나 일반 텍스트 사본이 필요할 때 유용합니다. iOS 17 이상과 Xcode 16 이상이 필요합니다.

1. Mac과 기기에서 같은 Apple 계정으로 iCloud Drive를 켜고, Mac에서 `bash install.sh`를 실행합니다. [iCloud Drive 폴더](#icloud-drive-폴더)를 참고하세요.
2. Xcode에서 `ios/NotesSync.xcodeproj`를 엽니다. Signing & Capabilities에서 팀을 선택하고, 번들 ID가 이미 사용 중이라고 나오면 바꿉니다.
3. 기기를 선택해 실행합니다. 처음에는 기기에서 개발자 모드를 켜고, 필요하면 설정 > 일반 > VPN 및 기기 관리에서 인증서를 신뢰하세요.
4. 앱에서 **iCloud Drive > NotesSync**를 선택합니다.

폴더 선택 화면을 쓰고 iCloud 권한(entitlement)은 쓰지 않으므로 무료 Apple 계정으로도 됩니다. 무료 계정으로 서명한 앱은 7일이 지나면 열리지 않으니 Xcode에서 다시 실행해 갱신하세요.

아직 기기에 없는 파일은 앱이 발견하는 대로 내려받습니다. 본문 검색은 내려받은 메모에서만 됩니다.

## 앱에서 편집하면

Mac의 notes-sync는 기존 메모에 내용을 덧붙일 수만 있으므로, 앱은 `notes/`에 쓰지 않습니다. 무엇을 바꿨는지에 따라 결과가 다르며, 편집기에 어느 경우인지 표시됩니다.

| 변경 | 결과 |
| --- | --- |
| 끝에 내용만 추가 | 추가한 부분이 새 줄로 메모에 덧붙음 |
| 그 밖의 변경 | 전체 내용이 `Android에서` 폴더에 새 메모로 저장되고 원래 메모는 그대로 남음 |
| 새 메모 | `Android에서` 폴더에 새 메모가 생기고 첫 줄이 제목이 됨 |

마지막 줄에 이어 쓴 내용도 Apple 메모에서는 새 줄로 들어갑니다. 잠겼거나 첨부 파일이 있는 메모에는 덧붙이는 대신 새 메모를 만듭니다. 앱에는 Mac이 아직 가져가지 않은 파일 수가 표시됩니다. 바뀐 내용은 Mac이 가져온 뒤 다시 내보내면 앱에 나타나며, 보통 몇 분 안에 됩니다.

## iCloud Drive 폴더

iCloud Drive가 켜져 있으면 iPhone·iPad 앱용 사본을 iCloud Drive의 `NotesSync` 폴더에 둡니다. 폴더는 자동으로 만들어집니다.

- 내보낼 때마다 `notes/`를 복사합니다. 바뀐 파일만 쓰고, `~/NotesSync/notes`에서 없어진 파일은 지웁니다. 이 `notes` 폴더에 직접 만든 파일을 두지 마세요.
- 이 폴더의 `inbox/`도 기존 inbox와 똑같이 작동합니다.
- iCloud Drive에 문제가 생기면 로그에 남기지만 Syncthing 폴더는 계속 동기화됩니다.
- macOS가 iCloud Drive 접근 권한을 물으면 **허용**을 누르세요.

**이 기능은 암호화되지 않은 메모 사본을 iCloud Drive에 저장합니다.** 끄려면 다음과 같이 설치하세요.

```
NOTES_SYNC_ICLOUD_DIR=off bash install.sh
```

이미 iCloud Drive에 있는 파일은 남으므로 폴더를 직접 지우세요. 다른 폴더를 쓰려면 변수에 전체 경로를 지정합니다. 그 상위 폴더가 있어야 합니다. 설정은 `install.sh`가 저장하므로 설치 스크립트를 다시 실행할 때마다 함께 지정하세요.

## 명령

```
~/.local/share/notes-sync/bin/notes-sync status
```

| 명령 | 동작 |
| --- | --- |
| `export` | 새 메모와 바뀐 메모 내보내기 |
| `import` | inbox 가져오기 |
| `run` | 내보낸 뒤 가져오기 |
| `status` | 개수 표시 |
| `install` / `uninstall` | launchd 에이전트 설치 / 제거(파일은 유지) |

| 변수 | 기본값 | 의미 |
| --- | --- | --- |
| `NOTES_SYNC_DIR` | `~/NotesSync` | 동기화 폴더. `install.sh`를 실행할 때 지정하세요. |
| `NOTES_SYNC_ICLOUD_DIR` | iCloud Drive의 `NotesSync` | [iCloud Drive 폴더](#icloud-drive-폴더). `off`나 빈 값이면 끕니다. `install.sh`를 실행할 때 지정하세요. |
| `NOTES_SYNC_TIMEOUT` | `600` | 멈춘 실행을 종료하기까지의 시간(초) |
| `NOTES_SYNC_ALLOW_MASS_DELETE` | 없음 | 대량 삭제가 맞을 때 `1`로 설정해 한 번 내보내기 |

로그는 `~/Library/Logs/notes-sync.log`에 있습니다. 종료 코드: 0 성공, 1 일부 실패, 2 중단, 3 자동화 권한 없음, 75 이미 실행 중, 124 시간 초과.

## 제한 사항

- **`notes/`는 단방향입니다.** 여기서 고친 내용은 Apple 메모에 반영되지 않고, 메모가 다음에 바뀔 때 덮어써집니다. 지운 파일은 다시 내보내집니다.
- **잠긴 메모는 건너뜁니다.** 이미 내보낸 메모를 잠그면 파일이 삭제됩니다. Syncthing의 파일 버전 관리를 켰다면 이전 사본이 남을 수 있습니다.
- **첨부 파일은 자리 표시로만 남습니다.** 예: `[attachment: image/png]`
- **덧붙이면 메모 전체를 다시 씁니다.** AppleScript에 다른 방법이 없으며, 체크리스트가 일반 목록이 되거나 서식이 단순해질 수 있습니다. 첨부 파일이 있는 메모는 첨부가 사라질 수 있으므로 새 메모를 대신 만듭니다. 잠긴 메모도 마찬가지입니다.
- **체크리스트가 일반 목록으로 나올 수 있습니다.** 메모 앱이 주는 HTML에 체크 표시가 없을 수 있기 때문입니다.
- 밑줄, 색상, 대부분의 들여쓰기는 빠집니다.
- Mac이 켜져 있고 로그인된 상태여야 합니다. 메모 앱이 닫혀 있으면 실행할 때마다 백그라운드에서 열립니다.
- 첫 내보내기는 몇 분 걸릴 수 있습니다. 시간이 초과되면 다음 실행에서 이어집니다.
- 내보낸 메모의 절반이 넘고 20개 이상인 메모가 한꺼번에 사라지면 파일을 지우지 않고 중단합니다. 계정이 잠시 오프라인일 때 파일을 보호하기 위한 것입니다.

## 개인정보

- notes-sync와 앱은 네트워크에 연결하지 않습니다. 전송은 Syncthing과 iCloud Drive가 합니다.
- 로그에는 개수와 오류 번호만 있고 제목과 본문은 없습니다.
- 내보낸 메모는 두 기기 모두에 **암호화되지 않은 파일**로 저장되며, 폰에서 저장소 권한이 있는 앱이 읽을 수 있습니다. 화면 잠금과 기기 암호화를 사용하세요.
- `~/NotesSync/.state`에는 파일 이름이 들어 있습니다. 설치 스크립트가 `.stignore`에 추가하므로 동기화되지 않습니다.

## 테스트

```
bash test/run.sh
```

테스트는 가짜 메모 앱을 사용하며 `test/.tmp` 안에서만 작동합니다.

앱 테스트는 `android/`에서 `./gradlew test`로, iOS는 `bash ios/test-mac.sh`나 Xcode의 Product > Test로 실행합니다.

## 라이선스

[MIT](LICENSE)
