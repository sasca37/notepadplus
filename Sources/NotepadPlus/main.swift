import AppKit

if CommandLine.arguments.contains("--selftest") {
    exit(SelfTest.run())
}

// 개발용: 파일을 화면 밖 창에 열어 그 모습을 PNG로 저장 (--render 입력파일 출력.png)
if let i = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.count > i + 2 {
    let caret = CommandLine.arguments.count > i + 3 ? Int(CommandLine.arguments[i + 3]) : nil
    exit(SelfTest.render(file: URL(fileURLWithPath: CommandLine.arguments[i + 1]),
                         to: URL(fileURLWithPath: CommandLine.arguments[i + 2]), caret: caret))
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
app.setActivationPolicy(.regular)
app.run()
