import AppKit
import EditorCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private(set) var controller: MainWindowController!
    private let recentMenu = NSMenu(title: "최근 파일")
    private var keyMonitor: Any?

    func applicationWillFinishLaunching(_ notification: Notification) {
        Settings.shared.applyAppearance()
        controller = MainWindowController(store: SessionStore(directory: Self.sessionDirectory))
        NSApp.mainMenu = MainMenu.build(recentMenu: recentMenu, appDelegate: self)
        controller.restoreSession()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        installKeyMonitor()
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Finder에서 "다음으로 열기", 파일을 Dock 아이콘에 끌어다 놓기, `open -a NotepadPlus 파일` 등
    func application(_ sender: NSApplication, open urls: [URL]) {
        controller.open(urls: urls)
        controller.showWindow(nil)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Notepad++처럼 저장 여부를 묻지 않고, 열린 탭과 저장 안 한 내용을 그대로 기억해 둔다.
        controller.saveSession(synchronously: true)
        return .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in self?.controller.checkExternalChanges() }
    }

    func applicationWillResignActive(_ notification: Notification) {
        controller.saveSession()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { controller.showWindow(nil) }
        return true
    }

    /// ⌃Tab / ⌃⇧Tab 으로 탭 전환 (편집 뷰가 탭 키를 먹기 전에 가로챈다)
    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard event.keyCode == 48, flags.contains(.control), !flags.contains(.command), !flags.contains(.option),
                  let c = self?.controller, NSApp.keyWindow === c.window else { return event }
            flags.contains(.shift) ? c.selectPreviousTab(nil) : c.selectNextTab(nil)
            return nil
        }
    }

    // MARK: - 최근 파일 메뉴

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === recentMenu else { return }
        menu.removeAllItems()
        let recent = Settings.shared.recentFiles
        for path in recent {
            let item = NSMenuItem(title: (path as NSString).lastPathComponent,
                                  action: #selector(MainWindowController.openRecent(_:)), keyEquivalent: "")
            item.representedObject = path
            item.toolTip = path
            item.target = controller
            menu.addItem(item)
        }
        if !recent.isEmpty { menu.addItem(.separator()) }
        let clear = NSMenuItem(title: "목록 지우기", action: #selector(MainWindowController.clearRecent(_:)), keyEquivalent: "")
        clear.target = controller
        clear.isEnabled = !recent.isEmpty
        menu.addItem(clear)
    }

    /// 기본은 ~/Library/Application Support/NotepadPlus. 테스트할 때는 `--session-dir 경로` 로 바꿀 수 있다.
    static var sessionDirectory: URL {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--session-dir"), i + 1 < args.count {
            return URL(fileURLWithPath: args[i + 1], isDirectory: true)
        }
        return SessionStore.defaultDirectory
    }

    @objc func openSessionFolder(_ sender: Any?) {
        let dir = Self.sessionDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }
}
