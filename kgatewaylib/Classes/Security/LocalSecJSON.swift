//
//  LocalSecJSON.swift
//  kgatewaylib
//
//  Extract a JSON object from raw text returned by the device.
//  The BLE channel is framed by '\\n'; responses may include leading/trailing
//  newlines or extra whitespace.
//

import Foundation

enum LocalSecJSON {
    static func int(_ value: Any?) -> Int? {
        if let n = value as? Int { return n }
        if let n = value as? NSNumber { return n.intValue }
        return nil
    }

    /// First complete `{...}` object in a BLE payload. Returns nil when incomplete.
    static func firstObject(_ text: String?) -> [String: Any]? {
        guard let text = text else { return nil }
        let chars = Array(text)
        guard let start = chars.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        for i in start..<chars.count {
            let c = chars[i]
            if inString {
                if escaped {
                    escaped = false
                } else if c == "\\" {
                    escaped = true
                } else if c == "\"" {
                    inString = false
                }
                continue
            }
            if c == "\"" {
                inString = true
            } else if c == "{" {
                depth += 1
            } else if c == "}" {
                depth -= 1
                if depth == 0 {
                    let slice = String(chars[start...i])
                    guard let data = slice.data(using: .utf8),
                          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                        return nil
                    }
                    return obj
                }
            }
        }
        return nil
    }

    static func stringify(_ obj: [String: Any]) -> String? {
        guard JSONSerialization.isValidJSONObject(obj),
              let data = try? JSONSerialization.data(withJSONObject: obj) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}
