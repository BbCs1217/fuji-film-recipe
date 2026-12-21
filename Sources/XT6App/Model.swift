import AppKit
import FujiPTP

struct RecipeFile: Identifiable, Equatable {
    let url: URL
    var recipe: Recipe
    var id: URL { url }
}

final class Model: ObservableObject {
    @Published var files: [RecipeFile] = []
    @Published var selection: URL?
    @Published var slots: [SlotSnapshot] = []
    @Published var status = ""
    @Published var isError = false
    @Published var busy = false
    /// 마지막 쓰기 직전의 슬롯. '되돌리기'에 쓴다.
    @Published var undo: SlotSnapshot?
    /// 마지막으로 연결한 카메라의 펌웨어. 시험하지 않은 버전이면 쓰기 전 확인 창에서 알린다.
    private var firmware: String?

    let folder: URL
    /// 앱이 켜져 있는 동안 하나만 쓴다 (CameraConnection 설명 참고).
    private let camera = CameraConnection()
    private var recipesFolder: URL { folder.appendingPathComponent("recipes") }
    private var backupsFolder: URL { folder.appendingPathComponent("backups") }

    init(folder: URL) {
        self.folder = folder
        reload()
    }

    // MARK: 레시피 파일

    var selected: Recipe? {
        get { files.first { $0.id == selection }?.recipe }
        set {
            guard let newValue, let i = files.firstIndex(where: { $0.id == selection }), files[i].recipe != newValue else { return }
            files[i].recipe = newValue
            save(files[i])
        }
    }

    /// 이 레시피와 설정이 똑같은 슬롯. 출처나 메모는 비교하지 않는다.
    func slotsHolding(_ recipe: Recipe) -> [Int] {
        guard let writes = try? recipe.writes() else { return [] }
        return slots.filter { slot in (try? Recipe(slot).writes()) == writes }.map(\.slot)
    }

    /// 지금 레시피를 카메라에 쓸 수 없다면 그 이유.
    var problem: String? {
        guard let selected else { return nil }
        do { _ = try selected.writes(); return nil } catch { return "\(error)" }
    }

    func reload() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: recipesFolder, includingPropertiesForKeys: nil)) ?? []
        var broken: [String] = []
        files = urls.filter { $0.pathExtension == "json" }.compactMap { url in
            do { return RecipeFile(url: url, recipe: try Recipe.parse(Data(contentsOf: url))) } catch {
                broken.append("\(url.lastPathComponent): \(error)")
                return nil
            }
        }.sorted { $0.recipe.name.localizedStandardCompare($1.recipe.name) == .orderedAscending }
        if !broken.isEmpty { report("읽지 못한 레시피 — " + broken.joined(separator: " / "), error: true) }
        if !files.contains(where: { $0.id == selection }) { selection = files.first?.id }
    }

    func add(_ recipe: Recipe) {
        do {
            let url = try recipe.saveNew(in: recipesFolder)
            files.append(RecipeFile(url: url, recipe: recipe))
            selection = url
        } catch { report("저장 실패: \(error.localizedDescription)", error: true) }
    }

    private func save(_ file: RecipeFile) {
        do { try file.recipe.encoded().write(to: file.url, options: .atomic) } catch {
            report("저장 실패: \(error.localizedDescription)", error: true)
        }
    }

    /// 고른 레시피 파일을 휴지통으로 보낸다. 카메라 슬롯에는 영향이 없다.
    func deleteSelected() {
        guard let i = files.firstIndex(where: { $0.id == selection }) else { return }
        let file = files[i]
        guard confirm("\"\(file.recipe.name)\" 레시피를 삭제할까요?", "파일을 휴지통으로 옮깁니다. 카메라 슬롯에 넣은 내용은 그대로입니다.", "삭제") else { return }
        do {
            try FileManager.default.trashItem(at: file.url, resultingItemURL: nil)
            files.remove(at: i)
            selection = files.isEmpty ? nil : files[min(i, files.count - 1)].id
            report("\"\(file.recipe.name)\"을(를) 휴지통으로 옮겼습니다.")
        } catch { report("삭제 실패: \(error.localizedDescription)", error: true) }
    }

    /// fujistyleapp.com 레시피 주소를 물어보고 가져온다. 클립보드에 주소가 있으면 미리 채운다.
    func importFromWeb() {
        let alert = NSAlert()
        alert.messageText = "웹 레시피 가져오기"
        alert.informativeText = "fujistyleapp.com의 레시피 페이지 주소를 넣으세요."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 24))
        field.placeholderString = "https://www.fujistyleapp.com/ko/fujifilm-recipes/…"
        if let clip = NSPasteboard.general.string(forType: .string), let url = try? FujistyleImport.pageURL(clip) { field.stringValue = url.absoluteString }
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "가져오기")
        alert.addButton(withTitle: "취소")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let url = try FujistyleImport.pageURL(field.stringValue)
            if let existing = files.first(where: { $0.recipe.source == url.absoluteString }) {
                selection = existing.id
                return report("이미 가져온 레시피입니다: \(existing.recipe.name)")
            }
            report("레시피를 가져오는 중…")
            FujistyleImport.fetch(url) { result in
                DispatchQueue.main.async {
                    switch result {
                    case .success(let recipe):
                        self.report("\"\(recipe.name)\"을(를) 가져왔습니다.")
                        self.add(recipe)
                    case .failure(let error): self.report("\(error)", error: true)
                    }
                }
            }
        } catch { report("\(error)", error: true) }
    }

    // MARK: 카메라

    func readCamera() {
        run("카메라를 읽는 중…") { cam in
            let state = try cam.readSlots()
            self.slots = state.slots
            self.firmware = state.firmware
            return "\(state.model) 펌웨어 \(state.firmware) 연결됨"
        }
    }

    func write(to slot: Int) {
        guard let recipe = selected, !busy else { return }
        let old = slots.first { $0.slot == slot }?.name ?? ""
        guard confirmWrite("C\(slot)에 \"\(recipe.name)\"을(를) 쓸까요?",
                           old.isEmpty ? "쓰기 전에 C1~C7 전체를 백업합니다." : "지금 들어 있는 \"\(old)\"을(를) 덮어씁니다. 쓰기 전에 C1~C7 전체를 백업합니다.",
                           "쓰기") else { return }
        runWrite("C\(slot)에 쓰는 중… 케이블을 뽑지 마세요.", recipe.writes, to: slot, done: "\"\(recipe.name)\"을(를) C\(slot)에 쓰고 확인했습니다.")
    }

    func reset(slot: Int) {
        guard !busy else { return }
        let old = slots.first { $0.slot == slot }?.name ?? ""
        guard confirmWrite("C\(slot)을(를) 초기화할까요?",
                           (old.isEmpty ? "" : "지금 들어 있는 \"\(old)\"이(가) 지워집니다. ") + "이름을 비우고 레시피 항목을 모두 기본값으로 돌립니다. 그 전에 C1~C7 전체를 백업합니다.",
                           "초기화") else { return }
        runWrite("C\(slot)을(를) 초기화하는 중… 케이블을 뽑지 마세요.", SlotWriter.resetWrites, to: slot, done: "C\(slot)을(를) 초기화했습니다.")
    }

    func undoLastWrite() {
        guard let undo, !busy, confirmWrite("C\(undo.slot)을(를) 마지막 쓰기 전으로 되돌릴까요?", "빈 슬롯이었다면 기본값이 든 이름 없는 슬롯이 됩니다.", "되돌리기") else { return }
        runWrite("C\(undo.slot)을(를) 되돌리는 중… 케이블을 뽑지 마세요.", { try SlotWriter.restoreWrites(undo) }, to: undo.slot,
                 undoing: true, done: "C\(undo.slot)을(를) 되돌렸습니다.")
    }

    func importSlot(_ slot: SlotSnapshot) {
        do {
            var recipe = try Recipe(slot)
            if recipe.name.isEmpty { recipe.name = "C\(slot.slot)" }
            add(recipe)
            report("C\(slot.slot)을(를) 레시피로 가져왔습니다.")
        } catch { report("\(error)", error: true) }
    }

    /// 쓰고 나서 되돌리기를 준비한다. 쓰다가 실패해도 슬롯이 일부 바뀌었을 수 있으므로 마찬가지다.
    /// `undoing`이면 끝까지 성공했을 때만 `undo`를 비운다. 실패하면 처음 상태로 다시 되돌릴 수 있게 남겨 둔다.
    private func runWrite(_ label: String, _ writes: @escaping () throws -> [PropertyWrite], to slot: Int, undoing: Bool = false, done: String) {
        run(label) { cam in
            let result: (before: CameraBackup, backup: URL, report: WriteReport)
            do {
                result = try cam.write(writes(), to: slot, backupsIn: self.backupsFolder) { firmware in
                    // 확인 창에서 알린 펌웨어일 때만 쓴다. 그 사이 카메라가 바뀌었다면 멈추고, 다음 확인 창에서 알린다.
                    defer { self.firmware = firmware }
                    return firmware == self.firmware
                }
            } catch let failure as WriteFailure {
                if !undoing { self.undo = failure.before.slots[slot - 1] }
                self.slots = (try? cam.readSlots().slots) ?? []
                throw failure
            }
            self.slots = result.report.after
            if !undoing { self.undo = result.before.slots[slot - 1] }
            guard result.report.isClean else {
                let others = result.report.otherSlotsChanged.map { "C\($0) 변경됨" }
                throw PTPError.malformed("쓰기 후 확인 실패 — " + (result.report.mismatches + others).joined(separator: ", ") + ". 백업: \(result.backup.lastPathComponent)")
            }
            if undoing { self.undo = nil }
            return done
        }
    }

    private func run(_ label: String, _ work: @escaping (CameraConnection) throws -> String) {
        guard !busy else { return }
        busy = true
        report(label)
        // CameraConnection은 메인 런루프를 돌리며 응답을 기다린다. GCD나 Task 안에서 부르면 응답이 막히므로 타이머로 시작한다.
        Timer.scheduledTimer(withTimeInterval: 0.05, repeats: false) { _ in
            let cam = self.camera
            do {
                defer { cam.close() }
                try cam.open()
                self.report(try work(cam))
            } catch { self.report("\(error)", error: true) }
            self.busy = false
        }
    }

    private func report(_ text: String, error: Bool = false) { status = text; isError = error }

    /// 자가 시험에서는 확인 창을 건너뛴다.
    var skipsConfirmation = false

    /// 카메라에 쓰기 전의 확인 창. 시험하지 않은 펌웨어면 경고를 붙인다.
    private func confirmWrite(_ title: String, _ detail: String, _ action: String) -> Bool {
        let untested = firmware.flatMap { CameraConnection.testedFirmware.contains($0) ? nil : $0 }
        return confirm(title, detail + (untested.map { "\n\n주의: 이 앱은 펌웨어 \($0)에서 아직 시험하지 않았습니다. 값이 다르게 들어갈 수 있습니다." } ?? ""), action)
    }

    private func confirm(_ title: String, _ detail: String, _ action: String) -> Bool {
        if skipsConfirmation { return true }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: "취소")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
