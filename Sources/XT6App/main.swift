import AppKit
import FujiPTP
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 760),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 레시피와 백업은 빌드할 때 지정한 프로젝트 폴더에 둔다.
        let path = Bundle.main.object(forInfoDictionaryKey: "XT6DataDirectory") as? String ?? FileManager.default.currentDirectoryPath
        let model = Model(folder: URL(fileURLWithPath: path))
        window.title = "X-T6 레시피"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.contentView = NSHostingView(rootView: ContentView(model: model))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        snapshotIfRequested(model)
        selfTestIfRequested(model)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// 개발용: XT6_SELFTEST=7이면 앱의 버튼과 같은 경로로 읽기, 쓰기, 초기화, 되돌리기를 이어서 하고 끝낸다. 슬롯은 원래대로 돌아온다.
    private func selfTestIfRequested(_ model: Model) {
        guard let slot = ProcessInfo.processInfo.environment["XT6_SELFTEST"].flatMap(Int.init), (1...7).contains(slot) else { return }
        model.skipsConfirmation = true
        model.selection = model.files.first { $0.recipe.source != nil }?.id ?? model.selection
        var original: [SlotSnapshot] = [], failed = false, began = Date()
        var steps: [(String, () -> Void)] = [
            ("레시피 추가와 삭제", {
                let before = model.files, chosen = model.selection
                model.add(Recipe(name: "SELFTEST", filmSimulation: "provia"))
                let file = model.selection!
                let added = FileManager.default.fileExists(atPath: file.path) && model.files.count == before.count + 1
                model.deleteSelected()
                if !added || FileManager.default.fileExists(atPath: file.path) || model.files != before { failed = true; print("✘ 추가 또는 삭제가 되지 않음") }
                model.selection = chosen
            }),
            ("읽기 1", model.readCamera), ("읽기 2", { original = model.slots; model.readCamera() }), ("쓰기", { model.write(to: slot) }),
            ("되돌리기 1", model.undoLastWrite),
            ("초기화", { model.reset(slot: slot) }), ("되돌리기 2", model.undoLastWrite), ("읽기 3", model.readCamera),
        ]
        var current: String?
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            guard !model.busy else { return }
            if let current {
                print("\(model.isError ? "✘" : "✔") \(current) (\(String(format: "%.1f", Date().timeIntervalSince(began)))초): \(model.status)")
                failed = failed || model.isError
            }
            guard !steps.isEmpty, !failed else {
                let restored = !original.isEmpty && model.slots == original
                print(restored ? "✔ 모든 슬롯이 처음과 같음" : "✘ 슬롯이 처음과 다름")
                exit(failed || !restored ? 1 : 0)
            }
            let next = steps.removeFirst()
            current = next.0
            began = Date()
            next.1()
        }
    }

    /// 개발용: XT6_SNAPSHOT=경로를 주면 최근 백업의 슬롯으로 화면을 그려 PNG로 저장하고 끝낸다. 카메라에는 접근하지 않는다.
    /// XT6_THEME=light|dark, XT6_SELECT=레시피 이름, XT6_CLICK="x,y"(왼쪽 위 기준)를 함께 쓸 수 있다.
    private func snapshotIfRequested(_ model: Model) {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["XT6_SNAPSHOT"], let view = window.contentView else { return }
        if let theme = env["XT6_THEME"] { NSApp.appearance = NSAppearance(named: theme == "light" ? .aqua : .darkAqua) }
        model.selection = model.files.first { $0.recipe.name == env["XT6_SELECT"] }?.id ?? model.selection
        let backups = (try? FileManager.default.contentsOfDirectory(at: model.folder.appendingPathComponent("backups"), includingPropertiesForKeys: nil)) ?? []
        if let last = backups.filter({ $0.pathExtension == "json" }).max(by: { $0.path < $1.path }) {
            model.slots = (try? CameraBackup.load(last).slots) ?? []
        }
        let point = env["XT6_CLICK"]?.split(separator: ",").compactMap { Double($0) } ?? []
        Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { _ in
            guard point.count == 2 else { return }
            print("클릭 직전 키 창:", self.window.isKeyWindow, "앱 활성:", NSApp.isActive)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: point[0], y: view.bounds.height - point[1]), modifierFlags: [],
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: self.window.windowNumber,
                                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                event.map { NSApp.postEvent($0, atStart: false) }
            }
        }
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { _ in
            if env["XT6_CAPTURE"] == "window" {
                // 재질 효과까지 보려면 창을 그대로 찍는다. 화면 기록 권한이 필요하다.
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                task.arguments = ["-x", "-o", "-l", String(self.window.windowNumber), path]
                try? task.run()
                task.waitUntilExit()
                NSApp.terminate(nil)
            }
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            print("선택:", model.selected?.name ?? "없음")
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            NSApp.terminate(nil)
        }
    }
}

setvbuf(stdout, nil, _IOLBF, 0)
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
let menu = NSMenu()
let appItem = NSMenuItem(), editItem = NSMenuItem()
menu.items = [appItem, editItem]
appItem.submenu = NSMenu()
appItem.submenu?.addItem(withTitle: "종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
editItem.submenu = NSMenu(title: "편집")
for (title, action, key) in [("오려두기", "cut:", "x"), ("복사하기", "copy:", "c"), ("붙여넣기", "paste:", "v"), ("전체 선택", "selectAll:", "a")] {
    editItem.submenu?.addItem(withTitle: title, action: Selector((action)), keyEquivalent: key)
}
app.mainMenu = menu
app.run()
