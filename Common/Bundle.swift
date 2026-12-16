import Foundation

/// Bundle(for:) 용 앵커 클래스
public final class CareLevoKitBundleMarker: NSObject {}

extension Bundle {
    /// CareLevoKit 프레임워크 번들.
    static var careLevoKit: Bundle {
        Bundle(for: CareLevoKitBundleMarker.self)
    }

    /// 호스트 앱 표시 이름 (온보딩 문구의 `appName` 환경값에 사용).
    var bundleDisplayName: String {
        object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? "Trio"
    }
}
