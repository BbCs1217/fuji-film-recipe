import Foundation
import ImageCaptureCore

/// ImageCaptureCore를 통한 USB PTP 연결. macOS의 ptpcamerad와 충돌하지 않는다. 메인 스레드에서만 쓴다.
///
/// 프로세스마다 하나만 만들어 계속 쓴다. ICDeviceBrowser는 같은 프로세스의 두 번째 브라우저에 이미 연결된 카메라를
/// 알려 주지 않고, 델리게이트를 붙잡아 두지도 않아서 버려진 객체를 호출하면 앱이 죽는다. open()과 close()는 반복해도 된다.
public final class CameraConnection: NSObject, PropertyPort, ICDeviceBrowserDelegate, ICCameraDeviceDelegate {
    enum Op {
        static let getDeviceInfo: UInt16 = 0x1001
        static let getObjectInfo: UInt16 = 0x1008
        static let getObject: UInt16 = 0x1009
        static let getPropDesc: UInt16 = 0x1014
        static let getPropValue: UInt16 = 0x1015
        static let setPropValue: UInt16 = 0x1016
    }

    /// 여기에 없는 명령은 카메라로 나가지 않는다. 삭제, 포맷, 업로드 계열은 의도적으로 빠져 있다.
    private static let allowedOperations: Set<UInt16> = [Op.getDeviceInfo, Op.getObjectInfo, Op.getObject, Op.getPropDesc, Op.getPropValue, Op.setPropValue]
    /// SetDevicePropValue를 허용하는 속성. 기본값은 슬롯 읽기에 필요한 편집 커서뿐이다.
    public private(set) var writableProperties: Set<UInt16> = [Slot.cursor]

    /// 백업을 저장한 뒤에만 부른다.
    public func unlockSlotWrites() { writableProperties.formUnion(SlotWriter.writable) }

    public var trace = false
    private let browser = ICDeviceBrowser()
    private var camera: ICCameraDevice?
    private var browsing = false
    private var catalogReady = false
    private var transactionID: UInt32 = 0

    /// 카메라를 찾아 세션을 연다. 카메라를 뽑았다 다시 꽂아도 같은 객체로 다시 열 수 있다.
    public func open() throws {
        if !browsing {
            browsing = true
            browser.delegate = self
            browser.browsedDeviceTypeMask = ICDeviceTypeMask(
                rawValue: ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue)!
            browser.start()
        }
        guard spin(10, until: { self.camera != nil }), let camera else { throw PTPError.noCamera }

        var opened = false
        var failure: Error?
        camera.requestOpenSession(options: [:]) { error in
            DispatchQueue.main.async { failure = error; opened = true }
        }
        guard spin(20, until: { opened || self.camera !== camera }), opened else { throw PTPError.timeout("USB 세션 열기") }
        if let failure { throw PTPError.transport("USB 세션 열기: \(failure.localizedDescription)") }
        _ = spin(15, until: { self.catalogReady || self.camera !== camera })
    }

    /// 세션만 닫고 카메라 감시는 계속한다. 다음 쓰기를 위해 쓰기 허용도 거둔다.
    public func close() {
        writableProperties = [Slot.cursor]
        guard let camera else { return }
        var closed = false
        camera.requestCloseSession(options: [:]) { _ in DispatchQueue.main.async { closed = true } }
        _ = spin(5, until: { closed || self.camera !== camera })
    }

    deinit {
        browser.delegate = nil
        camera?.delegate = nil
        browser.stop()
    }

    // MARK: 명령

    public func deviceInfo() throws -> DeviceInfo {
        try DeviceInfo(expectOK(Op.getDeviceInfo, [], "GetDeviceInfo"))
    }

    public func read(_ property: UInt16) throws -> Data {
        try expectOK(Op.getPropValue, [UInt32(property)], "\(hex(property)) 읽기")
    }

    /// 카메라 전체 설정 파일(FUJIFILMX-BACKUP)을 내려받는다. 읽기 전용이다.
    /// 시리얼 번호와 Wi-Fi 정보가 들어 있을 수 있으므로 공유하지 않는다.
    public func settingsFile() throws -> Data {
        _ = try expectOK(Op.getObjectInfo, [0], "설정 파일 정보")
        let data = try expectOK(Op.getObject, [0], "설정 파일")
        guard data.starts(with: Data("FUJIFILMX-BACKUP".utf8)) else { throw PTPError.malformed("설정 파일 머리말 \(data.count)B") }
        return data
    }

    public func describe(_ property: UInt16) throws -> Data {
        try expectOK(Op.getPropDesc, [UInt32(property)], "\(hex(property)) 설명자")
    }

    public func write(_ property: UInt16, _ value: Data) throws {
        guard writableProperties.contains(property) else { throw PTPError.blocked("\(hex(property)) 쓰기") }
        _ = try expectOK(Op.setPropValue, [UInt32(property)], "\(hex(property)) 쓰기", out: value)
    }

    private func expectOK(_ op: UInt16, _ params: [UInt32], _ what: String, out: Data? = nil) throws -> Data {
        let (code, data) = try transact(op, params, out: out)
        guard code == 0x2001 else { throw PTPError.response(code, what) }
        return data
    }

    private func transact(_ op: UInt16, _ params: [UInt32], out: Data?) throws -> (UInt16, Data) {
        guard Self.allowedOperations.contains(op) else { throw PTPError.blocked("PTP 명령 0x\(hex(op))") }
        guard let camera else { throw PTPError.transport("카메라 연결이 끊겼습니다") }
        transactionID += 1
        var command = Data()
        command.appendLE(UInt32(12 + params.count * 4))
        command.appendLE(UInt16(1))
        command.appendLE(op)
        command.appendLE(transactionID)
        params.forEach { command.appendLE($0) }

        var result: (Data, Data, Error?)?
        camera.requestSendPTPCommand(command, outData: out) { data, response, error in
            DispatchQueue.main.async { result = (data, response, error) }
        }
        guard spin(10, until: { result != nil || self.camera !== camera }), let (data, response, error) = result else {
            throw self.camera === camera ? PTPError.timeout("PTP 0x\(hex(op))") : PTPError.transport("카메라 연결이 끊겼습니다")
        }
        if let error { throw PTPError.transport("PTP 0x\(hex(op)): \(error.localizedDescription)") }
        // 응답 코드를 못 받으면 성공으로 간주하지 않는다.
        guard response.count >= 8 else { throw PTPError.malformed("응답 컨테이너 \(response.count)B") }
        let r = [UInt8](response)
        let code = UInt16(r[6]) | UInt16(r[7]) << 8
        if trace {
            let p = params.map { String($0, radix: 16) }.joined(separator: ",")
            FileHandle.standardError.write(Data("PTP \(hex(op))(\(p)) → \(responseName(code)) \(data.count)B\n".utf8))
        }
        return (code, data)
    }

    private func spin(_ seconds: TimeInterval, until done: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() > deadline { return false }
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        return true
    }

    // MARK: ImageCaptureCore 콜백

    public func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        // 다시 꽂은 카메라는 새 객체로 오므로 항상 최신 것으로 바꾼다.
        guard let found = device as? ICCameraDevice, found.usbVendorID == 0x04CB, found !== camera else { return }
        camera?.delegate = nil
        found.delegate = self
        catalogReady = false
        camera = found
    }
    public func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) { didRemove(device) }
    public func didRemove(_ device: ICDevice) {
        guard device === camera else { return }
        camera?.delegate = nil
        camera = nil
        catalogReady = false
    }
    public func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {}
    public func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {}
    public func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) { if device === camera { catalogReady = true } }
    public func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {}
    public func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}
    public func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: Error?) {}
    public func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: Error?) {}
    public func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}
    public func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
    public func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
    public func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}
    public func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}
}

extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
