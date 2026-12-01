//
//  LocalSecSession.swift
//  kgatewaylib
//
//  Per-gateway local-security session: hello → auth → encrypted commands.
//  Requires encrypted firmware (proto=1). Legacy plaintext firmware is not supported.
//

import Foundation

/// One gateway's local security session. Callers use plaintext JSON in / out.
public final class LocalSecSession {
    public enum State {
        case new
        case helloSent
        case authSent
        case secured
        case failed
    }

    public struct TransportResult {
        public let success: Bool
        public let body: String?
        public let error: LocalSecError?

        public init(success: Bool, body: String?, error: LocalSecError?) {
            self.success = success
            self.body = body
            self.error = error
        }
    }

    public typealias Transport = (_ payload: String, _ completion: @escaping (TransportResult) -> Void) -> Void
    public typealias Response = (Result<[String: Any]?, LocalSecError>) -> Void

    private let transport: Transport
    public let channel: String
    public private(set) var password: String?
    public private(set) var state: State = .new
    private var key: Data?
    private var salt: Data?
    private var win: String?
    private var seq = 1
    /// ble_ver from the last hello response. Nil when the firmware omitted it.
    public private(set) var bleVersion: String?
    private var pendingMsg: [String: Any]?
    private var pendingResponse: Response?
    private var queuedMsg: [String: Any]?
    private var queuedResponse: Response?
    private var busy = false
    private var windowRetry = false

    public init(channel: String = "ble", transport: @escaping Transport) {
        self.channel = channel.isEmpty ? "ble" : channel
        self.transport = transport
    }

    public var isSecured: Bool { state == .secured }

    /// Handshake in progress, or a command has not returned yet.
    public var isBusy: Bool {
        busy || state == .helloSent || state == .authSent || queuedMsg != nil
    }

    /// Resets the handshake only when the password actually changes.
    public func setPassword(_ password: String?) {
        if password == self.password { return }
        self.password = password
        if state != .new {
            NSLog("LocalSecSession password changed, session reset")
            reset()
            self.password = password
        }
    }

    /// After setUserKey: keep win/seq and switch the AES key to the pending password.
    @discardableResult
    public func switchKeyKeepingSession(_ newPassword: String) -> Bool {
        guard state == .secured, let salt = salt, !newPassword.isEmpty else { return false }
        do {
            key = try LocalSecCrypto.deriveKey(password: newPassword, salt: salt)
            password = newPassword
            NSLog("LocalSecSession key switched, pwdLen=%d", newPassword.count)
            return true
        } catch {
            NSLog("LocalSecSession switchKey failed")
            return false
        }
    }

    /// Drop the window id after endCfg is sent.
    public func releaseWindow() {
        win = nil
        if state == .secured {
            state = .new
        }
    }

    public func reset() {
        let queued = queuedResponse
        queuedMsg = nil
        queuedResponse = nil
        clearCrypto()
        queued?(.failure(LocalSecError(code: LocalSecError.errLocal, message: "session reset")))
    }

    private func clearCrypto() {
        state = .new
        key = nil
        salt = nil
        win = nil
        seq = 1
        busy = false
        pendingMsg = nil
        pendingResponse = nil
        bleVersion = nil
    }

    /// hello → auth only. Used after GATT connect to detect wrong passwords early.
    public func handshake(completion: @escaping Response) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { self.handshake(completion: completion) }
            return
        }
        if password == nil || password?.isEmpty == true {
            completion(.failure(LocalSecError(code: LocalSecCrypto.errAuthFail, message: "no password for this device")))
            return
        }
        if state == .secured {
            completion(.success(nil))
            return
        }
        if state == .failed {
            let pwd = password
            reset()
            password = pwd
        }
        if state == .helloSent || state == .authSent || busy {
            completion(.failure(LocalSecError(code: LocalSecError.errBusyLocal, message: "handshake in progress")))
            return
        }
        pendingMsg = nil
        pendingResponse = completion
        startHello()
    }

    /// Send a business command. Completes handshake automatically when needed.
    public func submit(_ msg: [String: Any], completion: @escaping (Result<[String: Any], LocalSecError>) -> Void) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { self.submit(msg, completion: completion) }
            return
        }
        windowRetry = false
        let wrapped: Response = { result in
            switch result {
            case let .success(obj):
                completion(.success(obj ?? [:]))
            case let .failure(err):
                completion(.failure(err))
            }
        }
        if state == .failed {
            wrapped(.failure(LocalSecError(code: LocalSecCrypto.errAuthFail, message: "session failed, reconnect required")))
            return
        }
        if password == nil || password?.isEmpty == true {
            wrapped(.failure(LocalSecError(code: LocalSecCrypto.errAuthFail, message: "no password for this device")))
            return
        }
        if state == .helloSent || state == .authSent || busy {
            enqueue(msg, response: wrapped)
            return
        }
        if state == .secured {
            sendEncrypted(msg, completion: wrapped)
            return
        }
        pendingMsg = msg
        pendingResponse = wrapped
        startHello()
    }

    private func startHello() {
        state = .helloSent
        let helloSeq = seq
        seq += 1
        guard let payload = LocalSecJSON.stringify(["msg": "hello", "seq": helloSeq]) else {
            failPending("build hello failed")
            return
        }
        transport(payload) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if !result.success {
                    self.failPending(result.error?.message ?? "hello failed",
                                     code: result.error?.code ?? LocalSecError.errTimeout)
                    return
                }
                self.onHelloResponse(result.body)
            }
        }
    }

    private func onHelloResponse(_ body: String?) {
        guard let rsp = LocalSecJSON.firstObject(body) else {
            failPending("hello response not json")
            return
        }
        captureBleVersion(rsp)
        let code = LocalSecJSON.int(rsp["code"]) ?? 0
        let proto = LocalSecJSON.int(rsp["proto"])
        NSLog("LocalSecSession hello code=%d proto=%d saltLen=%d ble_ver=%@",
              code,
              proto ?? -1,
              (rsp["salt"] as? String)?.count ?? 0,
              bleVersion ?? "none")
        guard let proto = proto else {
            failPending("encrypted firmware required (no proto)", code: code != 0 ? code : LocalSecError.errLocal)
            return
        }
        if proto != LocalSecCrypto.protoVersion {
            failPending("unsupported proto:\(proto)")
            return
        }
        if code != 0 {
            failPending("hello rejected, code:\(code)", code: code)
            return
        }
        guard let saltB64 = rsp["salt"] as? String, !saltB64.isEmpty,
              let nonce = rsp["nonce"] as? String, !nonce.isEmpty,
              let salt = Data(base64Encoded: saltB64),
              let password = password else {
            failPending("hello missing salt/nonce")
            return
        }
        do {
            self.salt = salt
            key = try LocalSecCrypto.deriveKey(password: password, salt: salt)
            NSLog("LocalSecSession key derived pwdLen=%d fp=%@", password.count, LocalSecCrypto.keyFingerprint(key))
        } catch {
            failPending("derive key failed")
            return
        }
        sendAuth(nonce)
    }

    private func captureBleVersion(_ rsp: [String: Any]) {
        if let ver = rsp["ble_ver"] as? String, !ver.isEmpty {
            bleVersion = ver
        }
    }

    private func sendAuth(_ nonce: String) {
        state = .authSent
        let authSeq = seq
        seq += 1
        guard let key = key,
              let plain = LocalSecJSON.stringify(["msg": "auth", "nonce": nonce, "seq": authSeq]) else {
            failPending("build auth failed")
            return
        }
        let envelope: String
        do {
            let obj = try LocalSecCrypto.encrypt(key: key, plain: plain, aad: LocalSecCrypto.aad(request: true, channel: channel))
            guard let text = LocalSecJSON.stringify(obj) else {
                failPending("encrypt auth failed")
                return
            }
            envelope = text
        } catch {
            failPending("encrypt auth failed")
            return
        }
        transport(envelope) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if !result.success {
                    self.failPending(result.error?.message ?? "auth failed",
                                     code: result.error?.code ?? LocalSecError.errTimeout)
                    return
                }
                self.onAuthResponse(result.body)
            }
        }
    }

    private func onAuthResponse(_ body: String?) {
        if let maybe = LocalSecJSON.firstObject(body), !LocalSecCrypto.isEnvelope(maybe),
           let code = LocalSecJSON.int(maybe["code"]) {
            if code == LocalSecCrypto.errAuthFail {
                failPending("auth rejected, wrong password", code: LocalSecCrypto.errAuthFail)
                return
            }
            if code != 0 {
                failPending("auth rejected, code:\(code)", code: code)
                return
            }
        }
        let plain: [String: Any]
        do {
            plain = try decryptResponse(body)
        } catch {
            failPending("auth decrypt failed", code: LocalSecCrypto.errAuthFail)
            return
        }
        let code = LocalSecJSON.int(plain["code"]) ?? -1
        if code != 0 {
            failPending("auth rejected", code: code > 0 ? code : LocalSecCrypto.errAuthFail)
            return
        }
        guard let win = plain["win"] as? String, !win.isEmpty else {
            failPending("auth response missing win")
            return
        }
        self.win = win
        state = .secured
        NSLog("LocalSecSession secure session established")
        flushPending()
    }

    private func flushPending() {
        let msg = pendingMsg
        let cb = pendingResponse
        pendingMsg = nil
        pendingResponse = nil
        guard let cb = cb else {
            pumpQueue()
            return
        }
        if msg == nil {
            if state == .secured {
                cb(.success(nil))
            }
            pumpQueue()
            return
        }
        sendEncrypted(msg!, completion: cb)
    }

    private func sendEncrypted(_ msg: [String: Any], completion: @escaping Response) {
        guard let key = key, let win = win else {
            completion(.failure(LocalSecError(code: LocalSecError.errLocal, message: "session not ready")))
            pumpQueue()
            return
        }
        let cmdSeq = seq
        seq += 1
        var inner = msg
        inner["win"] = win
        inner["seq"] = cmdSeq
        guard let plain = LocalSecJSON.stringify(inner) else {
            completion(.failure(LocalSecError(code: LocalSecError.errLocal, message: "build cmd failed")))
            pumpQueue()
            return
        }
        let envelope: String
        do {
            let obj = try LocalSecCrypto.encrypt(key: key, plain: plain, aad: LocalSecCrypto.aad(request: true, channel: channel))
            guard let text = LocalSecJSON.stringify(obj) else {
                completion(.failure(LocalSecError(code: LocalSecError.errLocal, message: "encrypt failed")))
                pumpQueue()
                return
            }
            envelope = text
        } catch {
            completion(.failure(LocalSecError(code: LocalSecError.errLocal, message: "encrypt failed")))
            pumpQueue()
            return
        }
        busy = true
        NSLog("LocalSecSession cmd sent msg=%@ seq=%d", String(describing: msg["msg"]), cmdSeq)
        transport(envelope) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busy = false
                if !result.success {
                    completion(.failure(result.error ?? LocalSecError(code: LocalSecError.errTimeout, message: "no response")))
                    self.pumpQueue()
                    return
                }
                let plainObj: [String: Any]
                do {
                    plainObj = try self.decryptResponse(result.body)
                } catch {
                    completion(.failure(LocalSecError(code: LocalSecCrypto.errAuthFail, message: "response tag mismatch")))
                    self.pumpQueue()
                    return
                }
                if (LocalSecJSON.int(plainObj["code"]) ?? 0) == LocalSecCrypto.errWinClosed && !self.windowRetry {
                    NSLog("LocalSecSession window closed, re-auth once")
                    let origin = completion
                    self.clearCrypto()
                    self.windowRetry = true
                    self.pendingMsg = msg
                    self.pendingResponse = { retry in
                        switch retry {
                        case let .success(again):
                            let obj = again ?? [:]
                            if (LocalSecJSON.int(obj["code"]) ?? 0) == LocalSecCrypto.errWinClosed {
                                origin(.failure(LocalSecError(code: LocalSecCrypto.errWinClosed, message: "window closed")))
                            } else {
                                origin(.success(obj))
                            }
                        case .failure:
                            origin(.failure(LocalSecError(code: LocalSecCrypto.errWinClosed, message: "window closed")))
                        }
                    }
                    self.startHello()
                    return
                }
                if (LocalSecJSON.int(plainObj["code"]) ?? 0) == LocalSecCrypto.errWinClosed {
                    completion(.failure(LocalSecError(code: LocalSecCrypto.errWinClosed, message: "window closed")))
                    self.pumpQueue()
                    return
                }
                completion(.success(plainObj))
                self.pumpQueue()
            }
        }
    }

    private func decryptResponse(_ body: String?) throws -> [String: Any] {
        guard let env = LocalSecJSON.firstObject(body), let key = key else {
            throw LocalSecError(code: LocalSecError.errLocal, message: "empty response")
        }
        let plain = try LocalSecCrypto.decrypt(key: key, envelope: env, aad: LocalSecCrypto.aad(request: false, channel: channel))
        guard let obj = LocalSecJSON.firstObject(plain) else {
            throw LocalSecError(code: LocalSecError.errLocal, message: "decrypted payload not json")
        }
        return obj
    }

    private func failPending(_ reason: String, code: Int = LocalSecCrypto.errAuthFail) {
        NSLog("LocalSecSession handshake failed code=%d reason=%@", code, reason)
        state = .failed
        let cb = pendingResponse
        pendingMsg = nil
        pendingResponse = nil
        cb?(.failure(LocalSecError(code: code, message: reason)))
        failQueued(code: code, reason: reason)
    }

    private func enqueue(_ msg: [String: Any], response: @escaping Response) {
        let prev = queuedResponse
        queuedMsg = msg
        queuedResponse = response
        NSLog("LocalSecSession queue %@ until idle", String(describing: msg["msg"]))
        prev?(.failure(LocalSecError(code: LocalSecError.errBusyLocal, message: "previous command in flight")))
    }

    private func pumpQueue() {
        if busy || state == .helloSent || state == .authSent || queuedMsg == nil {
            return
        }
        let msg = queuedMsg!
        let cb = queuedResponse!
        queuedMsg = nil
        queuedResponse = nil
        submit(msg) { result in
            switch result {
            case let .success(obj):
                cb(.success(obj))
            case let .failure(err):
                cb(.failure(err))
            }
        }
    }

    private func failQueued(code: Int, reason: String) {
        let cb = queuedResponse
        queuedMsg = nil
        queuedResponse = nil
        cb?(.failure(LocalSecError(code: code, message: reason)))
    }
}
