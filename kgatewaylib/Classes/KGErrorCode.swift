//
//  KGErrorCode.swift
//  kgatewaylib
//

import Foundation

public enum KGErrorCode {
    public static let cfgBusy = 0x1
    public static let cfgFailed = 0x2
    public static let cfgTimeout = 0x3
    public static let cfgInputInvalid = 0x4
    public static let cfgReadNull = 0x5
    public static let cfgStateError = 0x6
    public static let cfgNotSupport = 0x8
    public static let cfgJSONError = 0x9

    /// No local password was set for this gateway.
    public static let cfgLocalPasswordMissing = 0x601
    /// LocalSec handshake or crypto failed.
    public static let cfgLocalSecurityFailed = 0x602
}
