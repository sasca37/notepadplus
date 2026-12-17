import AppKit
import EditorCore

/// 메뉴 막대. 항목 대부분은 target이 nil이라 응답 체인(편집 뷰 → 창 → MainWindowController)을 따라 처리된다.
enum MainMenu {
    private static func item(_ title: String, _ action: Selector?, _ key: String = "",
                             _ modifiers: NSEvent.ModifierFlags = .command, tag: Int = 0) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = modifiers
        i.tag = tag
        return i
    }

    private static func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let menu = NSMenu(title: title)
        items.forEach(menu.addItem)
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.submenu = menu
        return i
    }

    private static func arrow(_ key: Int) -> String {
        String(Character(UnicodeScalar(UInt16(key))!))
    }

    static func build(recentMenu: NSMenu, appDelegate: AppDelegate) -> NSMenu {
        let main = NSMenu()
        let appName = "NotepadPlus"

        // 앱
        let app = NSMenu(title: appName)
        app.addItem(item("\(appName) 정보", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""))
        app.addItem(.separator())
        let services = NSMenu(title: "서비스")
        NSApp.servicesMenu = services
        let servicesItem = NSMenuItem(title: "서비스", action: nil, keyEquivalent: "")
        servicesItem.submenu = services
        app.addItem(servicesItem)
        app.addItem(.separator())
        app.addItem(item("\(appName) 가리기", #selector(NSApplication.hide(_:)), "h"))
        app.addItem(item("기타 가리기", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        app.addItem(item("모두 보기", #selector(NSApplication.unhideAllApplications(_:))))
        app.addItem(.separator())
        app.addItem(item("\(appName) 종료", #selector(NSApplication.terminate(_:)), "q"))
        addTop(main, appName, app)

        // 파일 (Notepad++ 순서)
        let file = NSMenu(title: "파일")
        file.addItem(item("새 파일", #selector(MainWindowController.newDocument(_:)), "n"))
        file.addItem(item("열기…", #selector(MainWindowController.openDocument(_:)), "o"))
        file.addItem(submenu("포함 폴더 열기", [
            item("Finder", #selector(MainWindowController.revealInFinder(_:))),
        ]))
        file.addItem(item("디스크에서 다시 읽기", #selector(MainWindowController.reloadFromDisk(_:)), "r", [.command, .shift]))
        file.addItem(item("저장", #selector(MainWindowController.saveDocument(_:)), "s"))
        file.addItem(item("다른 이름으로 저장…", #selector(MainWindowController.saveDocumentAs(_:)), "s", [.command, .shift]))
        file.addItem(item("모두 저장", #selector(MainWindowController.saveAllDocuments(_:)), "s", [.command, .option]))
        file.addItem(.separator())
        file.addItem(item("닫기", #selector(MainWindowController.closeTab(_:)), "w"))
        file.addItem(item("모두 닫기", #selector(MainWindowController.closeAllTabs(_:)), "w", [.command, .option]))
        file.addItem(submenu("다중 닫기", [
            item("현재 문서 외 모두 닫기", #selector(MainWindowController.closeOtherTabs(_:))),
        ]))
        file.addItem(.separator())
        file.addItem(item("인쇄…", #selector(MainWindowController.printDocument(_:)), "p"))
        file.addItem(.separator())
        recentMenu.delegate = appDelegate
        let recentItem = NSMenuItem(title: "최근 파일", action: nil, keyEquivalent: "")
        recentItem.submenu = recentMenu
        file.addItem(recentItem)
        addTop(main, "파일", file)

        // 편집
        let edit = NSMenu(title: "편집")
        edit.addItem(item("실행 취소", Selector(("undo:")), "z"))
        edit.addItem(item("다시 실행", Selector(("redo:")), "z", [.command, .shift]))
        edit.addItem(.separator())
        edit.addItem(item("잘라내기", #selector(NSText.cut(_:)), "x"))
        edit.addItem(item("복사", #selector(NSText.copy(_:)), "c"))
        edit.addItem(item("붙여넣기", #selector(NSText.paste(_:)), "v"))
        edit.addItem(item("삭제", #selector(NSText.delete(_:))))
        edit.addItem(item("모두 선택", #selector(NSText.selectAll(_:)), "a"))
        edit.addItem(.separator())
        edit.addItem(submenu("클립보드에 복사", [
            item("전체 파일 경로를 클립보드에 복사", #selector(MainWindowController.copyFilePath(_:)), "c", [.command, .option, .shift]),
            item("파일 이름을 클립보드에 복사", #selector(MainWindowController.copyFileName(_:))),
            item("현재 디렉터리 경로를 클립보드에 복사", #selector(MainWindowController.copyDirectoryPath(_:))),
        ]))
        edit.addItem(submenu("들여쓰기", [
            item("들여쓰기 추가", #selector(MainWindowController.indentLines(_:)), "]"),
            item("들여쓰기 제거", #selector(MainWindowController.outdentLines(_:)), "["),
        ]))
        edit.addItem(submenu("대/소문자 변환", [
            item("대문자로", #selector(MainWindowController.makeUppercase(_:)), "u", [.command, .shift]),
            item("소문자로", #selector(MainWindowController.makeLowercase(_:)), "u"),
        ]))
        edit.addItem(submenu("줄 작업", [
            item("현재 줄 복제", #selector(MainWindowController.duplicateLine(_:)), "d"),
            item("현재 줄 삭제", #selector(MainWindowController.deleteLine(_:)), "k", [.command, .shift]),
            item("현재 줄 위로 이동", #selector(MainWindowController.moveLineUp(_:)), arrow(NSUpArrowFunctionKey), [.command, .control]),
            item("현재 줄 아래로 이동", #selector(MainWindowController.moveLineDown(_:)), arrow(NSDownArrowFunctionKey), [.command, .control]),
            .separator(),
            item("중복된 줄 제거", #selector(MainWindowController.transformLines(_:)), tag: 2),
            item("빈 줄 제거", #selector(MainWindowController.transformLines(_:)), tag: 3),
            item("줄 합치기", #selector(MainWindowController.transformLines(_:)), tag: 5),
            .separator(),
            item("사전순 오름차순 정렬", #selector(MainWindowController.transformLines(_:)), tag: 0),
            item("사전순 내림차순 정렬", #selector(MainWindowController.transformLines(_:)), tag: 1),
        ]))
        edit.addItem(submenu("주석/주석 해제", [
            item("줄 주석 전환", #selector(MainWindowController.toggleComment(_:)), "/"),
        ]))
        edit.addItem(submenu("공백 작업", [
            item("줄 끝 공백 제거", #selector(MainWindowController.transformLines(_:)), tag: 4),
        ]))
        edit.addItem(submenu("EOL 변환", [LineEnding.crlf, .lf, .cr].map { eol in
            let i = item("\(eol.displayName) 형식으로", #selector(MainWindowController.convertLineEnding(_:)))
            i.representedObject = eol.rawValue
            return i
        }))
        edit.addItem(.separator())
        edit.addItem(item("날짜/시간 삽입", #selector(MainWindowController.insertDateTime(_:))))
        addTop(main, "편집", edit)

        // 찾기
        let search = NSMenu(title: "찾기")
        search.addItem(item("찾기…", #selector(MainWindowController.showFind(_:)), "f"))
        search.addItem(item("다음 찾기", #selector(MainWindowController.findNextMatch(_:)), "g"))
        search.addItem(item("이전 찾기", #selector(MainWindowController.findPreviousMatch(_:)), "g", [.command, .shift]))
        search.addItem(item("바꾸기…", #selector(MainWindowController.showReplace(_:)), "f", [.command, .option]))
        search.addItem(item("선택한 내용으로 찾기", #selector(MainWindowController.useSelectionForFind(_:)), "e"))
        search.addItem(item("검색 결과 창", #selector(MainWindowController.toggleSearchResults(_:)), "f", [.command, .shift]))
        search.addItem(.separator())
        search.addItem(item("이동…", #selector(MainWindowController.goToLine(_:)), "l"))
        search.addItem(.separator())
        search.addItem(item("표시…", #selector(MainWindowController.showMark(_:)), "m", [.command, .option]))
        addTop(main, "찾기", search)

        // 보기
        let view = NSMenu(title: "보기")
        view.addItem(item("항상 위에", #selector(MainWindowController.toggleAlwaysOnTop(_:))))
        view.addItem(item("전체 화면 전환", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]))
        view.addItem(.separator())
        view.addItem(submenu("기호 보기", [
            item("모든 문자 보기", #selector(MainWindowController.toggleWhitespace(_:))),
        ]))
        view.addItem(submenu("확대/축소", [
            item("확대", #selector(MainWindowController.zoomIn(_:)), "="),
            item("축소", #selector(MainWindowController.zoomOut(_:)), "-"),
            item("기본 크기로", #selector(MainWindowController.zoomReset(_:)), "0"),
        ]))
        view.addItem(submenu("탭", [
            item("다음 탭", #selector(MainWindowController.selectNextTab(_:)), "]", [.command, .shift]),
            item("이전 탭", #selector(MainWindowController.selectPreviousTab(_:)), "[", [.command, .shift]),
            .separator(),
        ] + (1...9).map {
            item($0 == 9 ? "마지막 탭" : "\($0)번째 탭", #selector(MainWindowController.selectTabByNumber(_:)), "\($0)", tag: $0)
        }))
        view.addItem(item("자동 줄 바꿈", #selector(MainWindowController.toggleWordWrap(_:))))
        view.addItem(item("이미지 미리보기", #selector(MainWindowController.toggleImages(_:))))
        view.addItem(.separator())
        view.addItem(item("툴바", #selector(MainWindowController.toggleToolbar(_:))))
        addTop(main, "보기", view)

        // 인코딩 (상태 표시줄의 인코딩 메뉴와 같은 구성)
        let encoding = NSMenu(title: "인코딩")
        for enc in FileEncoding.allCases {
            let i = item("\(enc.menuNameWithParticle) 인코딩", #selector(MainWindowController.encodeIn(_:)))
            i.representedObject = enc.rawValue
            encoding.addItem(i)
        }
        encoding.addItem(.separator())
        for enc in FileEncoding.allCases {
            let i = item("\(enc.menuNameWithParticle) 변환", #selector(MainWindowController.convertEncoding(_:)))
            i.representedObject = enc.rawValue
            encoding.addItem(i)
        }
        addTop(main, "인코딩", encoding)

        // 언어
        let language = NSMenu(title: "언어")
        for (n, lang) in Languages.all.enumerated() {
            let i = item(lang.name, #selector(MainWindowController.selectLanguage(_:)))
            i.representedObject = lang.id
            language.addItem(i)
            if n == 0 { language.addItem(.separator()) }
        }
        addTop(main, "언어", language)

        // 설정
        let settings = NSMenu(title: "설정")
        settings.addItem(item("글꼴…", #selector(MainWindowController.chooseFont(_:)), ","))
        settings.addItem(item("기본 글꼴 (Courier New)", #selector(MainWindowController.resetFont(_:))))
        settings.addItem(.separator())
        settings.addItem(submenu("탭 크기", [2, 4, 8].map {
            item("\($0)칸", #selector(MainWindowController.setTabWidth(_:)), tag: $0)
        }))
        settings.addItem(item("탭 대신 공백 사용", #selector(MainWindowController.toggleInsertSpaces(_:))))
        settings.addItem(.separator())
        settings.addItem(item("줄 번호 표시", #selector(MainWindowController.toggleLineNumbers(_:))))
        settings.addItem(item("현재 줄 강조", #selector(MainWindowController.toggleCurrentLineHighlight(_:))))
        settings.addItem(item("같은 단어 강조 (스마트 강조)", #selector(MainWindowController.toggleSmartHighlight(_:))))
        settings.addItem(.separator())
        settings.addItem(item("다크 모드", #selector(MainWindowController.toggleDarkMode(_:))))
        addTop(main, "설정", settings)

        // 창
        let window = NSMenu(title: "창")
        window.addItem(item("최소화", #selector(NSWindow.performMiniaturize(_:)), "m"))
        window.addItem(item("확대/축소", #selector(NSWindow.performZoom(_:))))
        window.addItem(.separator())
        window.addItem(item("모두 앞으로 가져오기", #selector(NSApplication.arrangeInFront(_:))))
        NSApp.windowsMenu = window
        addTop(main, "창", window)

        // ?
        let help = NSMenu(title: "?")
        let sessionFolder = item("세션/백업 폴더 열기", #selector(AppDelegate.openSessionFolder(_:)))
        sessionFolder.target = appDelegate
        help.addItem(sessionFolder)
        NSApp.helpMenu = help
        addTop(main, "?", help)

        return main
    }

    private static func addTop(_ main: NSMenu, _ title: String, _ menu: NSMenu) {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.submenu = menu
        main.addItem(i)
    }
}
