import Foundation

/// Small UserDefaults facade with explicit keys; keeps persistence testable.
public final class AXStore {
    public enum Key: String {
        case licenseStatus = "ax.license.status"
        case licenseReadyAt = "ax.license.ready_at"
        case cardCode = "ax.license.card"
        case noticeRevision = "ax.notice.revision"
        case noticePayload = "ax.notice.payload"
        case noticeDismissed = "ax.notice.dismissed"
        case themeSettings = "ax.hud.theme"
        case menuSettings = "ax.hud.menu"
    }

    private let defaults: UserDefaults
    private let lock = NSLock()

    public init(suiteName: String? = nil) {
        if let suiteName, let d = UserDefaults(suiteName: suiteName) {
            self.defaults = d
        } else {
            self.defaults = .standard
        }
    }

    public func integer(_ key: Key) -> Int {
        lock.lock(); defer { lock.unlock() }
        return defaults.integer(forKey: key.rawValue)
    }

    public func hasValue(_ key: Key) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return defaults.object(forKey: key.rawValue) != nil
    }

    public func set(_ value: Int, for key: Key) {
        lock.lock(); defer { lock.unlock() }
        defaults.set(value, forKey: key.rawValue)
    }

    // MARK: - Dynamic keys (menu rows persist under one key per item id)

    public func integerValue(forKey key: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return defaults.integer(forKey: key)
    }

    public func hasValue(forKey key: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return defaults.object(forKey: key) != nil
    }

    public func setInteger(_ value: Int, forKey key: String) {
        lock.lock(); defer { lock.unlock() }
        defaults.set(value, forKey: key)
    }

    public func doubleValue(forKey key: String) -> Double {
        lock.lock(); defer { lock.unlock() }
        return defaults.double(forKey: key)
    }

    public func setDouble(_ value: Double, forKey key: String) {
        lock.lock(); defer { lock.unlock() }
        defaults.set(value, forKey: key)
    }

    public func string(_ key: Key) -> String? {
        lock.lock(); defer { lock.unlock() }
        return defaults.string(forKey: key.rawValue)
    }

    public func set(_ value: String?, for key: Key) {
        lock.lock(); defer { lock.unlock() }
        defaults.set(value, forKey: key.rawValue)
    }

    public func data(_ key: Key) -> Data? {
        lock.lock(); defer { lock.unlock() }
        return defaults.data(forKey: key.rawValue)
    }

    public func set(_ value: Data?, for key: Key) {
        lock.lock(); defer { lock.unlock() }
        defaults.set(value, forKey: key.rawValue)
    }
}
