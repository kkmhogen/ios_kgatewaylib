//
//  LocalSecCrypto.swift
//  kgatewaylib
//
//  Cryptographic primitives for the local configuration channel,
//  aligned with firmware main/local_sec.c and Android LocalSecCrypto.
//
//  AES_KEY = PBKDF2-HMAC-SHA256(password UTF-8 bytes, salt, 10000)[0..15]
//  Envelope = {"iv":..,"ct":..,"tag":..}   standard Base64, no line wraps
//  AAD      = "req|ble|1" or "resp|ble|1"
//

import CommonCrypto
import CryptoKit
import Foundation

public enum LocalSecCrypto {
    /// Matches firmware SEC_PBKDF2_ITERS.
    public static let pbkdf2Iterations = 10_000
    /// Matches firmware SEC_PROTO.
    public static let protoVersion = 1
    public static let keyLen = 16
    public static let saltLen = 16
    public static let ivLen = 12
    public static let tagLen = 16

    /// Factory password when the fkey partition is empty (16 ASCII '0' chars).
    public static let defaultPassword = "0000000000000000"

    /// Firmware SEC_ERR_FAIL. Auth / password failure.
    public static let errAuthFail = 131
    /// Firmware SEC_ERR_BUSY. Another peer holds the config window.
    public static let errBusy = 132
    /// Firmware SEC_ERR_WIN_CLOSED. Config window closed or timed out.
    public static let errWinClosed = 133

    /// Derive an AES-128 key from the password string.
    public static func deriveKey(password: String, salt: Data) throws -> Data {
        guard !password.isEmpty else {
            throw LocalSecError(code: LocalSecError.errLocal, message: "password empty")
        }
        guard salt.count == saltLen else {
            throw LocalSecError(code: LocalSecError.errLocal, message: "bad salt length")
        }
        let passwordData = Data(password.utf8)
        var derived = Data(count: keyLen)
        let status: CCStatus = derived.withUnsafeMutableBytes { derivedBuf in
            salt.withUnsafeBytes { saltBuf in
                passwordData.withUnsafeBytes { pwdBuf in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        pwdBuf.bindMemory(to: Int8.self).baseAddress,
                        passwordData.count,
                        saltBuf.bindMemory(to: UInt8.self).baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(pbkdf2Iterations),
                        derivedBuf.bindMemory(to: UInt8.self).baseAddress,
                        keyLen
                    )
                }
            }
        }
        guard status == kCCSuccess else {
            throw LocalSecError(code: LocalSecError.errLocal, message: "pbkdf2 failed")
        }
        return derived
    }

    public static func randomBytes(_ count: Int) -> Data {
        var data = Data(count: count)
        data.withUnsafeMutableBytes { buf in
            _ = SecRandomCopyBytes(kSecRandomDefault, count, buf.baseAddress!)
        }
        return data
    }

    public static func aad(request: Bool, channel: String) -> String {
        (request ? "req" : "resp") + "|" + channel + "|" + String(protoVersion)
    }

    /// Envelope `{"iv","ct","tag"}` with standard Base64 and no newlines.
    public static func encrypt(key: Data, plain: String, aad: String) throws -> [String: Any] {
        let iv = randomBytes(ivLen)
        let symmetric = SymmetricKey(data: key)
        let nonce = try AES.GCM.Nonce(data: iv)
        let box = try AES.GCM.seal(Data(plain.utf8), using: symmetric, nonce: nonce, authenticating: Data(aad.utf8))
        return [
            "iv": iv.base64EncodedString(),
            "ct": box.ciphertext.base64EncodedString(),
            "tag": box.tag.base64EncodedString()
        ]
    }

    public static func decrypt(key: Data, envelope: [String: Any], aad: String) throws -> String {
        guard let ivText = envelope["iv"] as? String,
              let ctText = envelope["ct"] as? String,
              let tagText = envelope["tag"] as? String,
              let iv = Data(base64Encoded: ivText),
              let ct = Data(base64Encoded: ctText),
              let tag = Data(base64Encoded: tagText) else {
            throw LocalSecError(code: LocalSecError.errLocal, message: "bad envelope")
        }
        guard iv.count == ivLen, tag.count == tagLen else {
            throw LocalSecError(code: LocalSecError.errLocal, message: "bad iv/tag length")
        }
        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: iv), ciphertext: ct, tag: tag)
        let plain = try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: Data(aad.utf8))
        guard let text = String(data: plain, encoding: .utf8) else {
            throw LocalSecError(code: LocalSecError.errLocal, message: "plaintext not utf8")
        }
        return text
    }

    public static func isEnvelope(_ obj: [String: Any]?) -> Bool {
        guard let obj = obj else { return false }
        return obj["iv"] is String && obj["ct"] is String && obj["tag"] is String
    }

    /// Key fingerprint: first 4 bytes of SHA-256(key) as hex. Never log the raw key.
    public static func keyFingerprint(_ key: Data?) -> String {
        guard let key = key else { return "null" }
        let digest = SHA256.hash(data: key)
        let bytes = Array(digest.prefix(4))
        return String(format: "%02x%02x%02x%02x", bytes[0], bytes[1], bytes[2], bytes[3])
    }
}
