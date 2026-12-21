import Foundation

public enum PTPError: Error, CustomStringConvertible {
    case noCamera
    case timeout(String)
    case transport(String)
    case blocked(String)
    case response(UInt16, String)
    case malformed(String)

    public var description: String {
        switch self {
        case .noCamera: return "Fujifilm 카메라를 찾지 못했습니다."
        case .timeout(let s): return "시간 초과: \(s)"
        case .transport(let s): return "전송 오류: \(s)"
        case .blocked(let s): return "안전장치가 차단함: \(s)"
        case .response(let code, let s): return "\(s): \(responseName(code))"
        case .malformed(let s): return "해석할 수 없는 응답: \(s)"
        }
    }
}

public func hex(_ v: UInt16) -> String { String(format: "%04X", v) }

public func responseName(_ code: UInt16) -> String {
    let names: [UInt16: String] = [
        0x2001: "OK", 0x2002: "GeneralError", 0x2003: "SessionNotOpen", 0x2005: "OperationNotSupported",
        0x2006: "ParameterNotSupported", 0x200A: "DevicePropNotSupported", 0x200F: "AccessDenied",
        0x2019: "DeviceBusy", 0x201B: "InvalidDevicePropFormat", 0x201C: "InvalidDevicePropValue",
        0x201D: "InvalidParameter",
    ]
    return "0x\(hex(code))" + (names[code].map { " \($0)" } ?? "")
}

/// 리틀 엔디언 PTP 데이터셋을 순서대로 읽는다.
public struct Reader {
    let bytes: [UInt8]
    public private(set) var offset = 0

    public init(_ data: Data) { bytes = [UInt8](data) }

    public mutating func u8() throws -> UInt8 {
        guard offset < bytes.count else { throw PTPError.malformed("데이터가 짧음 (\(bytes.count)B)") }
        defer { offset += 1 }
        return bytes[offset]
    }
    public mutating func u16() throws -> UInt16 { UInt16(try u8()) | UInt16(try u8()) << 8 }
    public mutating func u32() throws -> UInt32 { UInt32(try u16()) | UInt32(try u16()) << 16 }
    public mutating func u16Array() throws -> [UInt16] { try (0..<Int(try u32())).map { _ in try u16() } }
    public mutating func string() throws -> String {
        let units = try (0..<Int(try u8())).map { _ in try u16() }
        return String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
    }
}

public struct DeviceInfo {
    public var model: String
    public var firmware: String
    public var operations: [UInt16]
    public var properties: [UInt16]

    init(_ data: Data) throws {
        var r = Reader(data)
        _ = try r.u16(); _ = try r.u32(); _ = try r.u16(); _ = try r.string(); _ = try r.u16()
        operations = try r.u16Array()
        _ = try r.u16Array()
        properties = try r.u16Array()
        _ = try r.u16Array(); _ = try r.u16Array()
        _ = try r.string()
        model = try r.string()
        firmware = try r.string()
        // 뒤따르는 시리얼 번호는 개인정보라 읽지 않는다.
    }
}
