import Foundation

/// leave()가 enter()보다 많이 불려도 크래시하지 않는 DispatchGroup 래퍼
final class CareLevoKitDispatchGroup {
    private let group = DispatchGroup()
    private let lock = NSLock()
    private var count = 0

    func enter() {
        lock.lock()
        count += 1
        lock.unlock()
        group.enter()
    }

    func leave() {
        lock.lock()
        count -= 1
        guard count >= 0 else {
            lock.unlock()
            return
        }
        lock.unlock()
        group.leave()
    }

    @discardableResult func wait(timeout: DispatchTime) -> DispatchTimeoutResult {
        group.wait(timeout: timeout)
    }
}
