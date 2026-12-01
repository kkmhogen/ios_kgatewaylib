#!/usr/bin/env swift
// Standalone Mac BLE smoke test for KGateway LocalSec (scan → connect → hello/auth).
// Compile: see run.sh

import CoreBluetooth
import CryptoKit
import CommonCrypto
import Foundation

enum Crypto {
    static let iters = 10_000
    static let keyLen = 16
    static let saltLen = 16
    static let ivLen = 12
    static let tagLen = 16
    static let defaultPassword = "0000000000000000"

    static func deriveKey(password: String, salt: Data) throws -> Data {
        var derived = Data(count: keyLen)
        let pwd = Data(password.utf8)
        let status: CCStatus = derived.withUnsafeMutableBytes { out in
            salt.withUnsafeBytes { saltBuf in
                pwd.withUnsafeBytes { pwdBuf in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        pwdBuf.bindMemory(to: Int8.self).baseAddress,
                        pwd.count,
                        saltBuf.bindMemory(to: UInt8.self).baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iters),
                        out.bindMemory(to: UInt8.self).baseAddress,
                        keyLen
                    )
                }
            }
        }
        guard status == kCCSuccess else { throw NSError(domain: "crypto", code: 1) }
        return derived
    }

    static func encrypt(key: Data, plain: String, aad: String) throws -> [String: Any] {
        var iv = Data(count: ivLen)
        _ = iv.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, ivLen, $0.baseAddress!) }
        let box = try AES.GCM.seal(Data(plain.utf8),
                                   using: SymmetricKey(data: key),
                                   nonce: AES.GCM.Nonce(data: iv),
                                   authenticating: Data(aad.utf8))
        return [
            "iv": iv.base64EncodedString(),
            "ct": box.ciphertext.base64EncodedString(),
            "tag": box.tag.base64EncodedString()
        ]
    }

    static func decrypt(key: Data, env: [String: Any], aad: String) throws -> String {
        guard let ivB = env["iv"] as? String, let ctB = env["ct"] as? String, let tagB = env["tag"] as? String,
              let iv = Data(base64Encoded: ivB), let ct = Data(base64Encoded: ctB), let tag = Data(base64Encoded: tagB) else {
            throw NSError(domain: "crypto", code: 2)
        }
        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: iv), ciphertext: ct, tag: tag)
        let plain = try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: Data(aad.utf8))
        return String(data: plain, encoding: .utf8) ?? ""
    }

    static func json(_ obj: [String: Any]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: obj)
        return String(data: data, encoding: .utf8)!
    }

    static func firstObject(_ text: String?) -> [String: Any]? {
        guard let text = text, let start = text.firstIndex(of: "{") else { return nil }
        var depth = 0, inString = false, escaped = false
        let chars = Array(text[start...])
        for i in 0..<chars.count {
            let c = chars[i]
            if inString {
                if escaped { escaped = false }
                else if c == "\\" { escaped = true }
                else if c == "\"" { inString = false }
                continue
            }
            if c == "\"" { inString = true }
            else if c == "{" { depth += 1 }
            else if c == "}" {
                depth -= 1
                if depth == 0 {
                    let slice = String(chars[0...i])
                    return (try? JSONSerialization.jsonObject(with: Data(slice.utf8))) as? [String: Any]
                }
            }
        }
        return nil
    }
}

final class Probe: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    let advUUID = CBUUID(string: "0000FFE0-0000-1000-8000-00805f9b34fb")
    let cfgUUID = CBUUID(string: "0000ABF0-0000-1000-8000-00805f9b34fb")
    let writeUUID = CBUUID(string: "0000ABF1-0000-1000-8000-00805f9b34fb")
    let ntfUUID = CBUUID(string: "0000ABF2-0000-1000-8000-00805f9b34fb")

    var central: CBCentralManager!
    var target: CBPeripheral?
    var tx: CBCharacteristic?
    var rxBuf = Data()
    var pending: ((Data?) -> Void)?
    var writeQueue: Data?
    var writeOffset = 0
    var key: Data?
    var seq = 1
    var found = false
    let password: String
    let timeoutSec: Double

    init(password: String, timeoutSec: Double) {
        self.password = password
        self.timeoutSec = timeoutSec
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else {
            print("BLE not powered on: \(central.state.rawValue)")
            exit(2)
        }
        print("Scanning for KGateway (FFE0 / mfg 0x0A53)...")
        central.scanForPeripherals(withServices: [advUUID],
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        DispatchQueue.main.asyncAfter(deadline: .now() + timeoutSec) { [weak self] in
            if self?.found != true {
                print("FAIL: no KGateway found within \(self?.timeoutSec ?? 0)s")
                exit(3)
            }
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard !found,
              let mfg = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
              mfg.count >= 18, mfg[0] == 0x53, mfg[1] == 0x0A, mfg[2] == 0x24 else { return }
        found = true
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? "?"
        let mac = String(format: "%02X:%02X:%02X:%02X:%02X:%02X",
                         mfg[8], mfg[9], mfg[10], mfg[11], mfg[12], mfg[13])
        let ip = String(format: "%d.%d.%d.%d", mfg[14], mfg[15], mfg[16], mfg[17])
        print("FOUND name=\(name) wifiMac=\(mac) ip=\(ip) rssi=\(RSSI)")
        central.stopScan()
        target = peripheral
        peripheral.delegate = self
        print("Connecting...")
        central.connect(peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        print("GATT connected, discovering services...")
        peripheral.discoverServices([cfgUUID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        print("FAIL connect: \(error?.localizedDescription ?? "?")")
        exit(4)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = peripheral.services?.first(where: { $0.uuid == cfgUUID }) else {
            print("FAIL: cfg service missing"); exit(5)
        }
        peripheral.discoverCharacteristics([writeUUID, ntfUUID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        tx = service.characteristics?.first(where: { $0.uuid == writeUUID })
        guard let rx = service.characteristics?.first(where: { $0.uuid == ntfUUID }), tx != nil else {
            print("FAIL: chars missing"); exit(6)
        }
        peripheral.setNotifyValue(true, for: rx)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.isNotifying else { return }
        print("Notify enabled, starting LocalSec handshake...")
        handshake()
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let q = writeQueue else { return }
        if writeOffset < q.count {
            writeNext(peripheral)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let chunk = characteristic.value else { return }
        rxBuf.append(chunk)
        if rxBuf.last == 0x0A {
            let done = pending
            pending = nil
            let data = rxBuf
            rxBuf = Data()
            done?(data)
        }
    }

    func send(_ text: String, completion: @escaping (String?) -> Void) {
        guard let peripheral = target else { return }
        var payload = Data(text.utf8)
        payload.append(0x0A)
        writeQueue = payload
        writeOffset = 0
        rxBuf = Data()
        pending = { data in
            completion(data.flatMap { String(data: $0, encoding: .utf8) })
        }
        writeNext(peripheral)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            if self?.pending != nil {
                self?.pending = nil
                completion(nil)
            }
        }
    }

    func writeNext(_ peripheral: CBPeripheral) {
        guard let tx = tx, let q = writeQueue else { return }
        let mtu = min(peripheral.maximumWriteValueLength(for: .withResponse), 240) - 3
        let end = min(writeOffset + mtu, q.count)
        let chunk = q.subdata(in: writeOffset..<end)
        writeOffset = end
        peripheral.writeValue(chunk, for: tx, type: .withResponse)
    }

    func handshake() {
        let helloSeq = seq; seq += 1
        let hello = Crypto.json(["msg": "hello", "seq": helloSeq])
        send(hello) { [weak self] body in
            guard let self = self else { return }
            guard let rsp = Crypto.firstObject(body) else {
                print("FAIL hello no reply: \(body ?? "nil")"); exit(7)
            }
            print("hello rsp keys=\(Array(rsp.keys)) code=\(rsp["code"] ?? "?") proto=\(rsp["proto"] ?? "nil")")
            guard let proto = rsp["proto"] as? Int, proto == 1,
                  let saltB64 = rsp["salt"] as? String, let nonce = rsp["nonce"] as? String,
                  let salt = Data(base64Encoded: saltB64) else {
                print("FAIL hello: encrypted firmware required"); exit(8)
            }
            do {
                self.key = try Crypto.deriveKey(password: self.password, salt: salt)
            } catch {
                print("FAIL deriveKey"); exit(9)
            }
            let authSeq = self.seq; self.seq += 1
            let authPlain = Crypto.json(["msg": "auth", "nonce": nonce, "seq": authSeq])
            do {
                let env = try Crypto.encrypt(key: self.key!, plain: authPlain, aad: "req|ble|1")
                self.send(Crypto.json(env)) { body2 in
                    guard let env2 = Crypto.firstObject(body2) else {
                        print("FAIL auth no reply"); exit(10)
                    }
                    if env2["iv"] == nil, let code = env2["code"] as? Int, code == 131 {
                        print("FAIL auth wrong password (plaintext 131)"); exit(11)
                    }
                    do {
                        let plain = try Crypto.decrypt(key: self.key!, env: env2, aad: "resp|ble|1")
                        let obj = Crypto.firstObject(plain) ?? [:]
                        let code = (obj["code"] as? Int) ?? -1
                        let win = obj["win"] as? String ?? ""
                        print("auth decrypted code=\(code) winLen=\(win.count)")
                        if code == 0, !win.isEmpty {
                            print("PASS: scan + connect + LocalSec auth OK")
                            exit(0)
                        } else {
                            print("FAIL auth rejected code=\(code)")
                            exit(12)
                        }
                    } catch {
                        print("FAIL auth decrypt (likely wrong password): \(error)")
                        exit(13)
                    }
                }
            } catch {
                print("FAIL encrypt auth"); exit(14)
            }
        }
    }
}

let password = CommandLine.arguments.dropFirst().first ?? Crypto.defaultPassword
let probe = Probe(password: password, timeoutSec: 15)
RunLoop.main.run()
