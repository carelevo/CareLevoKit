import CoreBluetooth
import Foundation

class BluetoothManager: NSObject {
    private(set) var manager: CBCentralManager!
    let managerQueue = DispatchQueue(label: "org.nightscout.CareLevoKit.bluetoothManagerQueue", qos: .userInitiated)

    private(set) var peripheral: CBPeripheral?
    private var scanHandler: ((CareLevoDiscoveredPatch) -> Void)?
    private var connectCompletion: ((CareLevoConnectError?) -> Void)?

    var isScanning: Bool { manager.isScanning }
    var isConnected: Bool { peripheral?.state == .connected }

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
            self.peripheral = target
            self.connectCompletion = completion

            if target.state == .connected {
                self.finishConnect(nil)
                return
            }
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
    private func finishConnect(_ error: CareLevoConnectError?) {
        guard let completion = connectCompletion else { return }
        connectCompletion = nil
        DispatchQueue.global(qos: .userInitiated).async { completion(error) }
    }
}

// MARK: - CBCentralManagerDelegate

extension BluetoothManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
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
        finishConnect(nil)
    }

    func centralManager(_: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error _: Error?) {
        guard peripheral.identifier == self.peripheral?.identifier else { return }
        finishConnect(.failedToConnectToDevice)
    }

    func centralManager(_: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error _: Error?) {
        guard peripheral.identifier == self.peripheral?.identifier else { return }
        finishConnect(.failedToConnectToDevice)
    }
}
