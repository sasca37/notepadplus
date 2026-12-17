# NotepadPlus

맥에서 쓰는 Notepad++ 스타일 텍스트 편집기. Swift + macOS 기본 텍스트 엔진(AppKit)으로 만들었다.

## 왜 만들었나

- **한글 입력이 정상 동작해야 한다.** NotepadNext(Qt/Scintilla)는 맥에서 한글 조합이 깨진다
  (스페이스를 누르면 이상한 글자가 들어가고, 지우기도 제대로 안 된다).
  이 앱은 텍스트에디트·Xcode와 같은 macOS 기본 입력 처리를 그대로 쓴다.
- **껐다 켜도 열린 탭이 그대로 있어야 한다.** Notepad++처럼 종료할 때 저장 여부를 묻지 않고,
  열려 있던 파일과 저장 안 한 내용까지 그대로 복원한다.

## 설치 (Homebrew)

```bash
brew trust --cask sasca37/tap/notepadplus     # 처음 한 번 (Homebrew 7부터 외부 탭은 신뢰 등록 필요)
brew install --cask sasca37/tap/notepadplus   # 설치
brew upgrade --cask notepadplus               # 새 버전으로 업데이트
brew uninstall --cask notepadplus             # 삭제 (열린 탭 기록은 남음, 완전 삭제는 --zap)
```

애플 실리콘·인텔 맥 모두 지원, macOS 13 이상.
애플 공증을 받지 않은 앱이라 brew가 설치하면서 격리 속성을 지운다 (그래서 첫 실행 때 경고 없이 열린다).
### 소스에서 직접 빌드

```bash
scripts/build-app.sh            # build/NotepadPlus.app 생성 (테스트 + 자체 점검 포함)
scripts/build-app.sh --install  # 만든 뒤 /Applications 에 설치
```

필요한 것: macOS 13 이상, Xcode Command Line Tools (`xcode-select --install`). Xcode 전체는 필요 없다.

## 화면 구성 (Notepad++와 같은 배치)

```
[파일 편집 찾기 보기 인코딩 언어 설정 창 ?]        ← 메뉴 (Notepad++ 순서)
[새 파일 열기 저장 모두저장 닫기 모두닫기 인쇄 | 잘라내기 복사 붙여넣기 | 실행취소 다시실행 | 찾기 바꾸기 | 확대 축소 | 줄바꿈 ¶]
[💾 Sample.java ×][💾 server.log ×][💾 new 1 ×]     ← 탭: 파란 디스크 = 저장됨, 빨간 디스크 = 수정됨, 선택 탭은 주황 윗줄
 1 │ 편집 영역 (Courier New, Notepad++ 기본 테마 색)
───┴──────────────────────────────────────────
 검색 결과 창 (모두 찾기 결과, 줄 더블클릭/엔터로 이동)
[Java 파일 | 길이 : n  줄 : n | 줄 : n  열 : n  위치 : n | Windows (CR LF) | UTF-8 | INS]
```

- 상태 표시줄의 파일 종류·줄바꿈·인코딩을 클릭하면 바로 바꿀 수 있다.
- 찾기 창은 **찾기 / 바꾸기 / 표시** 탭, 입력 기록(콤보 상자), 찾기 모드(일반·확장·정규 표현식) 구성.
  "현재 문서에서 모두 찾기", "열린 모든 문서에서 모두 찾기"는 아래 검색 결과 창에 결과를 모은다.
  **표시** 탭의 "모두 표시"는 일치 부분을 빨간 배경으로 칠한다.
- 인코딩 메뉴: 위쪽 "…로 인코딩"은 파일을 그 인코딩으로 다시 읽기(글자가 깨질 때), 아래쪽 "…로 변환"은 저장 형식 바꾸기.
- **이미지**: 붙여넣으면 이미지는 파일로 저장되고 본문에는 `![](images/image-20261218-103012.png)` 한 줄만 들어간다.
  편집기는 그 줄 아래에 이미지를 그려서 보여 줄 뿐이라 파일은 그대로 텍스트다 (마크다운 뷰어·GitHub에서도 이미지로 보임).
  - 저장한 문서: 문서와 같은 폴더의 `images/`에 저장
  - 아직 저장 안 한 문서(new 1 등): 세션 폴더의 `images/`에 두었다가, 처음 저장할 때 문서 옆 `images/`로 복사하고 링크를 상대 경로로 고친다
  - 경로 줄(`![](…)`)은 평소엔 숨겨지고 이미지만 보인다. 이미지를 클릭하거나 커서가 그 줄로 가면 경로가 나타난다 (고치거나 지울 때).
  - 링크 줄을 지우면 이미지도 안 보인다 (이미지 파일은 남는다). 보기 → 이미지 미리보기 로 끌 수 있다.
- 설정 메뉴에서 글꼴, 탭 크기, 다크 모드, 툴바 표시 등을 바꾼다.

Finder에서 파일 → 우클릭 → **다음으로 열기 → NotepadPlus**. 터미널에서는 `open -a NotepadPlus 파일명`.

## 기능

| 분류 | 기능 |
|---|---|
| 세션 | 종료해도 탭·저장 안 한 내용·커서 위치·활성 탭 복원, 30초마다 + 편집 후 1.5초 뒤 자동 백업 (비정상 종료 대비) |
| 탭 | 끌어서 순서 변경, 가운데 클릭/× 로 닫기, 빈 곳 더블클릭으로 새 탭, 우클릭 메뉴(다른 탭 닫기, 경로 복사, Finder에서 보기) |
| 인코딩 | UTF-8 / UTF-8 BOM / UTF-16 / **EUC-KR(CP949)** / Latin-1 자동 인식, 원래 인코딩·줄바꿈(CRLF/LF) 유지해서 저장, 변환 |
| 찾기 | 일반 / 확장(`\n \t`) / 정규식, 단어 단위, 대소문자, 위쪽으로, 선택 영역에서만, 개수 세기, 모두 찾기(검색 결과 창), 모두 표시, 모두 바꾸기(되돌리기 한 번), 열린 모든 문서에서 찾기/바꾸기 |
| 편집 | 자동 들여쓰기, 여러 줄 Tab/Shift+Tab, 줄 복제/삭제/이동, 주석 토글, 정렬·중복 제거·빈 줄 제거·줄 끝 공백 제거, 대/소문자, ⌥+드래그로 세로(블록) 선택 |
| 보기 | 툴바, 줄 번호(클릭하면 줄 선택), 현재 줄 강조, 같은 단어 강조(초록), 모든 문자 보기, 자동 줄 바꿈, 확대/축소, 글꼴, 항상 위에, 다크 모드 |
| 문법 강조 | Java, Kotlin, JS/TS, JSON, SQL, Python, Go, Rust, Swift, C/C++, C#, HTML/XML, CSS, YAML, INI/Properties/.env, Shell, Batch, Markdown, Dockerfile, Makefile, Diff, **Log** |
| 이미지 | 스크린샷·이미지 붙여넣기(⌘V)/이미지 파일 끌어다 놓기 → `images/`에 PNG 저장 + `![](images/…)` 줄 삽입, 그 줄 아래에 이미지 표시, 더블클릭하면 미리보기 앱으로 열기 |
| 기타 | 다른 프로그램이 파일을 바꾸면 자동으로 다시 읽기(로그 파일은 끝을 따라감), 큰 파일·바이너리 파일 열기 전 확인 |

## 단축키

| 기능 | 키 |
|---|---|
| 새 파일 / 열기 / 저장 / 다른 이름으로 / 모두 저장 | ⌘N(⌘T) / ⌘O / ⌘S / ⇧⌘S / ⌥⌘S |
| 탭 닫기 / 모든 탭 닫기 | ⌘W / ⌥⌘W |
| 다음·이전 탭 | ⌃Tab · ⌃⇧Tab, ⇧⌘] · ⇧⌘[, ⌘1–⌘9 |
| 찾기 / 바꾸기 / 표시 / 다음 / 이전 / 선택으로 찾기 | ⌘F / ⌥⌘F / ⌥⌘M / ⌘G / ⇧⌘G / ⌘E |
| 검색 결과 창 열기·닫기 | ⇧⌘F |
| 줄로 이동 | ⌘L |
| 줄 복제 / 줄 삭제 / 줄 위·아래로 이동 | ⌘D / ⇧⌘K / ⌃⌘↑ · ⌃⌘↓ |
| 주석 / 들여쓰기 / 내어쓰기 | ⌘/ / ⌘] / ⌘[ |
| 대문자 / 소문자 | ⇧⌘U / ⌘U |
| 확대 / 축소 / 원래 크기 | ⌘= / ⌘- / ⌘0 |
| 디스크에서 다시 읽기 | ⇧⌘R |
| 글꼴 | ⌘, |

## 세션 저장 위치

`~/Library/Application Support/NotepadPlus/`

- `session.json` — 열린 탭 목록
- `backup/<탭 ID>.txt` — 저장 안 한 내용 (UTF-8)

메뉴 **? → 세션/백업 폴더 열기** 로 바로 열 수 있다.

## 개발

```
Sources/EditorCore/    UI와 무관한 로직 (인코딩, 줄 인덱스, 세션, 검색, 줄 편집, 문법 규칙) — 단위 테스트 대상
Sources/NotepadPlus/   AppKit 화면 (창, 툴바, 탭, 편집 뷰, 줄 번호, 찾기 창, 검색 결과 창, 메뉴, 아이콘)
Tests/EditorCoreTests/ 단위 테스트
```

```bash
swift test                                           # 단위 테스트
swift build && .build/debug/NotepadPlus --selftest   # 실제 편집 뷰로 한글 조합·세션 복원·EUC-KR 저장 점검
.build/debug/NotepadPlus --session-dir /tmp/np-test  # 실사용 세션과 분리해서 실행
```

`swift test`가 `plugin for module 'TestingMacros' not found` 로 실패하면:

```bash
swift test -Xswiftc -plugin-path -Xswiftc "$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
```

### 새 버전 배포

```bash
scripts/release.sh 1.1.0
```

테스트·자체 점검 → 유니버설(arm64 + x86_64) 빌드 → `v1.1.0` 태그와 GitHub 릴리스(zip) →
[homebrew-tap](https://github.com/sasca37/homebrew-tap)의 `Casks/notepadplus.rb` 버전·sha256 갱신까지 한 번에 한다.
cask 원본은 `packaging/notepadplus.rb.template`.

### 구현 메모

- 편집기 내부 텍스트의 줄바꿈은 항상 LF. 파일을 열 때 통일하고, 저장할 때 원래 형식(CRLF 등)으로 되돌린다.
- 문법 강조·같은 단어 강조는 `NSLayoutManager`의 임시 속성(temporary attribute)으로만 그린다.
  텍스트 저장소를 건드리지 않으므로 되돌리기 기록과 한글 조합에 영향을 주지 않고, 조합 중에는 아예 적용을 미룬다.
- `keyDown`을 가로채지 않고 `insertNewline`/`insertTab` 같은 명령 메서드만 재정의해서 입력기(IME) 흐름을 그대로 둔다.
- 한글 글꼴로 대체되는 줄이 더 높아지지 않도록 줄 높이를 고정한다.
- 줄 아래 이미지는 레이아웃 매니저가 그 줄의 줄 조각 높이만 늘려서(글자 영역 높이는 그대로) 빈 곳에 그린다.
  텍스트 저장소에 첨부 문자를 넣지 않으므로 한글 조합·되돌리기·저장 형식에 영향이 없다.
  경로 글자 숨기기는 글리프 생성 단계에서 그 글자들을 null 글리프(폭 0, 안 그림)로 바꾸는 방식이고, 커서가 들어오고 나간 줄만 다시 만든다.
- `.build/debug/NotepadPlus --render 파일 출력.png` 로 화면 밖 창에 파일을 열어 그 모습을 PNG로 저장할 수 있다 (화면 확인용).
- 툴바·탭 아이콘은 Notepad++ 그림 파일을 쓰지 않고 코드로 직접 그리거나 SF Symbols를 쓴다 (`Icons.swift`).
- 색은 `Theme`(Settings.swift)에 모여 있다. 밝은 화면은 Notepad++ Default 테마 값, 다크 모드는 별도 값.
  키워드·연산자는 Notepad++처럼 굵게 보이도록 글자를 살짝 겹쳐 그린다 (텍스트 저장소의 글꼴은 그대로).
