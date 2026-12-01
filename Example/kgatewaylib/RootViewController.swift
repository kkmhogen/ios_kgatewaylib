//
//  RootViewController.swift
//  kgatewaylib_Example
//
//  Main page: saved device list with periodic BLE presence scan.
//

import UIKit
import kgatewaylib

final class RootViewController: UIViewController, KGatewayMgrDelegate, KGConnStateDelegate {
    private let store = DeviceStore()
    private var devices: [DeviceRecord] = []
    private var presentWifiMacs = Set<String>()
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let emptyLabel = UILabel()
    private let mgr = KGatewayMgr.sharedBeaconManager()
    private var periodTimer: Timer?
    private var stopScanTimer: Timer?
    private var pendingRecord: DeviceRecord?
    private var pendingPassword: String?
    private var connectingScan = false

    private let periodSec: TimeInterval = 30
    private let scanSec: TimeInterval = 4

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "KGateway Demo"
        view.backgroundColor = .systemBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Add device",
                                                            style: .plain,
                                                            target: self,
                                                            action: #selector(addDevice))

        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(DeviceTableViewCell.self, forCellReuseIdentifier: DeviceTableViewCell.reuseId)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        emptyLabel.text = "No devices yet.\nTap Add device to provision a gateway."
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            emptyLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24)
        ])

        reloadFromStore()
        if !ProcessInfo.processInfo.arguments.contains("-BleSmokeTest") {
            mgr.delegate = self
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadFromStore()
        if ProcessInfo.processInfo.arguments.contains("-BleSmokeTest") {
            return
        }
        mgr.delegate = self
        if !connectingScan {
            startPeriodLoop()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if !connectingScan {
            periodTimer?.invalidate()
            stopScanTimer?.invalidate()
            mgr.stopScanning()
        }
    }

    private func reloadFromStore() {
        devices = store.loadAll()
        tableView.reloadData()
        emptyLabel.isHidden = !devices.isEmpty
        tableView.isHidden = devices.isEmpty
    }

    private func startPeriodLoop() {
        periodTimer?.invalidate()
        startPeriodScan()
        periodTimer = Timer.scheduledTimer(withTimeInterval: periodSec, repeats: true) { [weak self] _ in
            self?.startPeriodScan()
        }
    }

    private func startPeriodScan() {
        guard !connectingScan else { return }
        presentWifiMacs.removeAll()
        _ = mgr.startScanning(nil, minRssi: -100)
        stopScanTimer?.invalidate()
        stopScanTimer = Timer.scheduledTimer(withTimeInterval: scanSec, repeats: false) { [weak self] _ in
            guard let self = self, !self.connectingScan else { return }
            self.mgr.stopScanning()
            self.applyMissCounts()
        }
    }

    private func applyMissCounts() {
        for i in 0..<devices.count {
            let key = normalize(devices[i].wifiMac)
            if presentWifiMacs.contains(key) {
                devices[i].missCount = 0
            } else {
                devices[i].missCount += 1
            }
        }
        store.saveAll(devices)
        tableView.reloadData()
    }

    private func normalize(_ mac: String) -> String {
        mac.uppercased().replacingOccurrences(of: ":", with: "")
    }

    @objc private func addDevice() {
        let vc = AddDeviceViewController()
        navigationController?.pushViewController(vc, animated: true)
    }

    func onBeaconDiscovered(_ beacons: [KGatewayDevice]) {
        if connectingScan, let pending = pendingRecord {
            let key = normalize(pending.wifiMac)
            if let device = beacons.first(where: { normalize($0.wifiMac ?? "") == key }) {
                connectFound(device)
                return
            }
        }

        var changed = false
        for beacon in beacons {
            guard let wifiMac = beacon.wifiMac else { continue }
            let key = normalize(wifiMac)
            presentWifiMacs.insert(key)
            if let idx = devices.firstIndex(where: { normalize($0.wifiMac) == key }) {
                let name = beacon.name ?? devices[idx].name
                let ip = beacon.wifiIpAddress ?? devices[idx].ipAddress
                if devices[idx].name != name || devices[idx].ipAddress != ip {
                    devices[idx].name = name
                    devices[idx].ipAddress = ip
                    if let uuid = beacon.uuidString { devices[idx].bleUUID = uuid }
                    changed = true
                }
            }
        }
        if changed {
            store.saveAll(devices)
            tableView.reloadData()
        }
    }

    private func promptConnect(_ record: DeviceRecord) {
        let alert = UIAlertController(title: "Connect",
                                      message: "Put the device into BLE configurable advertising, then tap OK.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "OK", style: .default, handler: { [weak self] _ in
            self?.beginConnect(record, password: record.password)
        }))
        present(alert, animated: true)
    }

    private func beginConnect(_ record: DeviceRecord, password: String) {
        pendingRecord = record
        pendingPassword = password
        connectingScan = true
        periodTimer?.invalidate()
        HUD.show(on: view, message: "Connecting...")
        mgr.delegate = self
        _ = mgr.startScanning(record.wifiMac, minRssi: -100)
        stopScanTimer?.invalidate()
        stopScanTimer = Timer.scheduledTimer(withTimeInterval: 8.0, repeats: false) { [weak self] _ in
            guard let self = self, self.connectingScan else { return }
            self.mgr.stopScanning()
            self.connectingScan = false
            HUD.hide()
            self.showError("Device not found. Make sure it is advertising.")
            self.pendingRecord = nil
            self.startPeriodLoop()
        }
    }

    private func connectFound(_ device: KGatewayDevice) {
        mgr.stopScanning()
        stopScanTimer?.invalidate()
        connectingScan = false
        guard let password = pendingPassword else { return }
        device.setLocalPassword(password)
        _ = device.connectEnhanced(20, delegate: self)
    }

    func onConnStateChange(_ device: KGatewayDevice, state: KGConnState, evt: KGConnectionEvent) {
        if state == .connected {
            device.authenticate { [weak self] ok, _, error in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if !ok {
                        HUD.hide()
                        device.disconnect()
                        self.askPasswordAgain(error?.message ?? "Authentication failed")
                        return
                    }
                    device.startConfig(["msg": "getPara"]) { ok2, data, error2 in
                        DispatchQueue.main.async {
                            HUD.hide()
                            guard ok2, let data = data,
                                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                                self.showError(error2?.message ?? "getPara failed")
                                device.disconnect()
                                self.pendingRecord = nil
                                self.startPeriodLoop()
                                return
                            }
                            let record = self.pendingRecord!
                            self.pendingRecord = nil
                            let vc = DeviceViewController(device: device, record: record, para: obj)
                            self.navigationController?.pushViewController(vc, animated: true)
                            self.startPeriodLoop()
                        }
                    }
                }
            }
        } else if state == .disconnected, evt == .connTimeout || evt == .connException {
            HUD.hide()
            showError("Connection failed")
            pendingRecord = nil
            connectingScan = false
            startPeriodLoop()
        }
    }

    private func askPasswordAgain(_ message: String) {
        guard let record = pendingRecord else { return }
        let alert = UIAlertController(title: "Password error", message: message, preferredStyle: .alert)
        alert.addTextField {
            $0.isSecureTextEntry = true
            $0.placeholder = "Local password"
            $0.text = LocalSecCrypto.defaultPassword
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: { [weak self] _ in
            self?.pendingRecord = nil
            self?.startPeriodLoop()
        }))
        alert.addAction(UIAlertAction(title: "Retry", style: .default, handler: { [weak self] _ in
            let pwd = alert.textFields?.first?.text ?? ""
            self?.beginConnect(record, password: pwd)
        }))
        present(alert, animated: true)
    }

    private func showError(_ message: String) {
        let alert = UIAlertController(title: "Error", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

extension RootViewController: UITableViewDataSource, UITableViewDelegate {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        devices.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: DeviceTableViewCell.reuseId,
                                                 for: indexPath) as! DeviceTableViewCell
        let record = devices[indexPath.row]
        cell.configure(record: record, blePresent: record.missCount < 3)
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        promptConnect(devices[indexPath.row])
    }

    func tableView(_ tableView: UITableView,
                   commit editingStyle: UITableViewCell.EditingStyle,
                   forRowAt indexPath: IndexPath) {
        if editingStyle == .delete {
            let mac = devices[indexPath.row].wifiMac
            store.remove(wifiMac: mac)
            devices.remove(at: indexPath.row)
            tableView.deleteRows(at: [indexPath], with: .automatic)
            emptyLabel.isHidden = !devices.isEmpty
            tableView.isHidden = devices.isEmpty
        }
    }
}
