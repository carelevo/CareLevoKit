import CoreBluetooth
import Foundation

protocol PeripheralManagerDelegate: AnyObject {
    /// 요청과 매칭되지 않은 메시지 (자동 보고, 알람, 늦은 응답)
    func peripheralManager(_ manager: PeripheralManager, didReceive message: CareLevoInboundMessage)
}

/// 패치 GATT 통신. write 는 응답이 올 때까지 블록하므로 CB 큐/메인에서 호출 금지
class PeripheralManager: NSObject {
    private let log = CareLevoLogger(category: "PeripheralManager")
    // 델리게이트가 다시 write 해도 데드락 안 나게 CB 큐와 분리
    private let deliveryQueue = DispatchQueue(label: "org.nightscout.CareLevoKit.peripheral-delivery", qos: .userInitiated)

    let peripheral: CBPeripheral
    weak var delegate: PeripheralManagerDelegate?
    private var setupCompletion: ((CareLevoConnectError?) -> Void)?

    private(set) var writeCharacteristic: CBCharacteristic?
    private(set) var writeType: CBCharacteristicWriteType = .withResponse
    private var pendingNotifyEnables = 0
    private(set) var isReady = false

    private let commandLock = NSLock()
    private let stateLock = NSLock()
    private var expectation: Expectation?
    // wait(for:since:) 가 대기 등록 전에 온 메시지를 찾을 때 사용
    private var recentInbound: [(date: Date, message: CareLevoInboundMessage)] = []
    private(set) var lastMatchedAt: Date = .distantPast
    private(set) var firstBondingReceived = false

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

        return awaitResult(pending, timeout: timeout, requestSent: true, name: "\(request.opcode)")
    }

    /// 응답 없는 송신 (ACK 류)
    @discardableResult func send(_ request: CareLevoRequest) -> CareLevoWriteError? {
        guard peripheral.state == .connected, isReady else { return .notConnected }
        guard let characteristic = writeCharacteristic else { return .noWriteCharacteristic }
        log.debug("[TX] \(request.data.spacedHexString()) (no wait)")
        peripheral.writeValue(request.data, for: characteristic, type: writeType)
        return nil
    }

    /// 요청 없이 수신 대기. since 이후 이미 온 메시지가 있으면 바로 반환
    func wait(
        for opcodes: Set<CareLevoOpcode>,
        since: Date? = nil,
        timeout: TimeInterval
    ) -> Result<CareLevoInboundMessage, CareLevoWriteError> {
        commandLock.lock()
        defer { commandLock.unlock() }

        let raw = Set(opcodes.map(\.rawValue))
        let threshold = since ?? lastMatchedAt

        stateLock.lock()
        if let index = recentInbound.firstIndex(where: { $0.date > threshold && raw.contains($0.message.opcode) }) {
            let entry = recentInbound.remove(at: index)
            lastMatchedAt = entry.date
            stateLock.unlock()
            return .success(entry.message)
        }
        let pending = Expectation(opcodes: raw)
        expectation = pending
        stateLock.unlock()

        return awaitResult(pending, timeout: timeout, requestSent: false, name: "wait \(opcodes)")
    }

    func waitForFirstBonding(timeout: TimeInterval) -> Bool {
        if firstBondingReceived { return true }
        if case .success = wait(for: [.firstBonding], since: .distantPast, timeout: timeout) { return true }
        return firstBondingReceived
    }

    /// 요청을 이미 보낸 뒤 끊기면 패치가 받았을 수도 있으므로 notConnected 가 아니라 timeout
    private func awaitResult(
        _ pending: Expectation,
        timeout: TimeInterval,
        requestSent: Bool,
        name: String
    ) -> Result<CareLevoInboundMessage, CareLevoWriteError> {
        _ = pending.group.wait(timeout: .now() + timeout)

        stateLock.lock()
        let result = pending.result
        if expectation === pending { expectation = nil }
        let ready = isReady
        stateLock.unlock()

        guard let message = result else {
            let linkUp = ready && peripheral.state == .connected
            guard requestSent || linkUp else { return .failure(.notConnected) }
            log.warning("응답 시간 초과: \(name) (링크 \(linkUp ? "유지" : "끊김"))")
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
        if case .firstBonding = message { firstBondingReceived = true }
        let now = Date()

        // 대기 중인 요청과 매칭되면 호출자에게만 전달
        stateLock.lock()
        if let pending = expectation, pending.result == nil, pending.opcodes.contains(message.opcode) {
            pending.result = message
            expectation = nil
            lastMatchedAt = now
            stateLock.unlock()
            pending.group.leave()
            return
        }
        recentInbound.append((date: now, message: message))
        if recentInbound.count > 16 { recentInbound.removeFirst(recentInbound.count - 16) }
        stateLock.unlock()

        deliveryQueue.async { [weak self] in
            guard let self = self else { return }
            self.delegate?.peripheralManager(self, didReceive: message)
        }
    }

    func peripheral(_: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error = error {
            log.warning("write 실패 \(characteristic.uuid.uuidString): \(error.localizedDescription)")
        }
    }
}
