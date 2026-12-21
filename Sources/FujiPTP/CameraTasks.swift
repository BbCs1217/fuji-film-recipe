import Foundation

/// 백업을 저장한 뒤 쓰다가 실패했다. 슬롯이 일부만 바뀌었을 수 있어 되돌릴 자료를 함께 넘긴다.
public struct WriteFailure: Error, CustomStringConvertible {
    public let before: CameraBackup
    public let backup: URL
    public let cause: Error
    public var description: String { "\(cause). 쓰기 전 백업: \(backup.lastPathComponent)" }
}

/// CLI와 앱이 함께 쓰는 카메라 작업.
public extension CameraConnection {
    /// 슬롯 코드 표를 확인한 기종.
    static let supportedModel = "X-T6"
    /// 실제 카메라로 쓰기를 확인한 펌웨어.
    static let testedFirmware: Set<String> = ["1.00"]

    /// 슬롯 코드 표가 X-T6 기준이므로 다른 기종은 거부하고, 연결 모드도 확인한다.
    func readSlots() throws -> CameraBackup {
        let info = try deviceInfo()
        guard info.model == Self.supportedModel else { throw PTPError.blocked("이 도구는 X-T6 전용입니다 (연결된 카메라: \(info.model))") }
        guard info.properties.contains(Slot.cursor) else {
            throw PTPError.blocked("카메라의 CONNECTION MODE를 USB RAW CONV./BACKUP RESTORE로 바꾸고 다시 연결하세요")
        }
        return CameraBackup(model: info.model, firmware: info.firmware, date: Date(), slots: try snapshotAll())
    }

    /// 백업 저장 → 쓰기 → 전체 재확인. 어긋난 항목은 보고서에 담기고, 백업한 뒤의 실패는 `WriteFailure`로 던진다.
    /// 시험하지 않은 펌웨어면 아무것도 쓰기 전에 `acceptsUntested`로 물어보고, 거절하면 멈춘다.
    func write(_ writes: [PropertyWrite], to slot: Int, backupsIn directory: URL,
               acceptsUntested: (String) -> Bool) throws -> (before: CameraBackup, backup: URL, report: WriteReport) {
        let before = try readSlots()
        guard Self.testedFirmware.contains(before.firmware) || acceptsUntested(before.firmware) else {
            throw PTPError.blocked("펌웨어 \(before.firmware)에서는 아직 시험하지 않아 쓰지 않았습니다")
        }
        let url = try before.save(in: directory)
        unlockSlotWrites()
        do { return (before, url, try SlotWriter.apply(writes, to: slot, on: self, before: before.slots)) } catch {
            throw WriteFailure(before: before, backup: url, cause: error)
        }
    }
}
