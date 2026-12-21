import CoreBluetooth
import Foundation

/// 패치 GATT 통신. write 는 응답이 올 때까지 블록하므로 CB 큐/메인에서 호출 금지
class PeripheralManager: NSObject {
    private let log = CareLevoLogger(category: "PeripheralManager")

    let peripheral: CBPeripheral
    private var setupCompletion: ((CareLevoConnectError?) -> Void)?

    private(set) var writeCharacteristic: CBCharacteristic?
    private(set) var writeType: CBCharacteristicWriteType = .withResponse
    private var pendingNotifyEnables = 0
    private(set) var isReady = false

    private let commandLock = NSLock()
    private let stateLock = NSLock()
    private var expectation: Expectation?

    private final class Expectation {
        let opcodes: Set<UInt8>
        let group = CareLevoKitDispatchGroup()
        var result: CareLevoInboundMessage?

        init(opcodes: Set<UInt8>) {
            self.opcodes = opcodes
            group.enter()
        }
    }

    init(peripheral: CBPeripheral, setupCompletion: @escaping (CareLevoConnectError?) -> Void) {
        self.peripheral = peripheral
        self.setupCompletion = setupCompletion
        super.init()
        peripheral.delegate = self
        peripheral.discoverServices([.careLevoService])
    }

    /// 연결 끊김: 대기 중인 명령은 바로 실패
    func cleanup() {
        stateLock.lock()
        let pending = expectation
        expectation = nil
        isReady = false
        stateLock.unlock()
        pending?.group.leave()
        writeCharacteristic = nil
        setupCompletion = nil
    }

    // MARK: 송신

    /// 요청 후 opcodes 중 하나의 응답을 기다림
    func write(
        _ request: CareLevoRequest,
        expecting opcodes: Set<CareLevoOpcode>,
        timeout: TimeInterval = 10
    ) -> Result<CareLevoInboundMessage, CareLevoWriteError> {
        commandLock.lock()
        defer { commandLock.unlock() }

        guard peripheral.state == .connected, isReady else { return .failure(.notConnected) }
        guard let characteristic = writeCharacteristic else { return .failure(.noWriteCharacteristic) }

        let pending = Expectation(opcodes: Set(opcodes.map(\.rawValue)))
        stateLock.lock()
        expectation = pending
        stateLock.unlock()

        log.debug("[TX] \(request.data.spacedHexString())")
        peripheral.writeValue(request.data, for: characteristic, type: writeType)

        _ = pending.group.wait(timeout: .now() + timeout)

        stateLock.lock()
        let result = pending.result
        if expectation === pending { expectation = nil }
        stateLock.unlock()

        guard let message = result else {
            log.warning("응답 시간 초과: \(request.opcode)")
            return .failure(.timeout)
        }
        return .success(message)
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
            log.error("서비스 탐색 실패: \(error.localizedDescription)")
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
            log.error("notify 활성화 실패: \(error.localizedDescription)")
            finishSetup(.failedToEnableNotify(error.localizedDescription))
            return
        }
        pendingNotifyEnables -= 1
        if pendingNotifyEnables <= 0, !isReady {
            stateLock.lock()
            isReady = true
            stateLock.unlock()
            log.info("GATT 준비 완료")
            finishSetup(nil)
        }
    }

    func peripheral(_: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error = error {
            log.error("수신 오류: \(error.localizedDescription)")
            return
        }
        guard let data = characteristic.value, !data.isEmpty else { return }
        log.debug("[RX] \(data.spacedHexString())")

        guard let message = CareLevoInboundMessage.parse(data) else { return }

        stateLock.lock()
        if let pending = expectation, pending.result == nil, pending.opcodes.contains(message.opcode) {
            pending.result = message
            expectation = nil
            stateLock.unlock()
            pending.group.leave()
            return
        }
        stateLock.unlock()
    }

    func peripheral(_: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error = error {
            log.warning("write 실패 \(characteristic.uuid.uuidString): \(error.localizedDescription)")
        }
    }
}
