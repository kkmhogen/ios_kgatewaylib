//
//  KGAdvPacketBase.swift
//  kgatewaylib
//

import Foundation

open class KGAdvPacketBase: NSObject {
    public private(set) var name: String?
    public private(set) var rssi: Int8 = -100
    public private(set) var connectable: Bool = false

    public required override init() {
        super.init()
    }

    open func getAdvType() -> Int {
        return KGAdvType.advNull
    }

    @discardableResult
    open func parseAdvPacket(_ data: Data, index: Int) -> Bool {
        return true
    }

    func updateBasicInfo(_ name: String?, rssi: Int8, isConnect: Bool) {
        self.name = name
        self.rssi = rssi
        self.connectable = isConnect
    }
}
