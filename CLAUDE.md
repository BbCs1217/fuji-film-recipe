# X-T6 Recipe

Fujifilm X-T6의 커스텀 슬롯 C1~C7에 필름 레시피를 USB(PTP)로 읽고 쓰는 개인용 Mac 앱과 CLI. 사용법과 레시피 JSON 형식은 `README.md`에 있다. 사용자와의 대화, 주석, 화면 문구는 한국어로 쓴다.

## 명령

```bash
./test.sh                          # 가상 카메라 단위 테스트. `swift test`만으로는 매크로 플러그인을 못 찾는다
./build-app.sh                     # "X-T6 Recipe.app" 생성 (release)
swift build --product XT6App       # 앱 디버그 빌드
swift run xt6                      # CLI 사용법
```

`FUJISTYLE_SAMPLES=<저장한 HTML 폴더> ./test.sh`는 실제 웹 페이지 해석까지 시험한다.

## 구조

- `Sources/FujiPTP/`: 앱과 CLI가 함께 쓰는 라이브러리
  - `CameraConnection.swift`: ImageCaptureCore 연결, 허용 명령과 쓰기 가능 속성 목록
  - `CameraTasks.swift`: `readSlots()`, `write()` (백업 → 쓰기 → 재확인)
  - `Slot.swift`: 슬롯 속성 코드, 스냅샷, 백업
  - `Recipe.swift`: 레시피 형식, 값 코드표(`Codes`), 레시피 ↔ 속성 변환
  - `SlotWriter.swift`: 쓰기, 되돌리기, 초기화 순서
  - `FujistyleImport.swift`: fujistyleapp.com 페이지 해석
- `Sources/XT6App/`: SwiftUI 앱. `Model.swift`(상태와 동작), `Views.swift`(화면), `main.swift`(창, 메뉴, 개발용 환경 변수)
- `Sources/xt6/`: CLI

## 사용자 데이터

- `recipes/`는 사용자의 실제 레시피다. 시험 때문에 고치거나 지우지 않는다. 앱은 편집하는 즉시 이 폴더에 저장한다.
- `backups/`는 커밋하지 않는다. `settings-*.dat`에는 시리얼 번호와 Wi-Fi 정보가 들어 있을 수 있다.
- 카메라 슬롯에도 실제 레시피가 들어 있다. 카메라에 쓰는 시험(`--write`, `XT6_SELFTEST`)은 사용자에게 슬롯을 확인받고 한다.
- 사용자가 앱을 켜 둔 상태일 수 있다. 직접 띄운 프로세스만 종료한다.

## 카메라 쓰기 안전장치

약하게 만들지 않는다.

- `allowedOperations`에 없는 PTP 명령은 보내지 않는다. 삭제, 포맷, 업로드 계열은 일부러 뺐다.
- 평소에 쓸 수 있는 속성은 편집 커서(`D18C`)뿐이다. 백업을 저장한 뒤 `unlockSlotWrites()`로 열고 `close()`에서 다시 잠근다.
- 첫 거부에서 멈추고, 쓴 뒤에는 모든 슬롯을 다시 읽어 비교한다.
- 백업한 뒤의 실패는 `WriteFailure`로 던져 되돌릴 자료를 잃지 않는다. 되돌리기가 실패해도 앱의 `undo`는 남긴다.
- `testedFirmware`에 없는 펌웨어에는 사용자가 경고를 보고 승인했을 때만 쓴다(앱은 확인 창, CLI는 `--untested-firmware`).
- X-T6가 아니면 거부한다. 다른 기종은 속성 구성이 다르다(X100VI에 있는 `D191`이 X-T6에는 없다).
- 모르는 값은 추측하지 않고 오류로 처리한다. `D1A9`~`D1AB`는 의미를 몰라 읽기만 한다.

## 카메라 동작 (X-T6 펌웨어 1.00에서 확인)

- CONNECTION MODE가 USB RAW CONV./BACKUP RESTORE일 때만 슬롯 속성이 보인다.
- 연결 후 커서를 한 번 쓰기 전까지 슬롯 속성은 슬롯이 아니라 현재 촬영 설정을 돌려준다. 읽기 전에 항상 `select(slot:)`를 거친다.
- 색온도는 화이트밸런스가 색온도 모드일 때만, `color`는 컬러에서만, 모노크롬 색조는 흑백에서만 받는다. 그래서 쓰는 순서가 중요하다.
- WB 시프트는 화이트밸런스 종류마다 따로 기억된다. 초기화할 때 모두 0으로 돌린다.
- 그레인 끔은 1로 쓰지만 6이나 7로 읽힌다. `highISONR`의 코드는 순서대로가 아니다.
- 빈 슬롯에 처음 쓰면 레시피에 없는 항목은 카메라의 현재 설정을 물려받는다.
- 선명도는 드라이브 다이얼이 S일 때만 카메라에서 활성화된다.

## 코드 제약

- Xcode 없이 Command Line Tools만 쓴다. `@State`와 `#Preview`는 매크로 플러그인이 없어 컴파일되지 않는다. 상태는 `ObservableObject`, `@Published`, `@ObservedObject`, `@Binding`으로 다룬다.
- `CameraConnection`은 프로세스마다 하나만 만들어 계속 쓴다. 작업마다 새로 만들면 두 번째부터 카메라를 찾지 못하고, USB를 뽑을 때 앱이 죽는다.
- 카메라 작업은 메인 스레드의 `Timer`에서 시작한다(`Model.run`). 메인 런루프를 돌리며 응답을 기다리기 때문에 GCD나 `Task` 안에서 부르면 응답이 막힌다.
- 앱의 데이터 폴더는 `Info.plist`의 `XT6DataDirectory`이고, 없으면 현재 폴더다.

## 화면

깔끔하고 단순하게 유지한다. 시스템 글꼴과 기본 컨트롤을 쓰고 필름 느낌의 장식은 넣지 않는다. 색은 필름 시뮬레이션을 구분하는 작은 점과 링크에만 쓰고, 라이트와 다크 모드를 모두 확인한다.

카메라 없이 화면을 PNG로 저장할 수 있다. 디버그 실행 파일은 현재 폴더를 데이터 폴더로 쓰므로, 레시피와 백업의 복사본을 둔 폴더에서 실행한다.

```bash
XT6_SNAPSHOT=/경로/out.png XT6_THEME=dark XT6_SELECT="Summer Drift" /경로/.build/debug/XT6App
```

- `XT6_CLICK="x,y"`: 저장하기 전에 그 위치를 한 번 클릭한다(왼쪽 위 기준). 여러 개를 동시에 띄우면 창이 활성화되지 않아 클릭이 무시될 수 있다.
- `XT6_SELFTEST=7`: 읽기, 쓰기, 되돌리기, 초기화를 **실제 카메라의 C7에** 하고 원래대로 돌려놓는다.
