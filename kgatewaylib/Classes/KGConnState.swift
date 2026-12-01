//
//  KGConnState.swift
//  kgatewaylib
//

import Foundation

public enum KGConnState: Int {
    case disconnected = 0
    case connecting = 1
    case disconnecting = 2
    case connected = 3
}

public enum KGConnectionEvent: Int {
    case connNull = 0
    case connSuccess = 1
    case connTimeout = 2
    case connException = 3
    case connServiceNotSupport = 4
    case connManualDisconnecting = 5
    case connAuthFail = 6
}
