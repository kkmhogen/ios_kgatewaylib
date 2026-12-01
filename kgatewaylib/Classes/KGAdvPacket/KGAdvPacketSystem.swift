//
//  KGAdvPacketSystem.swift
//  kgatewaylib
//

import Foundation

public class KGAdvPacketSystem: KGAdvPacketBase {
    public static let minAdvPacketLen = 18

    public private(set) var ipAddress: String?
    public private(set) var firmwareVersion: String = ""
    public private(set) var hardwareVersion: String = ""
    public private(set) var model: Int = 0
    public private(set) var macAddress: String?

    public required init() {
        super.init()
    }

    public override func getAdvType() -> Int {
        return KGAdvType.system
    }

    @discardableResult
    public override func parseAdvPacket(_ data: Data, index: Int) -> Bool {
        _ = super.parseAdvPacket(data, index: index)
        guard data.count >= index + 15 else { return false }
        var n = index

        model = Int(data[n]); n += 1
        hardwareVersion = String(format: "V%d.%d", data[n], data[n + 1]); n += 2
        firmwareVersion = String(format: "V%d.%d", data[n], data[n + 1]); n += 2
        macAddress = String(format: "%02X:%02X:%02X:%02X:%02X:%02X",
                            data[n], data[n + 1], data[n + 2],
                            data[n + 3], data[n + 4], data[n + 5])
        n += 6
        ipAddress = String(format: "%d.%d.%d.%d",
                           data[n], data[n + 1], data[n + 2], data[n + 3])
        return true
    }
}
