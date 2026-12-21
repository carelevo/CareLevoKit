import Foundation

/// 패킷 첫 바이트. 응답은 대체로 요청 + 0x60
public enum CareLevoOpcode: UInt8, CaseIterable {
    // MARK: 페어링 / 인증

    case firstBonding = 0x01
    case macAddressRequest = 0x3B
    case macAddressResponse = 0x9B
    case appAuthReport = 0x4B
    // 0xBA, 0xBB 둘 다 인증 성공
    case appAuthAck = 0xBA
    case appAuthAckAlt = 0xBB

    // MARK: 설치 / 시간

    case setTimeRequest = 0x11
    case setTimeResponse = 0x71
    case patchInfoRequest = 0x33
    case patchInfoReport1 = 0x93
    case patchInfoReport2 = 0x94
}
