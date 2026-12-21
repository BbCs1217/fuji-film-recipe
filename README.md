# X-T6 Recipe

Fujifilm X-T6의 커스텀 슬롯 C1~C7에 필름 레시피를 USB로 넣는 Mac 앱입니다.

> 개인용으로 만든 비공식 도구이며 FUJIFILM과 관련이 없습니다. 공개되지 않은 방식으로 카메라 설정을 바꾸므로, 사용에 따른 책임은 사용자 본인에게 있습니다.

- fujistyleapp.com의 레시피 페이지 주소로 레시피를 가져옵니다.
- 레시피를 편집하고 원하는 슬롯에 씁니다.
- 카메라 슬롯을 읽어 레시피로 저장하거나 초기화합니다.
- 쓰기 전에 C1~C7 전체를 백업하고, 쓴 뒤에는 다시 읽어 확인합니다. 마지막 쓰기는 되돌릴 수 있습니다.

## 필요한 것

- Fujifilm X-T6. 다른 기종은 앱이 거부합니다. 실제로 시험한 펌웨어는 1.00이고, 다른 버전이면 쓰기 전에 경고합니다.
- macOS 26 이상
- Command Line Tools (`xcode-select --install`). Xcode는 없어도 됩니다.

## 설치

```bash
git clone https://github.com/BbCs1217/fuji-film-recipe.git
cd fuji-film-recipe
./build-app.sh
```

프로젝트 폴더에 `X-T6 Recipe.app`이 생깁니다. 레시피는 이 폴더의 `recipes/`에, 백업은 `backups/`에 저장됩니다.

앱에는 빌드할 때의 폴더 경로가 들어갑니다. 폴더를 옮기거나 이름을 바꿨다면 `.build`를 지우고 `./build-app.sh`를 다시 실행하세요.

## 사용법

1. 카메라 메뉴에서 CONNECTION MODE를 **USB RAW CONV./BACKUP RESTORE**로 바꾸고 USB로 연결합니다.
2. 앱 오른쪽의 **읽기**를 누르면 C1~C7이 나타납니다.
3. 왼쪽에서 레시피를 고르고, 넣을 슬롯의 **쓰기**를 누릅니다.

쓰는 중에는 케이블을 뽑지 마세요. 쓰다가 실패하면 슬롯이 일부만 바뀔 수 있습니다. 이때도 카메라 칸 아래의 되돌리기로 쓰기 전 상태로 돌아갈 수 있습니다.

| 하고 싶은 일 | 위치 |
|---|---|
| 웹에서 가져오기, 새로 만들기, 레시피 폴더 열기 | 레시피 목록 위 `+` |
| 레시피 삭제 (휴지통으로 이동) | `+` 옆 휴지통, 또는 우클릭 |
| 슬롯을 레시피로 저장, 슬롯 초기화 | 슬롯 오른쪽 `⋯` |
| 마지막 쓰기 되돌리기 | 카메라 칸 아래 |

레시피는 고치는 즉시 파일에 저장됩니다. 레시피 옆의 `C4` 같은 표시는 같은 설정이 그 슬롯에 들어 있다는 뜻입니다.

### 알아둘 점

- 선명도는 드라이브 다이얼이 **S**일 때만 적용됩니다. 다른 위치에서는 카메라 메뉴에서도 꺼져 있습니다.
- ISO와 노출 보정은 이 앱으로 슬롯에 넣을 수 없습니다. 웹 레시피에 적혀 있으면 메모로만 남깁니다.
- 빈 슬롯에 처음 쓰면 화질이나 AF처럼 레시피에 없는 항목은 카메라의 현재 설정을 따라갑니다.
- 레시피 이름은 영문, 숫자, 기호로 25자까지입니다.

## 명령줄 도구

```bash
swift run xt6 backup                                      # C1~C7을 읽어 backups/에 저장
swift run xt6 import <레시피 페이지 주소>                 # recipes/에 저장
swift run xt6 load recipes/summer-drift.json --slot 7     # 쓸 내용만 출력
swift run xt6 load recipes/summer-drift.json --slot 7 --write
swift run xt6 reset --slot 7 --write
swift run xt6 restore backups/<백업>.json --slot 7 --write
```

`load`, `reset`, `restore`는 `--write`를 붙여야 카메라에 씁니다. 시험하지 않은 펌웨어에 쓰려면 `--untested-firmware`도 붙여야 합니다. 전체 명령은 `swift run xt6`로 볼 수 있습니다.

`xt6 settings`로 받은 파일에는 카메라 시리얼 번호와 Wi-Fi 정보가 들어 있을 수 있으니 공유하지 마세요. `backups/`는 Git에 올라가지 않습니다.

## 레시피 파일

`recipes/`의 JSON 파일 하나가 레시피 하나입니다. `name`과 `filmSimulation`만 필수이고, 나머지는 생략하면 기본값이 됩니다.

| 항목 | 값 | 기본값 |
|---|---|---|
| `filmSimulation` | `provia` `velvia` `astia` `classic-chrome` `reala-ace` `forte-chrome` `pro-neg-hi` `pro-neg-std` `classic-neg` `nostalgic-neg` `eterna` `eterna-bleach-bypass` `sepia` `acros` `monochrome` (`acros`와 `monochrome`은 `-ye` `-r` `-g` 가능) | 필수 |
| `whiteBalance` | `auto` `white-priority` `ambience-priority` `daylight` `shade` `fluorescent-1`~`3` `incandescent` `underwater` `custom-1`~`3`, 또는 `5700K`처럼 2500K~10000K | `auto` |
| `whiteBalanceShift` | `red`, `blue` 각각 -9~+9 | 0 |
| `dynamicRange` | `100` `200` `400`, 자동은 `0` | `100` |
| `highlight`, `shadow` | -2~+4, 0.5 단위 | 0 |
| `color` | -4~+4, 컬러 시뮬레이션만 | 0 |
| `monochromaticColor` | `warmCool`, `magentaGreen` 각각 -18~+18, `acros`와 `monochrome`만 | 없음 |
| `sharpness`, `highISONR` | -4~+4 | 0 |
| `clarity` | -5~+5 | 0 |
| `grain` | `off` `weak-small` `weak-large` `strong-small` `strong-large` | `off` |
| `colorChrome`, `colorChromeFXBlue`, `smoothSkin` | `off` `weak` `strong` | `off` |
| `source`, `author`, `notes` | 참고용 글. 카메라에는 쓰지 않음 | 없음 |

## 테스트

```bash
./test.sh
```

가상 카메라로 시험하므로 카메라를 연결하지 않아도 됩니다.

## 라이선스

코드는 [MIT 라이선스](LICENSE)입니다. `recipes/`의 레시피는 fujistyleapp.com 사용자들이 만든 것으로 이 라이선스에 포함되지 않습니다. 작성자와 출처는 각 파일의 `author`와 `source`에 있습니다.
