//
//  DeviceTableViewCell.swift
//  kgatewaylib_Example
//

import UIKit

final class DeviceTableViewCell: UITableViewCell {
    static let reuseId = "DeviceTableViewCell"

    let titleLabel = UILabel()
    let detailLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        accessoryType = .disclosureIndicator
        titleLabel.font = .systemFont(ofSize: 16, weight: .medium)
        titleLabel.numberOfLines = 0
        detailLabel.font = .systemFont(ofSize: 13)
        detailLabel.textColor = .secondaryLabel
        detailLabel.numberOfLines = 0
        let stack = UIStackView(arrangedSubviews: [titleLabel, detailLabel])
        stack.axis = .vertical
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(record: DeviceRecord, blePresent: Bool) {
        if blePresent {
            let text = NSMutableAttributedString(string: record.name)
            let suffix = NSAttributedString(string: " (BLE Configurable)",
                                            attributes: [.foregroundColor: UIColor.systemGreen])
            text.append(suffix)
            titleLabel.attributedText = text
        } else {
            titleLabel.attributedText = nil
            titleLabel.text = record.name
        }
        detailLabel.text = "Wi-Fi MAC: \(record.wifiMac)\nIP: \(record.ipAddress)\nUUID: \(record.bleUUID)"
    }
}
