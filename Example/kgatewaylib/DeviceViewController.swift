//
//  DeviceViewController.swift
//  kgatewaylib_Example
//
//  Device configuration demos: MQTT / HTTP / cert / reboot / OTA / factory reset.
//

import UIKit
import kgatewaylib

final class DeviceViewController: UIViewController {
    private let device: KGatewayDevice
    private var record: DeviceRecord
    private var para: [String: Any]
    private let infoLabel = UILabel()
    private let stack = UIStackView()

    init(device: KGatewayDevice, record: DeviceRecord, para: [String: Any]) {
        self.device = device
        self.record = record
        self.para = para
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = record.name
        view.backgroundColor = .systemBackground

        infoLabel.numberOfLines = 0
        infoLabel.font = .systemFont(ofSize: 14)
        infoLabel.text = summaryText()

        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        infoLabel.translatesAutoresizingMaskIntoConstraints = false

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(infoLabel)
        scroll.addSubview(stack)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            infoLabel.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 16),
            infoLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            infoLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: infoLabel.bottomAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: scroll.bottomAnchor, constant: -24)
        ])

        addButton("Configure MQTT", action: #selector(cfgMQTT))
        addButton("Configure HTTP", action: #selector(cfgHTTP))
        addButton("Configure Certificate", action: #selector(cfgCert))
        addButton("Reboot", action: #selector(cfgReboot))
        addButton("Wi-Fi Upgrade URL", action: #selector(cfgUpgrade))
        addButton("Reset configuration", action: #selector(cfgReset), destructive: true)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isMovingFromParent, device.isConnected() {
            device.disconnect()
        }
    }

    private func summaryText() -> String {
        let common = para["common"] as? [String: Any]
        let model = (para["model"] as? String) ?? "\(device.wifiModel ?? 0)"
        let soft = (para["sw_ver"] as? String) ?? record.softwareVersion
        let hard = (para["hw_ver"] as? String) ?? record.hardwareVersion
        let ble = device.getBleSoftwareVersion() ?? record.bleSoftwareVersion
        let wan = common?["network_type"] as? Int
        let wanText = wan == 0 ? "Ethernet" : (wan == 1 ? "Wi-Fi" : "Unknown")
        let proto = (common?["protocol"] as? String) ?? "-"
        return """
        Model: \(model)
        Software: \(soft)
        Hardware: \(hard)
        BLE: \(ble)
        WAN: \(wanText)
        Access: \(proto)
        Wi-Fi MAC: \(record.wifiMac)
        """
    }

    private func addButton(_ title: String, action: Selector, destructive: Bool = false) {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 17, weight: .medium)
        if destructive {
            button.setTitleColor(.systemRed, for: .normal)
            button.backgroundColor = UIColor.systemRed.withAlphaComponent(0.1)
        } else {
            button.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.1)
        }
        button.layer.cornerRadius = 8
        button.heightAnchor.constraint(equalToConstant: 48).isActive = true
        button.addTarget(self, action: action, for: .touchUpInside)
        stack.addArrangedSubview(button)
    }

    @objc private func cfgMQTT() {
        let msg: [String: Any] = [
            "msg": "config",
            "mqtt": [
                "mhost": "api.kkmiot.com",
                "mport": 61613,
                "publish_topic": "kbeacon/mydevice{mac}",
                "client_id": "{mac}",
                "musername": "kkmtest",
                "mpassword": "testpassword",
                "mssl": 0
            ],
            "common": ["protocol": "mqtt"]
        ]
        send(msg)
    }

    @objc private func cfgHTTP() {
        let msg: [String: Any] = [
            "msg": "config",
            "http": [
                "hurl": "http://api.kkmiot.cn:8091/postdata",
                "hssl": 0
            ],
            "common": ["protocol": "http"]
        ]
        send(msg)
    }

    @objc private func cfgCert() {
        let vc = CertConfigViewController(device: device)
        navigationController?.pushViewController(vc, animated: true)
    }

    @objc private func cfgReboot() {
        send(["msg": "reboot"])
    }

    @objc private func cfgUpgrade() {
        let msg: [String: Any] = [
            "msg": "upgrade",
            "url": "http://download.kkmiot.com:8091/KGatewayFirmware/xxx.bin",
            "keep": 1
        ]
        send(msg)
    }

    @objc private func cfgReset() {
        let a = UIAlertController(
            title: "Reset configuration",
            message: "Restore factory settings? The gateway will reboot automatically. Wi-Fi and cloud settings will be cleared.",
            preferredStyle: .alert
        )
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        a.addAction(UIAlertAction(title: "Reset configuration", style: .destructive, handler: { [weak self] _ in
            // Device restores factory settings and reboots by itself.
            self?.send(["msg": "clrConfig"], closesPage: true,
                       successMessage: "Factory reset sent. Device is rebooting. Returning to device list.")
        }))
        present(a, animated: true)
    }

    private func send(_ msg: [String: Any],
                      closesPage: Bool = false,
                      successMessage: String? = nil) {
        HUD.show(on: view, message: "Sending...")
        let msgType = msg["msg"] as? String
        let shouldClose = closesPage || msgType == "reboot" || msgType == "clrConfig"
        device.startConfig(msg) { [weak self] ok, data, error in
            DispatchQueue.main.async {
                HUD.hide()
                guard let self = self else { return }
                if !ok {
                    self.alert(error?.message ?? "Command failed")
                    return
                }
                var needReboot = false
                if let data = data,
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    let code = (obj["code"] as? Int) ?? (obj["code"] as? NSNumber)?.intValue ?? 0
                    if code != 0 {
                        self.alert("Rejected, code=\(code)")
                        return
                    }
                    needReboot = ((obj["need_reboot"] as? Int) ?? (obj["need_reboot"] as? NSNumber)?.intValue ?? 0) == 1
                }
                if shouldClose {
                    let text = successMessage
                        ?? (msgType == "clrConfig"
                            ? "Factory reset sent. Device is rebooting. Returning to device list."
                            : "Reboot command sent. Returning to device list.")
                    self.finishAfterReboot(message: text)
                    return
                }
                if needReboot {
                    self.alert("Success. Reboot required for changes to take effect.")
                } else {
                    self.alert(successMessage ?? "Success")
                }
            }
        }
    }

    private func finishAfterReboot(message: String) {
        if device.isConnected() {
            device.disconnect()
        }
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default, handler: { [weak self] _ in
            self?.navigationController?.popViewController(animated: true)
        }))
        present(a, animated: true)
    }

    private func alert(_ message: String) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default))
        present(a, animated: true)
    }
}
