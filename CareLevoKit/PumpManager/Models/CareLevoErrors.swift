import CoreBluetooth
import Foundation

public enum CareLevoConnectError: LocalizedError, Equatable {
    case bluetoothUnavailable(CBManagerState)
    case failedToConnectToDevice
    case failedToDiscoverServices(String)
    case failedToDiscoverCharacteristics(String)
    case failedToEnableNotify(String)

    public var errorDescription: String? {
        switch self {
        case let .bluetoothUnavailable(state):
            return String(
                format: String(localized: "Bluetooth unavailable (state %lld)", comment: "connect error"),
                state.rawValue
            )
        case .failedToConnectToDevice:
            return String(localized: "Failed to connect to the patch", comment: "connect error")
        case let .failedToDiscoverServices(reason),
             let .failedToDiscoverCharacteristics(reason),
             let .failedToEnableNotify(reason):
            return reason
        }
    }
}

public struct CareLevoDiscoveredPatch: Equatable {
    public let peripheral: CBPeripheral
    public let name: String
    public let rssi: Int
    public let discoveredAt: Date

    // RSSI -50 초과면 근거리
    public var isNearby: Bool { rssi > -50 }

    public static func == (lhs: CareLevoDiscoveredPatch, rhs: CareLevoDiscoveredPatch) -> Bool {
        lhs.peripheral.identifier == rhs.peripheral.identifier
    }
}
