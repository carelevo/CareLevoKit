import Foundation

extension Data {
    /// 로그용 16진 문자열 ("0A 1B 2C")
    func spacedHexString() -> String {
        map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    /// ASCII 구간을 문자열로 (패치 lot/펌웨어/모델명).
    func asciiString(_ range: Range<Int>) -> String? {
        guard count >= range.upperBound else { return nil }
        let slice = self[(startIndex + range.lowerBound) ..< (startIndex + range.upperBound)]
        return String(data: slice, encoding: .ascii)?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
    }
}
