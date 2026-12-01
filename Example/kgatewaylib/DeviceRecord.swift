//
//  DeviceRecord.swift
//  kgatewaylib_Example
//

import Foundation

struct DeviceRecord: Codable {
    var wifiMac: String
    var bleUUID: String
    var name: String
    var password: String
    var ipAddress: String
    var hardwareVersion: String
    var softwareVersion: String
    var bleSoftwareVersion: String
    var missCount: Int

    init(wifiMac: String,
         bleUUID: String,
         name: String,
         password: String,
         ipAddress: String = "0.0.0.0",
         hardwareVersion: String = "",
         softwareVersion: String = "",
         bleSoftwareVersion: String = "",
         missCount: Int = 0) {
        self.wifiMac = wifiMac
        self.bleUUID = bleUUID
        self.name = name
        self.password = password
        self.ipAddress = ipAddress
        self.hardwareVersion = hardwareVersion
        self.softwareVersion = softwareVersion
        self.bleSoftwareVersion = bleSoftwareVersion
        self.missCount = missCount
    }
}
