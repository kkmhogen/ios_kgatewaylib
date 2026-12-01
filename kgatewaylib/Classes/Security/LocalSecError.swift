//
//  LocalSecError.swift
//  kgatewaylib
//

import Foundation

/// Error from a local-security session, carrying a firmware or local error code.
public struct LocalSecError: Error, LocalizedError {
    /// Local error: JSON build or parse failure.
    public static let errLocal = 0x700
    /// Local error: another request is still in flight on this session.
    public static let errBusyLocal = 0x701
    /// Local error: empty response or timeout.
    public static let errTimeout = 0x702

    public let code: Int
    public let message: String

    public init(code: Int, message: String) {
        self.code = code
        self.message = message
    }

    public var errorDescription: String? { message }

    /// Password / auth failure; prompt the user to re-enter the password.
    public var isAuthFailure: Bool {
        code == LocalSecCrypto.errAuthFail
    }

    /// Config window is held by another peer.
    public var isBusy: Bool {
        code == LocalSecCrypto.errBusy
    }
}
