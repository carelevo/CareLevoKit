import CoreBluetooth
import Foundation

/// 연결된 패치의 GATT 준비 (서비스/특성 탐색, notify 구독)
class PeripheralManager: NSObject {
    let peripheral: CBPeripheral
    private var setupCompletion: ((CareLevoConnectError?) -> Void)?

    private(set) var writeCharacteristic: CBCharacteristic?
    private(set) var writeType: CBCharacteristicWriteType = .withResponse
    private var pendingNotifyEnables = 0
    private(set) var isReady = false

    init(peripheral: CBPeripheral, setupCompletion: @escaping (CareLevoConnectError?) -> Void) {
        self.peripheral = peripheral
        self.setupCompletion = setupCompletion
        super.init()
        peripheral.delegate = self
        peripheral.discoverServices([.careLevoService])
    }

    func cleanup() {
        isReady = false
        writeCharacteristic = nil
        setupCompletion = nil
    }

    private func finishSetup(_ error: CareLevoConnectError?) {
        guard let completion = setupCompletion else { return }
        setupCompletion = nil
        completion(error)
    }
}

// MARK: - CBPeripheralDelegate

extension PeripheralManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error = error {
            finishSetup(.failedToDiscoverServices(error.localizedDescription))
            return
        }
        guard let service = peripheral.services?.first(where: { $0.uuid == .careLevoService }) else {
            let found = peripheral.services?.map(\.uuid.uuidString).joined(separator: ", ") ?? "none"
            finishSetup(.failedToDiscoverServices("No CareLevo service found - \(found)"))
            return
        }
        peripheral.discoverCharacteristics([.careLevoRX, .careLevoTX], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error = error {
            finishSetup(.failedToDiscoverCharacteristics(error.localizedDescription))
            return
        }
        let characteristics = service.characteristics ?? []

        // write 대상은 properties 로 선택
        // TODO: 실기에서 write 특성 확정되면 UUID 로 고정
        if let writable = characteristics.first(where: { $0.properties.contains(.write) }) {
            writeCharacteristic = writable
            writeType = .withResponse
        } else if let writable = characteristics.first(where: { $0.properties.contains(.writeWithoutResponse) }) {
            writeCharacteristic = writable
            writeType = .withoutResponse
        } else {
            writeCharacteristic = characteristics.first(where: { $0.uuid == .careLevoTX })
            writeType = .withResponse
        }

        let notifiables = characteristics.filter { $0.properties.contains(.notify) || $0.properties.contains(.indicate) }
        guard writeCharacteristic != nil, !notifiables.isEmpty else {
            let found = characteristics.map { "\($0.uuid.uuidString)(\($0.properties.rawValue))" }.joined(separator: ", ")
            finishSetup(.failedToDiscoverCharacteristics("Failed to discover write/notify characteristic - \(found)"))
            return
        }

        pendingNotifyEnables = notifiables.count
        for characteristic in notifiables {
            peripheral.setNotifyValue(true, for: characteristic)
        }
    }

    func peripheral(_: CBPeripheral, didUpdateNotificationStateFor _: CBCharacteristic, error: Error?) {
        if let error = error {
            finishSetup(.failedToEnableNotify(error.localizedDescription))
            return
        }
        pendingNotifyEnables -= 1
        if pendingNotifyEnables <= 0, !isReady {
            isReady = true
            finishSetup(nil)
        }
    }
}
