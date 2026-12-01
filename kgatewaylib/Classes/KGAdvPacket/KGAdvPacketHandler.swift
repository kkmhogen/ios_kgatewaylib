//
//  KGAdvPacketHandler.swift
//  kgatewaylib
//

import CoreBluetooth
import Foundation
// CBAdvertisementData* keys used when parsing scan responses.

final class KGAdvPacketHandler {
    private(set) var advPackets = [Int: KGAdvPacketBase]()

    func getAdvPacket(_ advType: Int) -> KGAdvPacketBase? {
        return advPackets[advType]
    }

    func removeAdvPacket() {
        advPackets.removeAll()
    }

    @discardableResult
    func parseAdvPacket(_ advData: [String: Any], rssi: Int8) -> Bool {
        let deviceName = advData[CBAdvertisementDataLocalNameKey] as? String
            ?? advData["kCBAdvDataLocalName"] as? String
        // iOS may omit isConnectable on some advertisement events; default to true.
        let isConnect: Bool
        if let n = advData[CBAdvertisementDataIsConnectable] as? NSNumber {
            isConnect = n.boolValue
        } else if let n = advData["kCBAdvDataIsConnectable"] as? NSNumber {
            isConnect = n.boolValue
        } else {
            isConnect = true
        }

        var advType = KGAdvType.advNull
        var packetData: Data?

        let mfg = advData[CBAdvertisementDataManufacturerDataKey] as? Data
            ?? advData["kCBAdvDataManufacturerData"] as? Data
        if let mfg = mfg,
           mfg.count >= KGAdvPacketSystem.minAdvPacketLen,
           mfg[0] == 0x53, mfg[1] == 0x0A, mfg[2] == 0x24 {
            advType = KGAdvType.system
            packetData = mfg
        }

        guard let data = packetData, advType != KGAdvType.advNull else {
            return false
        }

        var packet = advPackets[advType]
        if packet == nil {
            packet = KGAdvPacketSystem()
            advPackets[advType] = packet
        }
        if packet!.parseAdvPacket(data, index: 3) {
            packet!.updateBasicInfo(deviceName, rssi: rssi, isConnect: isConnect)
            return true
        }
        return false
    }
}
