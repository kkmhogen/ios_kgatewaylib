//
//  IndicatorViewController.swift
//  kgatewaylib_Example
//

import UIKit

enum HUD {
    private static var overlay: UIView?

    static func show(on view: UIView, message: String = "Please wait...") {
        hide()
        let box = UIView(frame: view.bounds)
        box.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        box.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        let panel = UIView()
        panel.backgroundColor = UIColor(white: 0.15, alpha: 0.9)
        panel.layer.cornerRadius = 10
        panel.translatesAutoresizingMaskIntoConstraints = false

        let spinner = UIActivityIndicatorView(style: .large)
        spinner.color = .white
        spinner.startAnimating()
        spinner.translatesAutoresizingMaskIntoConstraints = false

        let label = UILabel()
        label.text = message
        label.textColor = .white
        label.font = .systemFont(ofSize: 14)
        label.translatesAutoresizingMaskIntoConstraints = false

        panel.addSubview(spinner)
        panel.addSubview(label)
        box.addSubview(panel)
        view.addSubview(box)

        NSLayoutConstraint.activate([
            panel.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            panel.centerYAnchor.constraint(equalTo: box.centerYAnchor),
            panel.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
            spinner.topAnchor.constraint(equalTo: panel.topAnchor, constant: 16),
            spinner.centerXAnchor.constraint(equalTo: panel.centerXAnchor),
            label.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 10),
            label.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -16),
            label.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -16)
        ])
        overlay = box
    }

    static func hide() {
        overlay?.removeFromSuperview()
        overlay = nil
    }
}
