import Foundation
import Testing
@testable import FujiPTP

/// 2026-12-21 X-T6 1.00에서 읽은 초기 상태와, 문서로 알려진 거부 규칙을 흉내 낸 카메라.
final class FakeXT6: PropertyPort {
    var cursor = 1
    var cursorWritten = false
    var ignoreWrites: Set<UInt16> = []
    var refuseWrites: Set<UInt16> = []
    var created: Set<Int> = []
    var slots: [[UInt16: Data]]
    let live: [UInt16: Data]

    static func u16(_ v: UInt16) -> Data { PropertyWrite(0, v).value }

    init() {
        var base: [UInt16: Data] = [Slot.name: Data([1, 0, 0])]
        let values: [UInt16: UInt16] = [
            0xD18E: 7, 0xD18F: 2, 0xD190: 100, 0xD192: 1, 0xD195: 6, 0xD196: 1, 0xD197: 1, 0xD198: 1, 0xD199: 2,
            0xD19C: 10000, 0xD1A1: 0x2000, 0xD1A3: 1, 0xD1A4: 1, 0xD1A9: 2, 0xD1AA: 2, 0xD1AB: 2,
        ]
        for f in Slot.fields { base[f.code] = Self.u16(values[f.code] ?? 0) }
        slots = Array(repeating: base, count: 7)
        base[0xD192] = Self.u16(21)
        base[0xD18F] = Self.u16(4)
        live = base
    }

    func read(_ p: UInt16) throws -> Data {
        if p == Slot.cursor { return Self.u16(UInt16(cursor)) }
        guard let v = (cursorWritten ? slots[cursor - 1] : live)[p] else { throw PTPError.response(0x200A, hex(p)) }
        return v
    }

    func settle(_ seconds: TimeInterval) {}

    func write(_ p: UInt16, _ value: Data) throws {
        if p == Slot.cursor { cursor = Int(value[0]); cursorWritten = true; return }
        let s = slots[cursor - 1]
        guard s[p] != nil, !refuseWrites.contains(p) else { throw PTPError.response(0x200A, hex(p)) }
        let mono = Codes.monochrome.contains(UInt16(s[0xD192]![0]))
        if (p == 0xD19F && mono) || ((p == 0xD193 || p == 0xD194) && !mono) || (p == 0xD19C && s[0xD199] != Self.u16(0x8007)) {
            throw PTPError.response(0x201C, hex(p))
        }
        if ignoreWrites.contains(p) { return }
        // 빈 슬롯에 처음 쓰면 화질은 현재 촬영 설정에서 가져온다 (실제 X-T6에서 관찰).
        if created.insert(cursor).inserted { slots[cursor - 1][0xD18F] = live[0xD18F] }
        slots[cursor - 1][p] = p == 0xD195 && value == Self.u16(1) ? Self.u16(6) : value
    }
}

func recipe(_ json: String) throws -> Recipe { try Recipe.parse(Data(json.utf8)) }
let full = """
{"name":"T","filmSimulation":"forte-chrome","grain":"strong-large","whiteBalance":"5600K","whiteBalanceShift":{"red":2,"blue":-3},
 "dynamicRange":200,"highlight":-1.5,"shadow":0.5,"color":-2,"highISONR":-4,"clarity":3}
"""

@Test func encodesValues() throws {
    let w = Dictionary(uniqueKeysWithValues: try recipe(full).writes().map { ($0.code, $0.value.hexString) })
    #expect(w[0xD192] == "1500")
    #expect(w[0xD19C] == "E015")
    #expect(w[0xD19B] == "FDFF")
    #expect(w[0xD19D] == "F1FF")
    #expect(w[0xD19E] == "0500")
    #expect(w[0xD19F] == "ECFF")
    #expect(w[0xD1A1] == "0080")
    #expect(w[Slot.name] == "0254000000")
    #expect(w[0xD191] == nil)
}

@Test func onlyWritesAllowedProperties() throws {
    for film in Codes.filmSimulation.keys {
        let codes = Set(try recipe(#"{"name":"T","filmSimulation":"\#(film)"}"#).writes().map(\.code))
        #expect(codes.isSubset(of: SlotWriter.writable))
    }
}

@Test(arguments: [
    #"{"name":"T","filmSimulation":"kodak"}"#, #"{"name":"T","filmSimulation":"provia","colour":2}"#,
    #"{"name":"T","filmSimulation":"provia","highlight":0.3}"#, #"{"name":"T","filmSimulation":"provia","highlight":4.5}"#,
    #"{"name":"T","filmSimulation":"provia","whiteBalance":"99999K"}"#, #"{"name":"T","filmSimulation":"acros","color":1}"#,
    #"{"name":"한글","filmSimulation":"provia"}"#, #"{"name":"T","filmSimulation":"provia","dynamicRange":300}"#,
])
func rejectsBadRecipes(_ json: String) {
    #expect(throws: (any Error).self) { try recipe(json).writes() }
}

@Test func snapshotReadsSlotsNotLiveSettings() throws {
    let cam = FakeXT6()
    #expect(try cam.readU16(0xD192) == 21)
    #expect(try cam.snapshotAll().allSatisfy { $0.value(0xD192) == 1 })
}

@Test func writesVerifiesAndRestores() throws {
    let cam = FakeXT6()
    let before = try cam.snapshotAll()
    let report = try SlotWriter.apply(try recipe(full).writes(), to: 7, on: cam, before: before)
    #expect(report.isClean)
    #expect(report.sideEffects == ["imageQuality: 0200 → 0400"])
    #expect(cam.cursor == 1)
    #expect(try cam.snapshotAll()[6].name == "T")

    let now = try cam.snapshotAll()
    let undo = try SlotWriter.apply(try SlotWriter.restoreWrites(before[6]), to: 7, on: cam, before: now)
    #expect(undo.isClean)
    // 화질은 쓰지 않는 항목이라 슬롯이 만들어질 때의 값으로 남는다.
    var expected = before
    expected[6].values["D18F"] = "0400"
    #expect(try cam.snapshotAll() == expected)
}

@Test func monochromeRecipeIsAccepted() throws {
    let cam = FakeXT6()
    let r = try recipe(#"{"name":"BW","filmSimulation":"acros-r","monochromaticColor":{"warmCool":2,"magentaGreen":-1}}"#)
    #expect(try SlotWriter.apply(try r.writes(), to: 3, on: cam, before: try cam.snapshotAll()).isClean)
}

@Test func reportsValuesTheCameraSilentlyDropped() throws {
    let cam = FakeXT6()
    cam.ignoreWrites = [0xD1A2]
    let report = try SlotWriter.apply(try recipe(full).writes(), to: 7, on: cam, before: try cam.snapshotAll())
    #expect(report.mismatches.count == 1 && !report.isClean)
}

@Test func stopsAtFirstRefusal() throws {
    let cam = FakeXT6()
    let before = try cam.snapshotAll()
    let bad = [PropertyWrite(0xD190, 200), PropertyWrite(0xD191, 0), PropertyWrite(0xD192, 5)]
    #expect(throws: PartialWriteError.self) { try SlotWriter.apply(bad, to: 7, on: cam, before: before) }
    #expect(cam.slots[6][0xD192] == FakeXT6.u16(1))
    #expect(cam.cursor == 1)
}

@Test func partialWriteCanBeRestored() throws {
    let cam = FakeXT6()
    let before = try SlotWriter.apply(try recipe(#"{"name":"OLD","filmSimulation":"velvia","color":2}"#).writes(), to: 7, on: cam, before: try cam.snapshotAll()).after
    cam.refuseWrites = [0xD19D]
    #expect(throws: PartialWriteError.self) { try SlotWriter.apply(try recipe(full).writes(), to: 7, on: cam, before: before) }
    #expect(cam.slots[6][0xD192] == FakeXT6.u16(21))

    cam.refuseWrites = []
    let undo = try SlotWriter.apply(try SlotWriter.restoreWrites(before[6]), to: 7, on: cam, before: try cam.snapshotAll())
    #expect(undo.isClean && undo.after == before)
}

@Test func restoreNeedsMatchingBackup() throws {
    let slots = try FakeXT6().snapshotAll()
    func backup(_ model: String, _ slots: [SlotSnapshot]) -> CameraBackup { CameraBackup(model: model, firmware: "1.00", date: Date(), slots: slots) }
    #expect(try backup("X-T6", slots).slotToRestore(7) == slots[6])
    #expect(throws: RecipeError.self) { try backup("X-T6", Array(slots.prefix(6))).slotToRestore(7) }
    #expect(throws: RecipeError.self) { try backup("X100VI", slots).slotToRestore(7) }
}

@Test(arguments: [
    full, #"{"name":"BW","filmSimulation":"acros-r","monochromaticColor":{"warmCool":3,"magentaGreen":-2},"whiteBalance":"shade"}"#,
])
func slotConvertsBackToSameRecipe(_ json: String) throws {
    let cam = FakeXT6()
    let r = try recipe(json)
    let report = try SlotWriter.apply(try r.writes(), to: 2, on: cam, before: try cam.snapshotAll())
    #expect(try Recipe(report.after[1]) == r)
    #expect(try Recipe.parse(JSONEncoder().encode(r)) == r)
}

let pageURL = URL(string: "https://www.fujistyleapp.com/ko/fujifilm-recipes/sample-00000000/")!
func page(_ items: [(String, String)], title: String = "Sample") throws -> String {
    let object: [String: Any] = ["title": title, "author": ["userName": "A \"B\" }"], "parameterGroups":
        [["groupTitle": "Recipe Settings", "items": items.map { ["label": $0.0, "value": $0.1] }]]]
    let body = String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self).dropFirst()
    let payload = #"5:["$",{"recipe":{"filmId":"X","# + body + "}]"
    // 실제 페이지처럼 문자열을 두 조각으로 나눈다.
    let cut = payload.index(payload.startIndex, offsetBy: 60)
    return try [payload[..<cut], payload[cut...]].map {
        "<script>self.__next_f.push([1,\(String(decoding: try JSONEncoder().encode(String($0)), as: UTF8.self))])</script>"
    }.joined()
}

@Test func importsWebRecipe() throws {
    let r = try FujistyleImport.parse(html: page([
        ("Film Simulation", "Acros + R"), ("Dynamic Range", "Auto"), ("White Balance", "6300 K"), ("WB Shift Red", "3"), ("WB Shift Blue", "-2"),
        ("Grain Effect", "Strong"), ("Grain Size", "Large"), ("Color", "2"), ("Highlight", "-0.5"), ("Noise Reduction", "-4"),
        ("ISO", "400"), ("Exp. Compensation", "+1/3"), ("Mystery", "7"),
    ], title: "Café  여름 Noir"), url: pageURL)
    #expect(r.name.hasPrefix("Cafe ") && r.name.hasSuffix("Noir"))
    #expect(r.filmSimulation == "acros-r" && r.grain == "strong-large" && r.whiteBalance == "6300K" && r.dynamicRange == 0)
    #expect(r.whiteBalanceShift == .init(red: 3, blue: -2) && r.highlight == -0.5 && r.highISONR == -4 && r.color == 0)
    for part in ["Color 2", "ISO 400", "+1/3", "Mystery 7"] { #expect(r.notes!.contains(part)) }
}

@Test func rejectsUnknownWebValuesAndPages() throws {
    #expect(throws: (any Error).self) { try FujistyleImport.parse(html: page([("Film Simulation", "Kodak")]), url: pageURL) }
    #expect(throws: (any Error).self) { try FujistyleImport.parse(html: page([("Film Simulation", "Velvia"), ("Dynamic Range", "DR800")]), url: pageURL) }
    #expect(throws: (any Error).self) { try FujistyleImport.parse(html: "<html></html>", url: pageURL) }
    for bad in ["http://www.fujistyleapp.com/fujifilm-recipes/a/", "https://example.com/fujifilm-recipes/a/", "https://www.fujistyleapp.com/fujifilm-recipes/"] {
        #expect(throws: (any Error).self) { try FujistyleImport.pageURL(bad) }
    }
}

/// 받아 둔 실제 페이지로 확인한다: FUJISTYLE_SAMPLES=폴더 ./test.sh
@Test(.enabled(if: ProcessInfo.processInfo.environment["FUJISTYLE_SAMPLES"] != nil)) func importsSavedPages() throws {
    let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["FUJISTYLE_SAMPLES"]!)
    let pages = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "html" }
    for p in pages {
        do {
            let r = try FujistyleImport.parse(html: String(contentsOf: p, encoding: .utf8), url: pageURL)
            print("SAMPLE", r.name, "|", r.filmSimulation, "|", (r.notes ?? "").replacingOccurrences(of: "\n", with: " / "))
        } catch { Issue.record("\(p.lastPathComponent): \(error)") }
    }
    print("SAMPLE 총", pages.count)
}

@Test(arguments: ["forte-chrome", "acros-g"]) func resetReturnsSlotToDefaults(_ film: String) throws {
    let cam = FakeXT6()
    let empty = try cam.snapshotAll()
    let r = try recipe(#"{"name":"T","filmSimulation":"\#(film)","whiteBalance":"5600K","highlight":2,"clarity":-3,"smoothSkin":"weak"}"#)
    let written = try SlotWriter.apply(try r.writes(), to: 4, on: cam, before: empty)
    let report = try SlotWriter.apply(try SlotWriter.resetWrites(), to: 4, on: cam, before: written.after)
    #expect(report.isClean)
    var expected = empty
    expected[3].values["D18F"] = "0400"
    #expect(report.after == expected)
}
