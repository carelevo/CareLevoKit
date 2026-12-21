import Foundation

public enum CareLevoInboundMessage: Equatable {
    case firstBonding
    case other(opcode: CareLevoOpcode, Data)
    case unknown(opcode: UInt8, Data)

    public static func parse(_ data: Data) -> CareLevoInboundMessage? {
        guard let first = data.first else { return nil }
        let payload = Data(data.dropFirst())
        guard let opcode = CareLevoOpcode(rawValue: first) else {
            return .unknown(opcode: first, payload)
        }

        switch opcode {
        case .firstBonding: return .firstBonding
        default: return .other(opcode: opcode, payload)
        }
    }

    public var opcode: UInt8 {
        switch self {
        case .firstBonding: return CareLevoOpcode.firstBonding.rawValue
        case let .other(opcode, _): return opcode.rawValue
        case let .unknown(opcode, _): return opcode
        }
    }
}
