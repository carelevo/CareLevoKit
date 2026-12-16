import CoreBluetooth

// CareLevo 패치 GATT UUID
extension CBUUID {
    static let careLevoService = CBUUID(string: "E1B40001-FFC4-4DAA-A49B-1C92F99072AB")
    static let careLevoRX = CBUUID(string: "E1B40002-FFC4-4DAA-A49B-1C92F99072AB")
    static let careLevoTX = CBUUID(string: "E1B40003-FFC4-4DAA-A49B-1C92F99072AB")
}
