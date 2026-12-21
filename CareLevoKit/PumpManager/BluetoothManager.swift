import CoreBluetooth
import Foundation

class BluetoothManager: NSObject {
    weak var messageDelegate: PeripheralManagerDelegate?

    private let log = CareLevoLogger(category: "BluetoothManager")
    private(set) var manager: CBCentralManager!
    let managerQueue = DispatchQueue(label: "org.nightscout.CareLevoKit.bluetoothManagerQueue", qos: .userInitiated)

    private(set) var peripheral: CBPeripheral?
    private(set) var peripheralManager: PeripheralManager?
    private var scanHandler: ((CareLevoDiscoveredPatch) -> Void)?
    private var connectCompletion: ((CareLevoConnectError?) -> Void)?

    var isScanning: Bool { manager.isScanning }
    var isConnected: Bool {
        peripheral?.state == .connected && peripheralManager?.isReady == true
    }

    override init() {
        super.init()
        managerQueue.sync {
            self.manager = CBCentralManager(
                delegate: self,
                queue: managerQueue,
                options: [CBCentralManagerOptionShowPowerAlertKey: true]
            )
        }
    }

    // MARK: 스캔

    /// RSSI 갱신을 위해 중복 발견도 매번 handler 호출
    func startScan(_ handler: @escaping (CareLevoDiscoveredPatch) -> Void) -> CareLevoConnectError? {
        guard manager.state == .poweredOn else { return .bluetoothUnavailable(manager.state) }
        managerQueue.async {
            self.scanHandler = handler
            self.manager.scanForPeripherals(
                withServices: [.careLevoService],
                options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
            )
            // 이미 연결돼 있는 기기는 didDiscover 로 안 들어옴
            for connected in self.manager.retrieveConnectedPeripherals(withServices: [.careLevoService]) {
                handler(CareLevoDiscoveredPatch(
                    peripheral: connected,
                    name: connected.name ?? "CareLevo",
                    rssi: 0,
                    discoveredAt: Date()
                ))
            }
            self.log.info("스캔 시작")
        }
        return nil
    }

    func stopScan() {
        managerQueue.async {
            self.stopScanOnQueue()
        }
    }

    private func stopScanOnQueue() {
        if manager.isScanning { manager.stopScan() }
        scanHandler = nil
    }

    // MARK: 연결

    func connect(to target: CBPeripheral, completion: @escaping (CareLevoConnectError?) -> Void) {
        managerQueue.async {
            self.stopScanOnQueue()
            if let current = self.peripheral, current.identifier != target.identifier, current.state != .disconnected {
                self.manager.cancelPeripheralConnection(current)
            }
            if self.peripheral?.identifier != target.identifier {
                self.peripheralManager?.cleanup()
                self.peripheralManager = nil
            }
            self.peripheral = target
            self.connectCompletion = completion

            if self.isConnected {
                self.finishConnect(nil)
                return
            }
            if target.state == .connected {
                // iOS 는 연결돼 있지만 GATT 준비가 안 된 경우
                self.setUpGatt(target)
                return
            }
            self.log.info("연결 시도: \(target.name ?? "?") \(target.identifier)")
            self.manager.connect(target, options: [CBConnectPeripheralOptionNotifyOnDisconnectionKey: true])
        }
    }

    func disconnect() {
        managerQueue.async {
            if let peripheral = self.peripheral, peripheral.state != .disconnected {
                self.manager.cancelPeripheralConnection(peripheral)
            }
        }
    }

    /// managerQueue 에서만 호출
    private func setUpGatt(_ peripheral: CBPeripheral) {
        peripheralManager?.cleanup()
        let manager = PeripheralManager(peripheral: peripheral) { [weak self] error in
            if let error = error { self?.log.error("GATT 준비 실패: \(error)") }
            self?.finishConnect(error)
        }
        manager.delegate = messageDelegate
        peripheralManager = manager
    }

    /// managerQueue 에서만 호출
    private func finishConnect(_ error: CareLevoConnectError?) {
        guard let completion = connectCompletion else { return }
        connectCompletion = nil
        DispatchQueue.global(qos: .userInitiated).async { completion(error) }
    }

    // MARK: 명령 위임

    func write(
        _ request: CareLevoRequest,
        expecting opcodes: Set<CareLevoOpcode>,
        timeout: TimeInterval = 10
    ) -> Result<CareLevoInboundMessage, CareLevoWriteError> {
        guard let peripheralManager else { return .failure(.notConnected) }
        return peripheralManager.write(request, expecting: opcodes, timeout: timeout)
    }

    @discardableResult func send(_ request: CareLevoRequest) -> CareLevoWriteError? {
        guard let peripheralManager else { return .notConnected }
        return peripheralManager.send(request)
    }

    func wait(
        for opcodes: Set<CareLevoOpcode>,
        since: Date? = nil,
        timeout: TimeInterval
    ) -> Result<CareLevoInboundMessage, CareLevoWriteError> {
        guard let peripheralManager else { return .failure(.notConnected) }
        return peripheralManager.wait(for: opcodes, since: since, timeout: timeout)
    }
}

// MARK: - CBCentralManagerDelegate

extension BluetoothManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        log.info("central 상태: \(central.state.rawValue)")
        if central.state != .poweredOn {
            stopScanOnQueue()
            finishConnect(.bluetoothUnavailable(central.state))
        }
    }

    func centralManager(
        _: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        guard name.localizedCaseInsensitiveContains("CareLevo") else { return }
        scanHandler?(CareLevoDiscoveredPatch(peripheral: peripheral, name: name, rssi: RSSI.intValue, discoveredAt: Date()))
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        // 이전 대상의 늦은 연결은 끊음
        guard peripheral.identifier == self.peripheral?.identifier else {
            central.cancelPeripheralConnection(peripheral)
            return
        }
        log.info("연결됨: \(peripheral.name ?? "?")")
        setUpGatt(peripheral)
    }

    func centralManager(_: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral.identifier == self.peripheral?.identifier else { return }
        log.error("연결 실패: \(error?.localizedDescription ?? "-")")
        finishConnect(.failedToConnectToDevice)
    }

    func centralManager(_: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral.identifier == self.peripheral?.identifier else { return }
        log.info("연결 끊김: \(error?.localizedDescription ?? "-")")
        peripheralManager?.cleanup()
        peripheralManager = nil
        finishConnect(.failedToConnectToDevice)
    }
}
