import Foundation

/// CLI와 앱이 함께 쓰는 카메라 작업.
public extension CameraConnection {
    /// 실제 카메라로 쓰기를 확인한 펌웨어.
    static let testedFirmware: Set<String> = ["1.00"]

    /// 슬롯 코드 표가 X-T6 기준이므로 다른 기종은 거부하고, 연결 모드도 확인한다.
    func readSlots() throws -> CameraBackup {
        let info = try deviceInfo()
        guard info.model == "X-T6" else { throw PTPError.blocked("이 도구는 X-T6 전용입니다 (연결된 카메라: \(info.model))") }
        guard info.properties.contains(Slot.cursor) else {
            throw PTPError.blocked("카메라의 CONNECTION MODE를 USB RAW CONV./BACKUP RESTORE로 바꾸고 다시 연결하세요")
        }
        return CameraBackup(model: info.model, firmware: info.firmware, date: Date(), slots: try snapshotAll())
    }

    /// 백업 저장 → 쓰기 → 전체 재확인. 어긋난 항목은 보고서에 담긴다.
    func write(_ writes: [PropertyWrite], to slot: Int, backupsIn directory: URL) throws -> (before: CameraBackup, backup: URL, report: WriteReport) {
        let before = try readSlots()
        let url = try before.save(in: directory)
        unlockSlotWrites()
        return (before, url, try SlotWriter.apply(writes, to: slot, on: self, before: before.slots))
    }
}
