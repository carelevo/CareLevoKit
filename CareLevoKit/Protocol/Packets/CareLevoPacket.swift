import Foundation

/// 앱 → 패치. data = [opcode] + payload
public protocol CareLevoRequest {
    var opcode: CareLevoOpcode { get }
    var payload: [UInt8] { get }
}

public extension CareLevoRequest {
    var data: Data { Data([opcode.rawValue] + payload) }
}

/// 패치 → 앱. payload 는 opcode 다음 바이트부터
public protocol CareLevoResponse {
    static var opcode: CareLevoOpcode { get }
    init?(payload: Data)
}
