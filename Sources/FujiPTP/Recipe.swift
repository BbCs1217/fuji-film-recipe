import Foundation

public struct RecipeError: Error, CustomStringConvertible {
    public let description: String
    init(_ s: String) { description = s }
}

/// 사람이 쓰는 레시피 JSON. 적지 않은 항목은 카메라 기본값(0, off, auto, DR100)이 된다.
public struct Recipe: Codable, Equatable {
    public struct Shift: Codable, Equatable {
        public var red: Int, blue: Int
        public init(red: Int, blue: Int) { self.red = red; self.blue = blue }
    }
    public struct Mono: Codable, Equatable {
        public var warmCool: Int, magentaGreen: Int
        public init(warmCool: Int, magentaGreen: Int) { self.warmCool = warmCool; self.magentaGreen = magentaGreen }
    }

    public var name: String
    public var filmSimulation: String
    public var grain = "off"
    public var colorChrome = "off"
    public var colorChromeFXBlue = "off"
    public var smoothSkin = "off"
    public var whiteBalance = "auto"
    public var whiteBalanceShift = Shift(red: 0, blue: 0)
    public var monochromaticColor: Mono?
    /// 100, 200, 400. 0은 AUTO다.
    public var dynamicRange = 100
    public var highlight = 0.0
    public var shadow = 0.0
    public var color = 0
    public var sharpness = 0
    public var highISONR = 0
    public var clarity = 0
    /// 카메라에 쓰지 않는 참고 정보
    public var source: String?
    public var author: String?
    public var notes: String?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case name, filmSimulation, grain, colorChrome, colorChromeFXBlue, smoothSkin, whiteBalance, whiteBalanceShift
        case monochromaticColor, dynamicRange, highlight, shadow, color, sharpness, highISONR, clarity
        case source, author, notes
    }

    public init(name: String, filmSimulation: String) { self.name = name; self.filmSimulation = filmSimulation }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) throws -> T { try c.decodeIfPresent(T.self, forKey: key) ?? fallback }
        name = try c.decode(String.self, forKey: .name)
        filmSimulation = try c.decode(String.self, forKey: .filmSimulation)
        grain = try get(.grain, grain)
        colorChrome = try get(.colorChrome, colorChrome)
        colorChromeFXBlue = try get(.colorChromeFXBlue, colorChromeFXBlue)
        smoothSkin = try get(.smoothSkin, smoothSkin)
        whiteBalance = try get(.whiteBalance, whiteBalance)
        whiteBalanceShift = try get(.whiteBalanceShift, whiteBalanceShift)
        monochromaticColor = try c.decodeIfPresent(Mono.self, forKey: .monochromaticColor)
        dynamicRange = try get(.dynamicRange, dynamicRange)
        highlight = try get(.highlight, highlight)
        shadow = try get(.shadow, shadow)
        color = try get(.color, color)
        sharpness = try get(.sharpness, sharpness)
        highISONR = try get(.highISONR, highISONR)
        clarity = try get(.clarity, clarity)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        author = try c.decodeIfPresent(String.self, forKey: .author)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
    }

    public static func parse(_ data: Data) throws -> Recipe {
        // 오타 난 항목이 조용히 기본값으로 바뀌지 않게 막는다.
        if let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let unknown = Set(object.keys).subtracting(CodingKeys.allCases.map(\.rawValue))
            guard unknown.isEmpty else { throw RecipeError("모르는 항목: \(unknown.sorted().joined(separator: ", "))") }
        }
        return try JSONDecoder().decode(Recipe.self, from: data)
    }
}

public struct PropertyWrite: Equatable {
    public var code: UInt16
    public var value: Data
    public var label: String { code == Slot.name ? "name" : Slot.fields.first { $0.code == code }?.label ?? hex(code) }

    init(_ code: UInt16, _ value: Data) { self.code = code; self.value = value }
    init(_ code: UInt16, _ value: UInt16) { var d = Data(); d.appendLE(value); self.init(code, d) }
    init(_ code: UInt16, signed value: Int) { self.init(code, UInt16(bitPattern: Int16(value))) }

    /// 그레인 끔(1)은 카메라가 크기 정보를 붙여 6이나 7로 돌려준다.
    func matches(_ read: Data) -> Bool {
        if read == value { return true }
        return code == 0xD195 && value == Data([1, 0]) && [Data([6, 0]), Data([7, 0])].contains(read)
    }
}

public enum Codes {
    /// 1~20은 공개 자료의 표. 21은 FORTE CHROME으로 설정한 X-T6에서 읽어 확인한 값.
    public static let filmSimulation: [String: UInt16] = [
        "provia": 1, "velvia": 2, "astia": 3, "pro-neg-hi": 4, "pro-neg-std": 5, "monochrome": 6, "monochrome-ye": 7,
        "monochrome-r": 8, "monochrome-g": 9, "sepia": 10, "classic-chrome": 11, "acros": 12, "acros-ye": 13,
        "acros-r": 14, "acros-g": 15, "eterna": 16, "classic-neg": 17, "eterna-bleach-bypass": 18,
        "nostalgic-neg": 19, "reala-ace": 20, "forte-chrome": 21,
    ]
    public static let monochrome: Set<UInt16> = [6, 7, 8, 9, 10, 12, 13, 14, 15]
    public static let grain: [String: UInt16] = ["off": 1, "weak-small": 2, "strong-small": 3, "weak-large": 4, "strong-large": 5]
    public static let effect: [String: UInt16] = ["off": 1, "weak": 2, "strong": 3]
    static let kelvin: UInt16 = 0x8007
    static let dynamicRangeAuto: UInt16 = 0xFFFF
    public static let whiteBalance: [String: UInt16] = [
        "auto": 0x0002, "white-priority": 0x8020, "ambience-priority": 0x8021, "daylight": 0x0004, "shade": 0x8006,
        "fluorescent-1": 0x8001, "fluorescent-2": 0x8002, "fluorescent-3": 0x8003, "incandescent": 0x0006,
        "underwater": 0x0008, "custom-1": 0x8008, "custom-2": 0x8009, "custom-3": 0x800A,
    ]
    static let highISONR: [Int: UInt16] = [
        -4: 0x8000, -3: 0x7000, -2: 0x4000, -1: 0x3000, 0: 0x2000, 1: 0x1000, 2: 0x0000, 3: 0x6000, 4: 0x5000,
    ]
}

public extension Recipe {
    /// 레시피를 카메라가 받는 순서의 속성 쓰기로 바꾼다. 범위는 X-T6 설명서 138~150쪽 기준.
    func writes() throws -> [PropertyWrite] {
        func pick(_ table: [String: UInt16], _ key: String, _ what: String) throws -> UInt16 {
            guard let v = table[key] else {
                throw RecipeError("\(what) \"\(key)\"는 없습니다. 가능한 값: \(table.keys.sorted().joined(separator: ", "))")
            }
            return v
        }
        func ranged(_ v: Int, _ r: ClosedRange<Int>, _ what: String) throws -> Int {
            guard r.contains(v) else { throw RecipeError("\(what) \(v)는 범위(\(r.lowerBound)~\(r.upperBound))를 벗어납니다") }
            return v
        }
        func tone(_ v: Double, _ what: String) throws -> Int {
            guard v >= -2, v <= 4, (v * 2).rounded() == v * 2 else { throw RecipeError("\(what) \(v)는 -2~+4, 0.5 단위여야 합니다") }
            return Int(v * 10)
        }
        guard !name.isEmpty, name.count <= 25, name.allSatisfy({ $0.isASCII && !$0.isNewline && $0 >= " " && $0 <= "~" }) else {
            throw RecipeError("이름은 영문·숫자·기호 1~25자여야 합니다: \"\(name)\"")
        }
        guard [0, 100, 200, 400].contains(dynamicRange) else { throw RecipeError("dynamicRange는 0(AUTO), 100, 200, 400 중 하나입니다") }

        let film = try pick(Codes.filmSimulation, filmSimulation, "filmSimulation")
        let isMono = Codes.monochrome.contains(film)
        var w: [PropertyWrite] = [
            PropertyWrite(Slot.name, Data(ptpString: name)),
            PropertyWrite(0xD192, film),
            PropertyWrite(0xD190, dynamicRange == 0 ? Codes.dynamicRangeAuto : UInt16(dynamicRange)),
            PropertyWrite(0xD195, try pick(Codes.grain, grain, "grain")),
            PropertyWrite(0xD196, try pick(Codes.effect, colorChrome, "colorChrome")),
            PropertyWrite(0xD197, try pick(Codes.effect, colorChromeFXBlue, "colorChromeFXBlue")),
            PropertyWrite(0xD198, try pick(Codes.effect, smoothSkin, "smoothSkin")),
        ]
        if whiteBalance.uppercased().hasSuffix("K"), let k = Int(whiteBalance.dropLast()) {
            guard (2500...10000).contains(k), k % 10 == 0 else { throw RecipeError("색온도는 2500K~10000K, 10K 단위입니다: \(whiteBalance)") }
            // 색온도 값은 화이트밸런스가 색온도 모드일 때만 받아들여진다.
            w += [PropertyWrite(0xD199, Codes.kelvin), PropertyWrite(0xD19C, UInt16(k))]
        } else {
            w.append(PropertyWrite(0xD199, try pick(Codes.whiteBalance, whiteBalance, "whiteBalance")))
        }
        w += [
            PropertyWrite(0xD19A, signed: try ranged(whiteBalanceShift.red, -9...9, "whiteBalanceShift.red")),
            PropertyWrite(0xD19B, signed: try ranged(whiteBalanceShift.blue, -9...9, "whiteBalanceShift.blue")),
            PropertyWrite(0xD19D, signed: try tone(highlight, "highlight")),
            PropertyWrite(0xD19E, signed: try tone(shadow, "shadow")),
        ]
        // 흑백에서는 카메라가 color를 거부하고, 컬러에서는 모노크롬 색조를 거부한다.
        if isMono {
            guard color == 0 else { throw RecipeError("흑백 시뮬레이션에는 color를 쓸 수 없습니다") }
            if let m = monochromaticColor {
                guard film != 10 else { throw RecipeError("sepia에는 monochromaticColor를 쓸 수 없습니다") }
                w.append(PropertyWrite(0xD193, signed: 10 * (try ranged(m.warmCool, -18...18, "warmCool"))))
                w.append(PropertyWrite(0xD194, signed: 10 * (try ranged(m.magentaGreen, -18...18, "magentaGreen"))))
            }
        } else {
            guard monochromaticColor == nil else { throw RecipeError("monochromaticColor는 acros와 monochrome 계열에서만 쓸 수 있습니다") }
            w.append(PropertyWrite(0xD19F, signed: 10 * (try ranged(color, -4...4, "color"))))
        }
        guard let nr = Codes.highISONR[highISONR] else { throw RecipeError("highISONR는 -4~+4입니다") }
        w += [
            PropertyWrite(0xD1A0, signed: 10 * (try ranged(sharpness, -4...4, "sharpness"))),
            PropertyWrite(0xD1A1, nr),
            PropertyWrite(0xD1A2, signed: 10 * (try ranged(clarity, -5...5, "clarity"))),
        ]
        return w
    }
}

public extension Recipe {
    var isMonochrome: Bool { Codes.filmSimulation[filmSimulation].map(Codes.monochrome.contains) ?? false }

    /// 카메라 슬롯을 레시피로 바꾼다. 표에 없는 값이 있으면 추측하지 않고 실패한다.
    init(_ s: SlotSnapshot) throws {
        func raw(_ code: UInt16) throws -> UInt16 {
            guard let v = s.value(code) else { throw RecipeError("C\(s.slot)의 \(hex(code)) 값이 없습니다") }
            return v
        }
        func key(_ table: [String: UInt16], _ code: UInt16) throws -> String {
            let v = try raw(code)
            guard let k = table.first(where: { $0.value == v })?.key else { throw RecipeError("C\(s.slot)의 \(hex(code)) 값 \(v)를 모릅니다") }
            return k
        }
        func signed(_ code: UInt16) throws -> Int { Int(Int16(bitPattern: try raw(code))) }

        self.init(name: s.name, filmSimulation: try key(Codes.filmSimulation, 0xD192))
        let g = try raw(0xD195)
        grain = g == 6 || g == 7 ? "off" : try key(Codes.grain, 0xD195)
        colorChrome = try key(Codes.effect, 0xD196)
        colorChromeFXBlue = try key(Codes.effect, 0xD197)
        smoothSkin = try key(Codes.effect, 0xD198)
        whiteBalance = try raw(0xD199) == Codes.kelvin ? "\(try raw(0xD19C))K" : try key(Codes.whiteBalance, 0xD199)
        whiteBalanceShift = Shift(red: try signed(0xD19A), blue: try signed(0xD19B))
        let dr = try raw(0xD190)
        dynamicRange = dr == Codes.dynamicRangeAuto ? 0 : Int(dr)
        guard [0, 100, 200, 400].contains(dynamicRange) else { throw RecipeError("C\(s.slot)의 다이내믹 레인지 값 \(dr)를 모릅니다") }
        highlight = Double(try signed(0xD19D)) / 10
        shadow = Double(try signed(0xD19E)) / 10
        sharpness = try signed(0xD1A0) / 10
        clarity = try signed(0xD1A2) / 10
        let nr = try raw(0xD1A1)
        guard let level = Codes.highISONR.first(where: { $0.value == nr })?.key else { throw RecipeError("C\(s.slot)의 노이즈 감소 값 \(nr)를 모릅니다") }
        highISONR = level
        if !isMonochrome {
            color = try signed(0xD19F) / 10
        } else if filmSimulation != "sepia" {
            let m = Mono(warmCool: try signed(0xD193) / 10, magentaGreen: try signed(0xD194) / 10)
            if m != Mono(warmCool: 0, magentaGreen: 0) { monochromaticColor = m }
        }
    }
}

extension Data {
    init(ptpString s: String) {
        self.init()
        let units = Array(s.utf16) + [0]
        append(UInt8(units.count))
        units.forEach { appendLE($0) }
    }
}
