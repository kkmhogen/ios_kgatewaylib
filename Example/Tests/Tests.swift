import XCTest
@testable import kgatewaylib

final class Tests: XCTestCase {
    func testDefaultPasswordLength() {
        XCTAssertEqual(LocalSecCrypto.defaultPassword.count, 16)
    }

    func testAadFormat() {
        XCTAssertEqual(LocalSecCrypto.aad(request: true, channel: "ble"), "req|ble|1")
        XCTAssertEqual(LocalSecCrypto.aad(request: false, channel: "ble"), "resp|ble|1")
    }

    func testEncryptDecryptRoundTrip() throws {
        let salt = LocalSecCrypto.randomBytes(LocalSecCrypto.saltLen)
        let key = try LocalSecCrypto.deriveKey(password: LocalSecCrypto.defaultPassword, salt: salt)
        let plain = #"{"msg":"auth","seq":2,"nonce":"abc"}"#
        let env = try LocalSecCrypto.encrypt(key: key, plain: plain, aad: LocalSecCrypto.aad(request: true, channel: "ble"))
        let out = try LocalSecCrypto.decrypt(key: key, envelope: env, aad: LocalSecCrypto.aad(request: true, channel: "ble"))
        XCTAssertEqual(out, plain)
    }
}
