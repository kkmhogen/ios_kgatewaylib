//
//  BleSmokeTest.swift
//  kgatewaylib_Example
//
//  Launch with argument -BleSmokeTest to scan, connect, and authenticate once.
//

import CoreBluetooth
import Foundation
import kgatewaylib
import UIKit

final class BleSmokeTest: NSObject, KGatewayMgrDelegate, KGConnStateDelegate {
    static let shared = BleSmokeTest()
    private let mgr = KGatewayMgr.sharedBeaconManager()
    private var device: KGatewayDevice?
    private var finished = false
    private var scanStarted = false

    func runIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("-BleSmokeTest") else { return }
        NSLog("BleSmokeTest: starting")
        mgr.delegate = self
        tryStartScan()
        // Retry until Bluetooth is ready.
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
            guard let self = self else { timer.invalidate(); return }
            if self.scanStarted || self.finished {
                timer.invalidate()
                return
            }
            self.tryStartScan()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) { [weak self] in
            self?.fail("timeout waiting for device")
        }
    }

    private func tryStartScan() {
        guard !scanStarted else { return }
        let rc = mgr.startScanning(nil, minRssi: -100)
        if rc == 0 {
            scanStarted = true
            NSLog("BleSmokeTest: scan started")
        } else {
            NSLog("BleSmokeTest: scan not ready code=%d state=%d cb=%d auth=%d",
                  rc,
                  mgr.centralBLEState.rawValue,
                  mgr.cbCentralMgr.state.rawValue,
                  CBCentralManager.authorization.rawValue)
        }
    }

    func onCentralBleStateChange(_ state: KGCentralMgrState) {
        NSLog("BleSmokeTest: ble state=%d", state.rawValue)
        if state == .powerOn {
            tryStartScan()
        }
    }

    func onBeaconDiscovered(_ beacons: [KGatewayDevice]) {
        guard !finished, let first = beacons.first else { return }
        finished = true
        mgr.stopScanning()
        device = first
        NSLog("BleSmokeTest: found %@ mac=%@ ip=%@ rssi=%d",
              first.name ?? "?", first.wifiMac ?? "?", first.wifiIpAddress ?? "?", first.rssi)
        first.setLocalPassword(LocalSecCrypto.defaultPassword)
        _ = first.connectEnhanced(20, delegate: self)
    }

    func onConnStateChange(_ device: KGatewayDevice, state: KGConnState, evt: KGConnectionEvent) {
        NSLog("BleSmokeTest: conn state=%d evt=%d", state.rawValue, evt.rawValue)
        if state == .connected {
            device.authenticate { ok, _, error in
                if ok {
                    NSLog("BleSmokeTest: PASS auth ok ble_ver=%@", device.getBleSoftwareVersion() ?? "none")
                    device.disconnect()
                    exit(0)
                } else {
                    NSLog("BleSmokeTest: FAIL auth %@", error?.message ?? "?")
                    device.disconnect()
                    exit(1)
                }
            }
        } else if state == .disconnected, evt == .connTimeout || evt == .connException {
            fail("connect failed evt=\(evt.rawValue)")
        }
    }

    private func fail(_ message: String) {
        if device != nil { return }
        if finished { return }
        finished = true
        NSLog("BleSmokeTest: FAIL %@", message)
        exit(2)
    }
}
