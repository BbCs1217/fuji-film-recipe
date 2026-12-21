import Foundation

public struct WriteReport {
    /// 쓰기 뒤 다시 읽은 전체 슬롯
    public var after: [SlotSnapshot] = []
    /// 쓴 값과 다시 읽은 값이 다른 항목
    public var mismatches: [String] = []
    /// 쓰지 않았는데 대상 슬롯에서 바뀐 항목
    public var sideEffects: [String] = []
    /// 값이 바뀐 다른 슬롯
    public var otherSlotsChanged: [Int] = []
    public var isClean: Bool { mismatches.isEmpty && otherSlotsChanged.isEmpty }
}

public struct PartialWriteError: Error, CustomStringConvertible {
    public let written: [String]
    public let failed: String
    public let cause: Error
    public var description: String { "\(failed)에서 멈춤 (\(cause)). 이미 쓴 항목: \(written.isEmpty ? "없음" : written.joined(separator: ", "))" }
}

public enum SlotWriter {
    /// 쓰기를 허용할 수 있는 속성. 이미지 크기와 화질, 렌즈 보정, 색공간, 의미를 모르는 속성은 넣지 않는다.
    public static let writable: Set<UInt16> = [
        Slot.name, 0xD190, 0xD192, 0xD193, 0xD194, 0xD195, 0xD196, 0xD197, 0xD198, 0xD199, 0xD19A, 0xD19B, 0xD19C,
        0xD19D, 0xD19E, 0xD19F, 0xD1A0, 0xD1A1, 0xD1A2,
    ]

    /// `before`는 방금 읽은 전체 백업이어야 한다. 첫 거부에서 멈추고, 끝나면 모든 슬롯을 다시 읽어 비교한다.
    public static func apply(_ writes: [PropertyWrite], to slot: Int, on port: PropertyPort, before: [SlotSnapshot]) throws -> WriteReport {
        guard before.map(\.slot) == Array(1...Slot.count), (1...Slot.count).contains(slot) else {
            throw RecipeError("쓰기 전 전체 백업이 필요합니다")
        }
        let original = Int(try port.readU16(Slot.cursor))
        try port.select(slot: slot)
        defer { if original != slot, (1...Slot.count).contains(original) { try? port.select(slot: original) } }
        var done: [String] = []
        for w in writes {
            do { try port.write(w.code, w.value) } catch {
                throw PartialWriteError(written: done, failed: w.label, cause: error)
            }
            done.append(w.label)
            port.settle(0.02)
        }

        var report = WriteReport()
        let after = try port.snapshotAll()
        report.after = after
        let target = after[slot - 1], old = before[slot - 1]
        // 같은 속성을 여러 번 쓰면 마지막 값만 남는다.
        for w in Dictionary(writes.map { ($0.code, $0) }, uniquingKeysWith: { $1 }).values.sorted(by: { $0.code < $1.code }) {
            let read = w.code == Slot.name ? target.rawName : target.values[hex(w.code)] ?? ""
            if !(Data(hexString: read).map(w.matches) ?? false) {
                report.mismatches.append("\(w.label): 쓴 값 \(w.value.hexString), 읽은 값 \(read)")
            }
        }
        let touched = Set(writes.map(\.code))
        for f in Slot.fields where !touched.contains(f.code) && target.values[hex(f.code)] != old.values[hex(f.code)] {
            report.sideEffects.append("\(f.label): \(old.values[hex(f.code)] ?? "-") → \(target.values[hex(f.code)] ?? "-")")
        }
        report.otherSlotsChanged = after.filter { $0.slot != slot && $0 != before[$0.slot - 1] }.map(\.slot)
        return report
    }

    /// 백업된 슬롯을 숨은 값까지 되돌리는 쓰기 목록.
    /// 카메라는 color를 컬러 시뮬레이션에서만, 모노크롬 색조를 흑백에서만, 색온도를 색온도 모드에서만 받으므로
    /// 그 상태를 잠깐 거쳐 쓴 뒤 백업된 시뮬레이션과 화이트밸런스로 돌아온다.
    public static func restoreWrites(_ s: SlotSnapshot) throws -> [PropertyWrite] {
        guard let rawName = Data(hexString: s.rawName) else { throw RecipeError("C\(s.slot) 백업이 불완전합니다") }
        func saved(_ code: UInt16) throws -> PropertyWrite {
            guard var v = s.value(code) else { throw RecipeError("C\(s.slot) 백업에 \(hex(code))가 없습니다") }
            if code == 0xD195, v == 6 || v == 7 { v = 1 }
            return PropertyWrite(code, v)
        }
        return [PropertyWrite(Slot.name, rawName), PropertyWrite(0xD192, UInt16(1)), try saved(0xD19F),
                PropertyWrite(0xD192, UInt16(12)), try saved(0xD193), try saved(0xD194), try saved(0xD192)]
            + (try [0xD190, 0xD195, 0xD196, 0xD197, 0xD198].map(saved))
            + [PropertyWrite(0xD199, Codes.kelvin), try saved(0xD19C), try saved(0xD199)]
            + (try [0xD19A, 0xD19B, 0xD19D, 0xD19E, 0xD1A0, 0xD1A1, 0xD1A2].map(saved))
    }

    /// 이름을 비우고 레시피 항목을 모두 기본값으로 돌리는 쓰기 목록. 값은 한 번도 쓰지 않은 X-T6 슬롯에서 읽은 것이다.
    public static func resetWrites() throws -> [PropertyWrite] {
        let defaults: [UInt16: UInt16] = [
            0xD190: 100, 0xD192: 1, 0xD193: 0, 0xD194: 0, 0xD195: 1, 0xD196: 1, 0xD197: 1, 0xD198: 1, 0xD199: 2, 0xD19A: 0,
            0xD19B: 0, 0xD19C: 10000, 0xD19D: 0, 0xD19E: 0, 0xD19F: 0, 0xD1A0: 0, 0xD1A1: 0x2000, 0xD1A2: 0,
        ]
        let values = Dictionary(uniqueKeysWithValues: defaults.map { (hex($0.key), PropertyWrite($0.key, $0.value).value.hexString) })
        // 카메라는 WB 시프트를 화이트밸런스 종류마다 따로 기억하므로 모두 0으로 만든다.
        // 사용자 1~3은 측정값이 없으면 거부될 수 있어 건너뛴다.
        let modes = Codes.whiteBalance.filter { !$0.key.hasPrefix("custom") }.values.sorted() + [Codes.kelvin]
        let shifts = modes.flatMap { [PropertyWrite(0xD199, $0), PropertyWrite(0xD19A, UInt16(0)), PropertyWrite(0xD19B, UInt16(0))] }
        return shifts + (try restoreWrites(SlotSnapshot(slot: 0, rawName: "010000", name: "", values: values)))
    }
}
