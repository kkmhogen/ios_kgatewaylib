//
//  KGException.swift
//  kgatewaylib
//

import Foundation

public struct KGException: Error, LocalizedError {
    public let errorCode: Int
    public let message: String

    public init(_ errorCode: Int, _ message: String) {
        self.errorCode = errorCode
        self.message = message
    }

    public var errorDescription: String? { message }
}
