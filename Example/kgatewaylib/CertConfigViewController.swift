//
//  CertConfigViewController.swift
//  kgatewaylib_Example
//

import UIKit
import kgatewaylib

final class CertConfigViewController: UIViewController {
    private let device: KGatewayDevice
    private let typeControl = UISegmentedControl(items: ["ROOT CA", "Client CA", "Client Key"])
    private let textView = UITextView()
    private let sendButton = UIButton(type: .system)

    init(device: KGatewayDevice) {
        self.device = device
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Certificate"
        view.backgroundColor = .systemBackground
        typeControl.selectedSegmentIndex = 0

        textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.layer.borderColor = UIColor.separator.cgColor
        textView.layer.borderWidth = 1
        textView.layer.cornerRadius = 6
        textView.translatesAutoresizingMaskIntoConstraints = false

        sendButton.setTitle("Send Certificate", for: .normal)
        sendButton.addTarget(self, action: #selector(sendCert), for: .touchUpInside)
        sendButton.translatesAutoresizingMaskIntoConstraints = false
        typeControl.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(typeControl)
        view.addSubview(textView)
        view.addSubview(sendButton)

        NSLayoutConstraint.activate([
            typeControl.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            typeControl.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            typeControl.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            textView.topAnchor.constraint(equalTo: typeControl.bottomAnchor, constant: 12),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            textView.heightAnchor.constraint(equalToConstant: 220),
            sendButton.topAnchor.constraint(equalTo: textView.bottomAnchor, constant: 16),
            sendButton.centerXAnchor.constraint(equalTo: view.centerXAnchor)
        ])
    }

    @objc private func sendCert() {
        let body = textView.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            alert("Paste certificate content first")
            return
        }
        let msg: [String: Any] = [
            "msg": "cert",
            "namespace": 0,
            "type": typeControl.selectedSegmentIndex,
            "ca_file": body
        ]
        HUD.show(on: view, message: "Sending...")
        device.startConfig(msg) { [weak self] ok, data, error in
            DispatchQueue.main.async {
                HUD.hide()
                if !ok {
                    self?.alert(error?.message ?? "Failed")
                    return
                }
                var code = 0
                if let data = data,
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    code = (obj["code"] as? Int) ?? (obj["code"] as? NSNumber)?.intValue ?? 0
                }
                self?.alert(code == 0 ? "Certificate sent" : "Rejected, code=\(code)")
            }
        }
    }

    private func alert(_ message: String) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default))
        present(a, animated: true)
    }
}
