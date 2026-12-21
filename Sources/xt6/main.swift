import Foundation
import FujiPTP

setvbuf(stdout, nil, _IOLBF, 0)

func show(_ data: Data) -> String {
    let raw = data.map { String(format: "%02X", $0) }.joined(separator: " ")
    guard data.count == 2 else { return raw }
    let v = UInt16(data[data.startIndex]) | UInt16(data[data.startIndex + 1]) << 8
    return "\(raw)  (0x\(hex(v)), \(Int16(bitPattern: v)))"
}

func attempt(_ body: () throws -> String) -> String {
    do { return try body() } catch { return "✗ \(error)" }
}

/// 아무것도 쓰지 않고 카메라 정보와 현재 커서가 가리키는 슬롯만 읽는다.
func probe(_ cam: CameraConnection) throws {
    let info = try cam.deviceInfo()
    print("모델 \(info.model), 펌웨어 \(info.firmware)")
    print("지원 명령: \(info.operations.map(hex).joined(separator: " "))")
    print("지원 속성(\(info.properties.count)): \(info.properties.map(hex).joined(separator: " "))")
    print("연결 모드 D16E: " + attempt { show(try cam.read(Slot.mode)) })
    print("슬롯 커서 D18C: " + attempt { show(try cam.read(Slot.cursor)) })
    print("이름 D18D: " + attempt { var r = Reader(try cam.read(Slot.name)); return "\"\(try r.string())\"" })
    for f in Slot.fields { print("\(hex(f.code)) \(f.label): " + attempt { show(try cam.read(f.code)) }) }
    print("설명자 D192: " + attempt { show(try cam.describe(0xD192)) })
}

/// 슬롯을 표로 출력한다. 열은 C1~C7, 값은 16진수 원본이다.
func printTable(_ slots: [SlotSnapshot]) {
    func pad(_ s: String, _ n: Int) -> String { s.padding(toLength: n, withPad: " ", startingAt: 0) }
    print(pad("", 30) + slots.map { pad("C\($0.slot)", 8) }.joined())
    for f in Slot.fields {
        let row = slots.map { s in pad(s.value(f.code).map { "\(Int16(bitPattern: $0))" } ?? s.values[hex(f.code)] ?? "-", 8) }
        print(pad("\(hex(f.code)) \(f.label)", 30) + row.joined())
    }
    for s in slots { print("C\(s.slot) 이름: \"\(s.name)\"") }
}

let backupsDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("backups")

func backup(_ cam: CameraConnection) throws -> CameraBackup {
    let backup = try cam.readSlots()
    print("백업 저장: \(try backup.save(in: backupsDirectory).path)")
    return backup
}

func printPlan(_ writes: [PropertyWrite]) {
    for w in writes {
        let text = w.code == Slot.name ? w.value.hexString : show(w.value)
        print("  \(hex(w.code)) \(w.label.padding(toLength: 20, withPad: " ", startingAt: 0)) \(text)")
    }
}

func apply(_ writes: [PropertyWrite], slot: Int, acceptsUntested: Bool, _ cam: CameraConnection) throws {
    let report: WriteReport
    do {
        let result = try cam.write(writes, to: slot, backupsIn: backupsDirectory) { firmware in
            print("경고: 펌웨어 \(firmware)에서는 아직 시험하지 않았습니다." + (acceptsUntested ? "" : " 그래도 쓰려면 --untested-firmware를 붙이세요."))
            return acceptsUntested
        }
        print("쓰기 전 백업: \(result.backup.path)")
        report = result.report
    } catch let failure as WriteFailure {
        // 되돌리다 실패했다면 방금 만든 백업은 이미 어긋난 상태이므로, 처음에 고른 백업을 다시 쓴다.
        let good = args[0] == "restore" ? args[1] : failure.backup.path
        print("쓰기 전 백업: \(failure.backup.path)")
        print("C\(slot)이(가) 일부만 바뀌었을 수 있습니다. 되돌리려면:")
        print("  xt6 restore \"\(good)\" --slot \(slot) --write" + (acceptsUntested ? " --untested-firmware" : ""))
        throw failure.cause
    }
    report.sideEffects.forEach { print("참고, 쓰지 않은 항목이 바뀜: \($0)") }
    report.mismatches.forEach { print("불일치: \($0)") }
    if !report.otherSlotsChanged.isEmpty { print("다른 슬롯이 바뀜: \(report.otherSlotsChanged.map { "C\($0)" }.joined(separator: ", "))") }
    guard report.isClean else { throw PTPError.malformed("쓰기 후 확인 실패. 위의 백업 파일로 restore 하세요") }
    print("C\(slot): \(writes.count)개 항목을 쓰고 모두 다시 읽어 확인했습니다. 다른 슬롯은 그대로입니다.")
}

let usage = """
사용법:
  xt6 probe                                   카메라 정보와 속성 읽기
  xt6 backup                                  C1~C7을 읽어 backups/에 저장
  xt6 settings                                카메라 설정 파일을 backups/에 저장 (개인정보 포함)
  xt6 raw <속성코드...>                       속성 값 읽기
  xt6 import <레시피 페이지 주소>               fujistyleapp.com 레시피를 recipes/에 저장
  xt6 load <레시피.json> --slot N [--write]    레시피를 CN에 쓰기 (--write가 없으면 계획만 출력)
  xt6 reset --slot N [--write]                CN의 이름을 비우고 기본값으로 초기화
  xt6 restore <백업.json> --slot N [--write]   백업에서 CN 되돌리기
시험하지 않은 펌웨어의 카메라에 쓰려면 --write와 함께 --untested-firmware를 붙입니다.
"""

func fail(_ message: String, _ code: Int32) -> Never { print(message); exit(code) }

let args = Array(CommandLine.arguments.dropFirst())
let cam = CameraConnection()
cam.trace = args.contains("--trace")
do {
    var pending: (writes: [PropertyWrite], slot: Int)?
    switch args.first {
    case "probe", "backup", "settings", "raw": break
    case "import":
        guard args.count >= 2 else { fail(usage, 2) }
        var result: Result<Recipe, Error>?
        let done = DispatchSemaphore(value: 0)
        FujistyleImport.fetch(try FujistyleImport.pageURL(args[1])) { result = $0; done.signal() }
        done.wait()
        let recipe = try result!.get()
        let url = try recipe.saveNew(in: backupsDirectory.deletingLastPathComponent().appendingPathComponent("recipes"))
        print(String(decoding: try recipe.encoded(), as: UTF8.self))
        fail("저장: \(url.path)", 0)
    case "load", "restore", "reset":
        guard args.count >= (args[0] == "reset" ? 3 : 4), let i = args.firstIndex(of: "--slot"), i + 1 < args.count,
              let slot = Int(args[i + 1]), (1...Slot.count).contains(slot) else { fail(usage, 2) }
        let file = URL(fileURLWithPath: args[1])
        let writes = args[0] == "reset" ? try SlotWriter.resetWrites() : args[0] == "load"
            ? try Recipe.parse(Data(contentsOf: file)).writes()
            : try SlotWriter.restoreWrites(try CameraBackup.load(file).slotToRestore(slot))
        print("C\(slot)에 쓸 항목:")
        printPlan(writes)
        guard args.contains("--write") else { fail("계획만 출력했습니다. 실제로 쓰려면 --write를 붙이세요.", 0) }
        pending = (writes, slot)
    default: fail(usage, 2)
    }

    try cam.open()
    defer { cam.close() }
    if let pending {
        try apply(pending.writes, slot: pending.slot, acceptsUntested: args.contains("--untested-firmware"), cam)
    } else if args[0] == "probe" {
        try probe(cam)
    } else if args[0] == "backup" {
        printTable(try backup(cam).slots)
    } else if args[0] == "settings" {
        let data = try cam.settingsFile()
        let dir = backupsDirectory
        let url = dir.appendingPathComponent("settings-\(Int(Date().timeIntervalSince1970)).dat")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try data.write(to: url, options: .withoutOverwriting)
        print("설정 파일 저장: \(url.path) (\(data.count)B)")
    } else {
        for code in args.dropFirst().compactMap({ UInt16($0, radix: 16) }) {
            print("\(hex(code)): " + attempt { show(try cam.read(code)) })
        }
    }
} catch {
    fail("오류: \(error)", 1)
}
