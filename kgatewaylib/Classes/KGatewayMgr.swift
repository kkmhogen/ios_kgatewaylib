//
//  KGatewayMgr.swift
//  kgatewaylib
//
//  BLE scan manager for KGateway devices.
//

import CoreBluetooth
import Foundation

public enum KGCentralMgrState: Int {
    case powerOn = 0
    case powerOff = 1
    case unauthorized = 2
    case unknown = 3
}

public protocol KGatewayMgrDelegate: AnyObject {
    func onBeaconDiscovered(_ beacons: [KGatewayDevice])
    func onCentralBleStateChange(_ state: KGCentralMgrState)
    func onScanFailed(_ errorCode: Int)
}

public extension KGatewayMgrDelegate {
    func onCentralBleStateChange(_ state: KGCentralMgrState) {}
    func onScanFailed(_ errorCode: Int) {}
}

public final class KGatewayMgr: NSObject {
    public static let scanErrorNoPermission = 0x1
    public static let scanErrorBleNotEnable = 0x2
    public static let scanErrorUnknown = 0x3

    public weak var delegate: KGatewayMgrDelegate? {
        didSet {
            // CBCentralManager may have already delivered didUpdateState before the
            // app assigned a delegate; push the current state immediately.
            if cbCentralMgr != nil {
                delegate?.onCentralBleStateChange(centralBLEState)
            }
        }
    }

    public private(set) var cbCentralMgr: CBCentralManager!
    public private(set) var beacons = [String: KGatewayDevice]()

    private static var sharedInstance: KGatewayMgr?
    private var allBeacons = [String: KGatewayDevice]()
    private var ntfBeacons = [String: KGatewayDevice]()
    private var scanMacFilter: String?
    private var scanRSSIFilter: Int = -100
    private var periodTimer: Timer?
    private let reportInterval = 0.3

    public static func sharedBeaconManager() -> KGatewayMgr {
        if let sharedInstance = sharedInstance {
            return sharedInstance
        }
        let mgr = KGatewayMgr()
        sharedInstance = mgr
        return mgr
    }

    public static func clearBeaconManager() {
        sharedInstance?.stopScanning()
        sharedInstance?.delegate = nil
        sharedInstance = nil
    }

    private override init() {
        super.init()
        cbCentralMgr = CBCentralManager(delegate: self, queue: nil)
    }

    public var isScanning: Bool { cbCentralMgr.isScanning }

    public var centralBLEState: KGCentralMgrState {
        switch cbCentralMgr.state {
        case .poweredOn: return .powerOn
        case .poweredOff, .resetting: return .powerOff
        case .unauthorized: return .unauthorized
        default: return .unknown
        }
    }

    public func isBluetoothEnable() -> Bool {
        centralBLEState == .powerOn
    }

    public func clearFilter() {
        scanMacFilter = nil
        scanRSSIFilter = -100
    }

    public func clearBeacon() {
        for (_, device) in beacons {
            device.disconnect()
        }
        beacons.removeAll()
        allBeacons.removeAll()
        ntfBeacons.removeAll()
    }

    /// Look up a discovered device by Wi-Fi MAC (preferred) or CoreBluetooth UUID.
    public func getBeacon(_ key: String) -> KGatewayDevice? {
        if let d = beacons[key] { return d }
        let norm = KGUtility.normalizeMac(key)
        for (_, d) in beacons {
            if KGUtility.normalizeMac(d.wifiMac) == norm { return d }
            if d.uuidString?.caseInsensitiveCompare(key) == .orderedSame { return d }
        }
        return nil
    }

    public func getConnectedBeaconByWifiMac(_ wifiMac: String) -> KGatewayDevice? {
        let norm = KGUtility.normalizeMac(wifiMac)
        for (_, d) in beacons {
            if KGUtility.normalizeMac(d.wifiMac) == norm, d.isConnected() {
                return d
            }
        }
        return nil
    }

    /// Start scanning. Pass a Wi-Fi MAC to filter one device; pass nil to scan all gateways.
    @discardableResult
    public func startScanning(_ advMacAddress: String?, minRssi: Int) -> Int {
        if centralBLEState == .unauthorized {
            delegate?.onScanFailed(KGatewayMgr.scanErrorNoPermission)
            return KGatewayMgr.scanErrorNoPermission
        }
        if centralBLEState != .powerOn {
            delegate?.onScanFailed(KGatewayMgr.scanErrorBleNotEnable)
            return KGatewayMgr.scanErrorBleNotEnable
        }
        scanMacFilter = advMacAddress
        scanRSSIFilter = minRssi
        cbCentralMgr.stopScan()
        cbCentralMgr.delegate = self
        let options = [CBCentralManagerScanOptionAllowDuplicatesKey: NSNumber(value: true)]
        // Scan without a service UUID filter: some firmwares omit FFE0 from the AD
        // service list while still including KKM manufacturer data.
        cbCentralMgr.scanForPeripherals(withServices: nil, options: options)
        NSLog("KGatewayMgr start scanning filter=%@", advMacAddress ?? "all")
        return 0
    }

    public func stopScanning() {
        NSLog("KGatewayMgr stop scanning")
        cbCentralMgr.stopScan()
        periodTimer?.invalidate()
        periodTimer = nil
    }
}

extension KGatewayMgr: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        NSLog("KGatewayMgr CB state=%d auth=%d", central.state.rawValue, CBCentralManager.authorization.rawValue)
        delegate?.onCentralBleStateChange(centralBLEState)
    }

    public func centralManager(_ central: CBCentralManager,
                               didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any],
                               rssi RSSI: NSNumber) {
        // CoreBluetooth uses 127 for "RSSI unavailable"; do not drop those packets.
        if RSSI.intValue != 127, RSSI.intValue <= scanRSSIFilter { return }
        let mfg = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
            ?? advertisementData["kCBAdvDataManufacturerData"] as? Data
        guard let mfg = mfg,
              mfg.count >= KGAdvPacketSystem.minAdvPacketLen,
              mfg[0] == 0x53, mfg[1] == 0x0A, mfg[2] == 0x24 else {
            return
        }

        let uuid = peripheral.identifier.uuidString
        var device = allBeacons[uuid]
        if device == nil {
            device = KGatewayDevice()
            allBeacons[uuid] = device
        }
        guard device!.parseAdvPacket(advData: advertisementData, rssi: RSSI.int8Value) else { return }

        if let filter = scanMacFilter, !filter.isEmpty {
            let want = KGUtility.normalizeMac(filter)
            let got = KGUtility.normalizeMac(device!.wifiMac)
            if want != got { return }
        }

        beacons[uuid] = device
        device?.attach2Device(peripheral: peripheral, parent: self)
        ntfBeacons[uuid] = device

        // Batch discoveries briefly. Prefer asyncAfter over Timer so callbacks still
        // flush when the CB queue / runloop mode differs.
        if periodTimer == nil {
            periodTimer = Timer() // placeholder so only one flush is scheduled
            DispatchQueue.main.asyncAfter(deadline: .now() + reportInterval) { [weak self] in
                self?.periodTimer = nil
                self?.flushDiscoveries()
            }
        }
    }

    private func flushDiscoveries() {
        guard !ntfBeacons.isEmpty else { return }
        let list = Array(ntfBeacons.values)
        ntfBeacons.removeAll()
        delegate?.onBeaconDiscovered(list)
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        if let device = beacons[peripheral.identifier.uuidString] {
            device.handleCentralBLEEvent(peripheral.state)
        } else {
            cbCentralMgr.cancelPeripheralConnection(peripheral)
        }
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if let device = beacons[peripheral.identifier.uuidString] {
            device.handleCentralBLEEvent(.disconnected)
        }
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if let device = beacons[peripheral.identifier.uuidString] {
            device.handleCentralBLEEvent(.disconnected)
        }
    }
}
