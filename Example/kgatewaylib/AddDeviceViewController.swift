//
//  AddDeviceViewController.swift
//  kgatewaylib_Example
//
//  Provision Wi-Fi / Ethernet for an unconfigured gateway (IP = 0.0.0.0).
//

import UIKit
import kgatewaylib

final class AddDeviceViewController: UIViewController, KGatewayMgrDelegate, KGConnStateDelegate {
    private enum NetType: Int {
        case ethernet = 0
        case wifi = 1
    }

    private let mgr = KGatewayMgr.sharedBeaconManager()
    private let store = DeviceStore()
    private var scanned: [KGatewayDevice] = []
    private var pendingDevice: KGatewayDevice?
    private var pendingPassword: String?

    private let networkControl = UISegmentedControl(items: ["Ethernet", "Wi-Fi"])
    private let ssidField = UITextField()
    private let passwordField = UITextField()
    private let scanButton = UIButton(type: .system)
    private let scanSpinner = UIActivityIndicatorView(style: .medium)
    private let tableView = UITableView(frame: .zero, style: .plain)
    private var tableBottomConstraint: NSLayoutConstraint?
    private var isScanning = false

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Add device"
        view.backgroundColor = .systemBackground
        networkControl.selectedSegmentIndex = 1
        networkControl.addTarget(self, action: #selector(networkChanged), for: .valueChanged)

        configureField(ssidField, placeholder: "Wi-Fi SSID", returnKey: .next)
        configureField(passwordField, placeholder: "Wi-Fi password", returnKey: .done)
        passwordField.isSecureTextEntry = true
        ssidField.delegate = self
        passwordField.delegate = self

        scanSpinner.hidesWhenStopped = true
        scanButton.setTitle("Start BLE Scan", for: .normal)
        scanButton.addTarget(self, action: #selector(toggleScan), for: .touchUpInside)
        let scanRow = UIStackView(arrangedSubviews: [scanSpinner, scanButton])
        scanRow.axis = .horizontal
        scanRow.alignment = .center
        scanRow.spacing = 8
        scanRow.distribution = .fill

        tableView.dataSource = self
        tableView.delegate = self
        tableView.keyboardDismissMode = .onDrag
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "scan")

        let top = UIStackView(arrangedSubviews: [networkControl, ssidField, passwordField, scanRow])
        top.axis = .vertical
        top.spacing = 12
        top.translatesAutoresizingMaskIntoConstraints = false
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(top)
        view.addSubview(tableView)

        let bottom = tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        tableBottomConstraint = bottom
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            top.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            top.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            tableView.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 16),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottom,
            ssidField.heightAnchor.constraint(equalToConstant: 44),
            passwordField.heightAnchor.constraint(equalToConstant: 44),
            scanRow.heightAnchor.constraint(equalToConstant: 44)
        ])
        networkChanged()
        observeKeyboard()
        restoreWifiCredentials()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        mgr.delegate = self
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        view.endEditing(true)
        persistWifiCredentials()
        stopScan()
    }

    private func restoreWifiCredentials() {
        ssidField.text = store.lastWifiSSID
        passwordField.text = store.lastWifiPassword
    }

    private func persistWifiCredentials() {
        store.saveWifiCredentials(ssid: ssidField.text ?? "",
                                  password: passwordField.text ?? "")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func configureField(_ field: UITextField, placeholder: String, returnKey: UIReturnKeyType) {
        field.placeholder = placeholder
        field.borderStyle = .roundedRect
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.returnKeyType = returnKey
        field.inputAccessoryView = makeKeyboardToolbar()
    }

    private func makeKeyboardToolbar() -> UIToolbar {
        let bar = UIToolbar()
        bar.sizeToFit()
        let flex = UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil)
        let done = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(dismissKeyboard))
        bar.items = [flex, done]
        return bar
    }

    private func observeKeyboard() {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(keyboardWillChange(_:)),
                                               name: UIResponder.keyboardWillChangeFrameNotification,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(keyboardWillHide(_:)),
                                               name: UIResponder.keyboardWillHideNotification,
                                               object: nil)
    }

    @objc private func dismissKeyboard() {
        view.endEditing(true)
    }

    @objc private func keyboardWillChange(_ note: Notification) {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let converted = view.convert(frame, from: nil)
        let overlap = max(0, view.bounds.maxY - converted.minY)
        animateKeyboard(note, bottomInset: overlap)
    }

    @objc private func keyboardWillHide(_ note: Notification) {
        animateKeyboard(note, bottomInset: 0)
    }

    private func animateKeyboard(_ note: Notification, bottomInset: CGFloat) {
        let duration = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.25
        let curveRaw = (note.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? NSNumber)?.uintValue
            ?? UIView.AnimationOptions.curveEaseInOut.rawValue
        let options = UIView.AnimationOptions(rawValue: curveRaw << 16)
        tableBottomConstraint?.constant = -bottomInset
        UIView.animate(withDuration: duration, delay: 0, options: options) {
            self.view.layoutIfNeeded()
        }
    }

    @objc private func networkChanged() {
        let wifi = networkControl.selectedSegmentIndex == NetType.wifi.rawValue
        ssidField.isHidden = !wifi
        passwordField.isHidden = !wifi
    }

    @objc private func toggleScan() {
        if isScanning {
            stopScan()
        } else {
            startScan()
        }
    }

    private func startScan() {
        view.endEditing(true)
        if networkControl.selectedSegmentIndex == NetType.wifi.rawValue {
            guard let ssid = ssidField.text, !ssid.isEmpty else {
                showAlert("Enter Wi-Fi SSID")
                return
            }
            persistWifiCredentials()
        }
        scanned.removeAll()
        tableView.reloadData()
        mgr.delegate = self
        let rc = mgr.startScanning(nil, minRssi: -100)
        guard rc == 0 else {
            showAlert("Bluetooth not ready")
            return
        }
        setScanning(true)
    }

    private func stopScan() {
        mgr.stopScanning()
        setScanning(false)
    }

    private func setScanning(_ scanning: Bool) {
        isScanning = scanning
        if scanning {
            scanButton.setTitle("Stop BLE Scan", for: .normal)
            scanSpinner.startAnimating()
        } else {
            scanButton.setTitle("Start BLE Scan", for: .normal)
            scanSpinner.stopAnimating()
        }
    }

    func onBeaconDiscovered(_ beacons: [KGatewayDevice]) {
        for beacon in beacons {
            let ip = beacon.wifiIpAddress ?? "0.0.0.0"
            // Only unconfigured gateways during provisioning.
            guard ip == "0.0.0.0" else { continue }
            if scanned.contains(where: { $0.uuidString == beacon.uuidString }) { continue }
            scanned.append(beacon)
        }
        tableView.reloadData()
    }

    private func askPassword(for device: KGatewayDevice) {
        stopScan()
        let alert = UIAlertController(title: "Local password",
                                      message: device.wifiMac ?? device.name,
                                      preferredStyle: .alert)
        alert.addTextField {
            $0.isSecureTextEntry = true
            $0.text = LocalSecCrypto.defaultPassword
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Connect", style: .default, handler: { [weak self] _ in
            let pwd = alert.textFields?.first?.text ?? ""
            self?.connectAndProvision(device, password: pwd)
        }))
        present(alert, animated: true)
    }

    private func connectAndProvision(_ device: KGatewayDevice, password: String) {
        pendingDevice = device
        pendingPassword = password
        HUD.show(on: view, message: "Connecting...")
        stopScan()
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
                        self.showAlert(error?.message ?? "Wrong password")
                        return
                    }
                    self.sendProvision(device)
                }
            }
        } else if state == .disconnected, evt == .connTimeout || evt == .connException {
            HUD.hide()
            showAlert("Connection failed")
        }
    }

    private func sendProvision(_ device: KGatewayDevice) {
        var msg: [String: Any]
        if networkControl.selectedSegmentIndex == NetType.ethernet.rawValue {
            msg = [
                "msg": "config",
                "reboot": 1,
                "common": ["network_type": 0]
            ]
        } else {
            msg = [
                "msg": "config",
                "reboot": 1,
                "common": ["network_type": 1],
                "wifi": [
                    "type": 0,
                    "ssid": ssidField.text ?? "",
                    "password": passwordField.text ?? "",
                    "dhcp": 1
                ]
            ]
        }
        device.startConfig(msg) { [weak self] ok, data, error in
            DispatchQueue.main.async {
                HUD.hide()
                guard let self = self else { return }
                if !ok {
                    self.showAlert(error?.message ?? "Config failed")
                    device.disconnect()
                    return
                }
                var code = 0
                if let data = data,
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    code = (obj["code"] as? Int) ?? (obj["code"] as? NSNumber)?.intValue ?? 0
                }
                if code != 0 {
                    self.showAlert("Config rejected, code=\(code)")
                    device.disconnect()
                    return
                }
                let record = DeviceRecord(
                    wifiMac: device.wifiMac ?? "",
                    bleUUID: device.uuidString ?? "",
                    name: device.name ?? "KGateway",
                    password: self.pendingPassword ?? LocalSecCrypto.defaultPassword,
                    ipAddress: device.wifiIpAddress ?? "0.0.0.0",
                    hardwareVersion: device.wifiHardwareVersion ?? "",
                    softwareVersion: device.wifiFirmwareVersion ?? "",
                    bleSoftwareVersion: device.getBleSoftwareVersion() ?? ""
                )
                self.store.upsert(record)
                device.disconnect()
                let done = UIAlertController(title: "Success",
                                             message: "Device added. Please wait for reboot.",
                                             preferredStyle: .alert)
                done.addAction(UIAlertAction(title: "OK", style: .default, handler: { _ in
                    self.navigationController?.popViewController(animated: true)
                }))
                self.present(done, animated: true)
            }
        }
    }

    private func showAlert(_ message: String) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

extension AddDeviceViewController: UITableViewDataSource, UITableViewDelegate {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        scanned.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "scan", for: indexPath)
        let d = scanned[indexPath.row]
        cell.textLabel?.numberOfLines = 0
        cell.textLabel?.text = "\(d.name ?? "KGateway")\nWi-Fi MAC: \(d.wifiMac ?? "-")\nRSSI: \(d.rssi)"
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        view.endEditing(true)
        askPassword(for: scanned[indexPath.row])
    }
}

extension AddDeviceViewController: UITextFieldDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === ssidField {
            passwordField.becomeFirstResponder()
        } else {
            textField.resignFirstResponder()
        }
        return true
    }
}
