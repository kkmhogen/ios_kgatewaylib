//
//  KGatewayDevice.swift
//  kgatewaylib
//
//  GATT connect, LocalSec auth, and JSON config for one KGateway.
//

import CoreBluetooth
import Foundation

public typealias KGActionCommandCallback = (_ ok: Bool, _ data: Data?, _ error: KGException?) -> Void

public protocol KGConnStateDelegate: AnyObject {
    func onConnStateChange(_ device: KGatewayDevice, state: KGConnState, evt: KGConnectionEvent)
}

public final class KGatewayDevice: NSObject {
    public weak var delegate: KGConnStateDelegate?

    public private(set) var rssi: Int8 = -100
    public private(set) var name: String?
    public private(set) var state: KGConnState = .disconnected
    public private(set) var cbPeripheral: CBPeripheral?

    public private(set) var wifiMac: String?
    public private(set) var wifiIpAddress: String?
    public private(set) var wifiModel: Int?
    public private(set) var wifiFirmwareVersion: String?
    public private(set) var wifiHardwareVersion: String?
    public private(set) var connectable: Bool = false

    /// CoreBluetooth peripheral UUID (iOS does not expose the BLE MAC address).
    public var uuidString: String? { cbPeripheral?.identifier.uuidString }

    private weak var gatewayMgr: KGatewayMgr?
    private var advPacketMgr = KGAdvPacketHandler()
    private var txCharacteristic: CBCharacteristic?
    private var localPassword: String?
    private var secSession: LocalSecSession?

    private var writeCfgMsg: Data?
    private var writeCfgLen: Int = 0
    private var writeLastCfgLen: Int = 0
    private var cfgCompleteFunc: ((Data?, Error?) -> Void)?
    private var cfgResponseMsg: Data?
    private let maxBufferDataSize = 16 * 1024

    private var connectingTimer: Timer?
    private var writeCfgTimer: Timer?
    private var disconnectingTimer: Timer?
    private var closeReason: KGConnectionEvent = .connException

    private static let maxConnectingTimeSec = 20.0
    private static let maxReadCfgTimeout = 15.0

    public override init() {
        super.init()
    }

    public func isConnected() -> Bool {
        state == .connected
    }

    public func isConnectable() -> Bool {
        connectable
    }

    public func getAdvPacketByType(_ nAdvType: Int) -> KGAdvPacketBase? {
        advPacketMgr.getAdvPacket(nAdvType)
    }

    public func removeAdvPacket() {
        advPacketMgr.removeAdvPacket()
    }

    /// BLE software version from the last hello response, if present.
    public func getBleSoftwareVersion() -> String? {
        secSession?.bleVersion
    }

    public func attach2Device(peripheral: CBPeripheral, parent: KGatewayMgr) {
        cbPeripheral = peripheral
        peripheral.delegate = self
        gatewayMgr = parent
    }

    @discardableResult
    public func parseAdvPacket(advData: [String: Any], rssi: Int8) -> Bool {
        name = advData[CBAdvertisementDataLocalNameKey] as? String
            ?? advData["kCBAdvDataLocalName"] as? String
        self.rssi = rssi
        if advPacketMgr.parseAdvPacket(advData, rssi: rssi) {
            if let system = advPacketMgr.getAdvPacket(KGAdvType.system) as? KGAdvPacketSystem {
                wifiMac = system.macAddress
                wifiIpAddress = system.ipAddress
                wifiModel = system.model
                wifiFirmwareVersion = system.firmwareVersion
                wifiHardwareVersion = system.hardwareVersion
                connectable = system.connectable
                return true
            }
        }
        return false
    }

    /// Connect to the gateway. Call setLocalPassword before authenticate/startConfig.
    @discardableResult
    public func connectEnhanced(_ timeout: Double, delegate: KGConnStateDelegate?) -> Bool {
        guard let central = gatewayMgr?.cbCentralMgr,
              let peripheral = cbPeripheral,
              state == .disconnected,
              timeout > 3.0 else {
            NSLog("KGatewayDevice connectEnhanced: invalid state or parameters")
            return false
        }
        self.delegate = delegate
        resetLocalSecurity()
        state = .connecting
        peripheral.delegate = self
        central.connect(peripheral, options: nil)

        connectingTimer?.invalidate()
        connectingTimer = Timer.scheduledTimer(withTimeInterval: timeout, repeats: false) { [weak self] _ in
            guard let self = self, self.state == .connecting else { return }
            NSLog("KGatewayDevice connecting timeout")
            self.state = .disconnected
            self.resetLocalSecurity()
            self.delegate?.onConnStateChange(self, state: .disconnected, evt: .connTimeout)
        }
        delegate?.onConnStateChange(self, state: state, evt: .connNull)
        return true
    }

    public func disconnect() {
        closeBeacon(reason: .connManualDisconnecting)
    }

    public func setConnStateDelegate(_ connectCallback: KGConnStateDelegate?) {
        delegate = connectCallback
    }

    /// Password for LocalSec (label / user password). Required before authenticate/startConfig.
    public func setLocalPassword(_ password: String?) {
        localPassword = password
        secSession?.setPassword(password)
    }

    @discardableResult
    public func switchLocalSecKey(_ newPassword: String) -> Bool {
        guard let session = secSession, session.switchKeyKeepingSession(newPassword) else { return false }
        localPassword = newPassword
        return true
    }

    public func resetLocalSecurity() {
        secSession?.reset()
        secSession = nil
    }

    /// After GATT is connected, run hello → auth immediately.
    public func authenticate(_ callback: KGActionCommandCallback?) {
        let session = ensureSecSession()
        session.setPassword(localPassword)
        if session.password == nil || session.password?.isEmpty == true {
            callback?(false, nil, KGException(KGErrorCode.cfgLocalPasswordMissing,
                                              "call setLocalPassword before authenticate"))
            return
        }
        session.handshake { result in
            switch result {
            case .success:
                callback?(true, nil, nil)
            case let .failure(err):
                callback?(false, nil, KGException(err.code, err.message))
            }
        }
    }

    /// Send a configuration / control JSON command over the encrypted BLE LocalSec channel.
    /// Do not hard-code seq; LocalSecSession assigns increasing sequence numbers.
    public func startConfig(_ msg: [String: Any], callback: KGActionCommandCallback?) {
        let session = ensureSecSession()
        session.setPassword(localPassword)
        if session.password == nil || session.password?.isEmpty == true {
            callback?(false, nil, KGException(KGErrorCode.cfgLocalPasswordMissing,
                                              "call setLocalPassword before startConfig"))
            return
        }
        session.submit(msg) { result in
            switch result {
            case let .success(plain):
                let data = try? JSONSerialization.data(withJSONObject: plain, options: [])
                callback?(true, data, nil)
            case let .failure(err):
                callback?(false, nil, KGException(err.code, err.message))
            }
        }
    }

    private func ensureSecSession() -> LocalSecSession {
        if let secSession = secSession { return secSession }
        let session = LocalSecSession(channel: "ble") { [weak self] payload, cb in
            self?.sendSecurePayload(payload, completion: cb)
        }
        secSession = session
        return session
    }

    private func sendSecurePayload(_ payload: String, completion: @escaping (LocalSecSession.TransportResult) -> Void) {
        guard let data = payload.data(using: .utf8) else {
            completion(LocalSecSession.TransportResult(success: false, body: nil,
                                                       error: LocalSecError(code: LocalSecError.errLocal, message: "bad payload")))
            return
        }
        let helloProbe = payload.contains("\"msg\":\"hello\"")
        startWriteCfgValue(data, timeout: helloProbe ? 3.0 : nil) { response, error in
            if let response = response, let text = String(data: response, encoding: .utf8) {
                completion(LocalSecSession.TransportResult(success: true, body: text, error: nil))
            } else {
                completion(LocalSecSession.TransportResult(success: false, body: nil,
                                                           error: LocalSecError(code: LocalSecError.errTimeout,
                                                                                message: error?.localizedDescription ?? "no response")))
            }
        }
    }

    private func startWriteCfgValue(_ data: Data, timeout: TimeInterval?, completion: @escaping (Data?, Error?) -> Void) {
        if writeCfgTimer?.isValid == true || !isConnected() {
            completion(nil, KGException(KGErrorCode.cfgBusy, "write busy or not connected"))
            return
        }
        cfgResponseMsg = Data()
        writeCfgMsg = data
        writeCfgMsg?.append(0x0A)
        writeCfgLen = 0
        writeLastCfgLen = 0
        cfgCompleteFunc = completion
        writeNextCfgData()

        let wait = timeout ?? max(KGatewayDevice.maxReadCfgTimeout, min(90.0, Double(data.count) / 100.0 + 15.0))
        writeCfgTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in
            guard let self = self, let cfgComplete = self.cfgCompleteFunc else { return }
            self.writeCfgLen = 0
            self.writeCfgMsg = nil
            self.cfgCompleteFunc = nil
            cfgComplete(nil, KGException(KGErrorCode.cfgTimeout, "Read parameters from device timeout"))
        }
    }

    private func writeNextCfgData() {
        guard let peripheral = cbPeripheral,
              let tx = txCharacteristic,
              let pending = writeCfgMsg else { return }
        if writeCfgLen >= pending.count {
            return
        }
        let mtu = min(peripheral.maximumWriteValueLength(for: .withResponse), 240) - 3
        let end = min(writeCfgLen + mtu, pending.count)
        let chunk = pending.subdata(in: writeCfgLen..<end)
        writeLastCfgLen = chunk.count
        peripheral.writeValue(chunk, for: tx, type: .withResponse)
    }

    private func handleBeaconNtfData(_ data: Data) {
        guard let cfgComplete = cfgCompleteFunc, let cfgTimer = writeCfgTimer else { return }
        if (cfgResponseMsg?.count ?? 0) + data.count > maxBufferDataSize { return }
        cfgResponseMsg?.append(data)
        if cfgResponseMsg?.last == 0x0A {
            cfgTimer.invalidate()
            writeCfgTimer = nil
            writeCfgLen = 0
            writeCfgMsg = nil
            cfgCompleteFunc = nil
            cfgComplete(cfgResponseMsg, nil)
        }
    }

    func handleCentralBLEEvent(_ newState: CBPeripheralState) {
        if newState == .connected {
            if state == .connecting {
                cbPeripheral?.delegate = self
                cbPeripheral?.discoverServices([KGUtility.kgCfgServiceUUID])
            }
        } else if newState == .disconnected {
            if state == .disconnecting {
                finishDisconnect(reason: closeReason)
            } else if state == .connecting || state == .connected {
                closeBeacon(reason: .connException)
            }
        }
    }

    private func closeBeacon(reason: KGConnectionEvent) {
        closeReason = reason
        writeCfgMsg = nil
        connectingTimer?.invalidate()
        disconnectingTimer?.invalidate()
        writeCfgTimer?.invalidate()

        if let peripheral = cbPeripheral,
           peripheral.state == .connecting || peripheral.state == .connected {
            NSLog("Disconnecting gateway reason=%d", reason.rawValue)
            gatewayMgr?.cbCentralMgr.cancelPeripheralConnection(peripheral)
            disconnectingTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: false) { [weak self] _ in
                self?.finishDisconnect(reason: reason)
            }
            if state != .disconnecting {
                state = .disconnecting
                delegate?.onConnStateChange(self, state: state, evt: reason)
            }
        } else {
            finishDisconnect(reason: reason)
        }
    }

    private func finishDisconnect(reason: KGConnectionEvent) {
        disconnectingTimer?.invalidate()
        connectingTimer?.invalidate()
        if state != .disconnected {
            state = .disconnected
            resetLocalSecurity()
            delegate?.onConnStateChange(self, state: state, evt: reason)
        }
    }

    private func notifyConnectSuccess() {
        connectingTimer?.invalidate()
        state = .connected
        NSLog("Connect to %@ complete", name ?? uuidString ?? "?")
        delegate?.onConnStateChange(self, state: state, evt: .connSuccess)
    }
}

extension KGatewayDevice: CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if error != nil {
            closeBeacon(reason: .connException)
            return
        }
        guard let services = peripheral.services, !services.isEmpty else {
            closeBeacon(reason: .connException)
            return
        }
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if error != nil {
            closeBeacon(reason: .connException)
            return
        }
        guard service.uuid == KGUtility.kgCfgServiceUUID else { return }
        guard let tx = KGUtility.findCharacteristic(uuid: KGUtility.kgWriteCharUUID, service: service) else {
            closeBeacon(reason: .connServiceNotSupport)
            return
        }
        txCharacteristic = tx
        guard let rx = KGUtility.findCharacteristic(uuid: KGUtility.kgNtfCharUUID, service: service) else {
            closeBeacon(reason: .connServiceNotSupport)
            return
        }
        peripheral.setNotifyValue(true, for: rx)
    }

    public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if error != nil {
            closeBeacon(reason: .connException)
            return
        }
        if characteristic == txCharacteristic {
            writeCfgLen += writeLastCfgLen
            DispatchQueue.main.async { self.writeNextCfgData() }
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if error != nil {
            closeBeacon(reason: .connException)
            return
        }
        guard let data = characteristic.value, !data.isEmpty,
              characteristic.uuid == KGUtility.kgNtfCharUUID else { return }
        DispatchQueue.main.async { self.handleBeaconNtfData(data) }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if error != nil {
            closeBeacon(reason: .connException)
            return
        }
        if characteristic.isNotifying, state == .connecting {
            notifyConnectSuccess()
        }
    }
}
