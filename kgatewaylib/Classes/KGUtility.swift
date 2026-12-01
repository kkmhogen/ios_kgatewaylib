//
//  KGUtility.swift
//  kgatewaylib
//

import CoreBluetooth
import Foundation

public enum KGUtility {
    public static let kkmManufactureId: UInt16 = 0x0A53

    public static let kgAdvServiceUUID = CBUUID(string: "0000FFE0-0000-1000-8000-00805f9b34fb")
    public static let kgCfgServiceUUID = CBUUID(string: "0000ABF0-0000-1000-8000-00805f9b34fb")
    public static let kgWriteCharUUID = CBUUID(string: "0000ABF1-0000-1000-8000-00805f9b34fb")
    public static let kgNtfCharUUID = CBUUID(string: "0000ABF2-0000-1000-8000-00805f9b34fb")

    public static func findService(peripheral: CBPeripheral?, uuid: CBUUID?) -> CBService? {
        guard let services = peripheral?.services else { return nil }
        return services.first { $0.uuid == uuid }
    }

    public static func findCharacteristic(uuid: CBUUID?, service: CBService?) -> CBCharacteristic? {
        guard let chars = service?.characteristics else { return nil }
        return chars.first { $0.uuid == uuid }
    }

    public static func bytesToMacString(_ src: [UInt8]) -> String? {
        guard !src.isEmpty else { return nil }
        return src.map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    public static func bytesToIPString(_ src: [UInt8]) -> String? {
        guard !src.isEmpty else { return nil }
        return src.map { String($0) }.joined(separator: ".")
    }

    public static func normalizeMac(_ mac: String?) -> String {
        guard let mac = mac else { return "" }
        return mac.uppercased().replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
    }
}
