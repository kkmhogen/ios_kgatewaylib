//
//  DeviceStore.swift
//  kgatewaylib_Example
//
//  Demo stores the password in plain UserDefaults for simplicity.
//  Production apps should encrypt it.
//

import Foundation

final class DeviceStore {
    private let key = "kgateway.demo.devices"
    private let wifiSSIDKey = "kgateway.demo.lastWifiSSID"
    private let wifiPasswordKey = "kgateway.demo.lastWifiPassword"
    private let defaults = UserDefaults.standard

    var lastWifiSSID: String {
        get { defaults.string(forKey: wifiSSIDKey) ?? "" }
        set { defaults.set(newValue, forKey: wifiSSIDKey) }
    }

    var lastWifiPassword: String {
        get { defaults.string(forKey: wifiPasswordKey) ?? "" }
        set { defaults.set(newValue, forKey: wifiPasswordKey) }
    }

    func saveWifiCredentials(ssid: String, password: String) {
        lastWifiSSID = ssid
        lastWifiPassword = password
    }

    func loadAll() -> [DeviceRecord] {
        guard let data = defaults.data(forKey: key),
              let list = try? JSONDecoder().decode([DeviceRecord].self, from: data) else {
            return []
        }
        return list
    }

    func saveAll(_ devices: [DeviceRecord]) {
        if let data = try? JSONEncoder().encode(devices) {
            defaults.set(data, forKey: key)
        }
    }

    func upsert(_ record: DeviceRecord) {
        var list = loadAll()
        let norm = record.wifiMac.uppercased().replacingOccurrences(of: ":", with: "")
        if let idx = list.firstIndex(where: {
            $0.wifiMac.uppercased().replacingOccurrences(of: ":", with: "") == norm
        }) {
            list[idx] = record
        } else {
            list.append(record)
        }
        saveAll(list)
    }

    func remove(wifiMac: String) {
        let norm = wifiMac.uppercased().replacingOccurrences(of: ":", with: "")
        var list = loadAll()
        list.removeAll {
            $0.wifiMac.uppercased().replacingOccurrences(of: ":", with: "") == norm
        }
        saveAll(list)
    }
}
