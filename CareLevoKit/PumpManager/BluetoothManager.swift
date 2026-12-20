import CoreBluetooth
import Foundation

class BluetoothManager: NSObject {
    private(set) var manager: CBCentralManager!
    let managerQueue = DispatchQueue(label: "org.nightscout.CareLevoKit.bluetoothManagerQueue", qos: .userInitiated)

    private var scanHandler: ((CareLevoDiscoveredPatch) -> Void)?

    var isScanning: Bool { manager.isScanning }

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
}

// MARK: - CBCentralManagerDelegate

extension BluetoothManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state != .poweredOn {
            stopScanOnQueue()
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
}
