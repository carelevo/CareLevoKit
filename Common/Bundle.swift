import Foundation

/// 프레임워크 번들을 찾기 위한 앵커 클래스.
///
/// `Bundle(for:)`는 클래스가 필요하므로 UI/에셋/문자열 로딩이 모두 이 타입을 기준으로 번들을 얻는다.
/// (MedtrumKit은 HUDProvider 클래스를 앵커로 쓰지만, 프로토콜 계층만으로도 컴파일되도록 별도 마커를 둔다.)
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
