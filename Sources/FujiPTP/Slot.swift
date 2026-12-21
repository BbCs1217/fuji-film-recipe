import Foundation

/// 속성을 읽고 쓰는 통로. 실제 카메라와 테스트용 가상 카메라가 함께 구현한다.
public protocol PropertyPort: AnyObject {
    func read(_ property: UInt16) throws -> Data
    func write(_ property: UInt16, _ value: Data) throws
    /// 쓰기 뒤 카메라가 반영할 시간을 준다.
    func settle(_ seconds: TimeInterval)
}

/// 커스텀 슬롯(C1~C7) 속성 코드. 2026-12-21 X-T6 펌웨어 1.00에서 읽히는 것을 확인했다.
/// X100VI에 있던 D191(D-Range Priority)은 X-T6에 없다.
public enum Slot {
    public static let count = 7
    public static let mode: UInt16 = 0xD16E
    public static let cursor: UInt16 = 0xD18C
    public static let name: UInt16 = 0xD18D
    public static let fields: [(code: UInt16, label: String)] = [
        (0xD18E, "imageSize"), (0xD18F, "imageQuality"), (0xD190, "dynamicRange"),
        (0xD192, "filmSimulation"), (0xD193, "monoWarmCool"), (0xD194, "monoMagentaGreen"), (0xD195, "grain"),
        (0xD196, "colorChrome"), (0xD197, "colorChromeFXBlue"), (0xD198, "smoothSkin"), (0xD199, "whiteBalance"),
        (0xD19A, "wbShiftRed"), (0xD19B, "wbShiftBlue"), (0xD19C, "colorTemperature"), (0xD19D, "highlight"),
        (0xD19E, "shadow"), (0xD19F, "color"), (0xD1A0, "sharpness"), (0xD1A1, "highISONR"),
        (0xD1A2, "clarity"), (0xD1A3, "lensModulationOptimizer"), (0xD1A4, "colorSpace"),
        // X-T6에서 새로 보인 속성. 의미를 확인할 때까지 읽기만 한다.
        (0xD1A9, "unknownD1A9"), (0xD1AA, "unknownD1AA"), (0xD1AB, "unknownD1AB"),
    ]
}

public struct SlotSnapshot: Codable, Equatable {
    public var slot: Int
    /// PTP 문자열 원본 바이트(16진수). 그대로 되돌려 쓸 수 있게 보존한다.
    public var rawName: String
    public var name: String
    /// 속성 코드(16진수) → 원본 바이트(16진수)
    public var values: [String: String]

    public func value(_ code: UInt16) -> UInt16? {
        guard let raw = values[hex(code)].flatMap(Data.init(hexString:)), raw.count == 2 else { return nil }
        return UInt16(raw[0]) | UInt16(raw[1]) << 8
    }
}

public struct CameraBackup: Codable {
    public var model: String
    public var firmware: String
    public var date: Date
    public var slots: [SlotSnapshot]

    public init(model: String, firmware: String, date: Date, slots: [SlotSnapshot]) {
        self.model = model
        self.firmware = firmware
        self.date = date
        self.slots = slots
    }

    public func save(in directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        let url = directory.appendingPathComponent("\(model)-\(stamp.string(from: date)).json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(self).write(to: url, options: .withoutOverwriting)
        return url
    }

    public static func load(_ url: URL) throws -> CameraBackup {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(CameraBackup.self, from: Data(contentsOf: url))
    }

    /// 되돌리기에 쓸 슬롯. 다른 기종의 백업은 값의 뜻이 달라 쓰지 않는다.
    public func slotToRestore(_ slot: Int) throws -> SlotSnapshot {
        guard model == CameraConnection.supportedModel else {
            throw RecipeError("\(CameraConnection.supportedModel) 백업이 아닙니다 (백업한 카메라: \(model))")
        }
        guard let found = slots.first(where: { $0.slot == slot }) else { throw RecipeError("백업에 C\(slot)이(가) 없습니다") }
        return found
    }
}

public extension PropertyPort {
    func settle(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

    func readU16(_ property: UInt16) throws -> UInt16 {
        let data = try read(property)
        guard data.count == 2 else { throw PTPError.malformed("\(hex(property)) \(data.count)B") }
        var r = Reader(data)
        return try r.u16()
    }

    /// 편집 커서를 옮기고, 실제로 옮겨졌는지 확인한다.
    func select(slot: Int) throws {
        var value = Data()
        value.appendLE(UInt16(slot))
        try write(Slot.cursor, value)
        settle(0.1)
        let now = try readU16(Slot.cursor)
        guard now == UInt16(slot) else { throw PTPError.malformed("C\(slot)을 골랐지만 커서는 \(now)입니다") }
    }

    /// 한 속성이라도 읽지 못하면 실패한다. 불완전한 백업은 만들지 않는다.
    func snapshot(slot: Int) throws -> SlotSnapshot {
        try select(slot: slot)
        let rawName = try read(Slot.name)
        var r = Reader(rawName)
        var values: [String: String] = [:]
        for f in Slot.fields { values[hex(f.code)] = try read(f.code).hexString }
        return SlotSnapshot(slot: slot, rawName: rawName.hexString, name: try r.string(), values: values)
    }

    /// 모든 슬롯을 읽고 편집 커서를 원래 자리로 돌려놓는다.
    func snapshotAll() throws -> [SlotSnapshot] {
        let original = Int(try readU16(Slot.cursor))
        let result = Result { try (1...Slot.count).map { try snapshot(slot: $0) } }
        if (1...Slot.count).contains(original) { try select(slot: original) }
        return try result.get()
    }
}

public extension Data {
    var hexString: String { map { String(format: "%02X", $0) }.joined() }

    init?(hexString: String) {
        let chars = Array(hexString)
        guard chars.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        for i in stride(from: 0, to: chars.count, by: 2) {
            guard let b = UInt8(String(chars[i...i + 1]), radix: 16) else { return nil }
            bytes.append(b)
        }
        self.init(bytes)
    }
}
