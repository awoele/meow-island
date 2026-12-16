import AppKit
import Foundation

/// Normal launches never enable fixtures or test-only commands.
enum UIReview {
    static var isEnabled: Bool { CommandLine.arguments.contains("--ui-preview") }
    static var acceptsInteraction: Bool { isEnabled && CommandLine.arguments.contains("--interactive-preview") }
    static var variant: String { CommandLine.arguments.first(where: { $0.hasPrefix("--preview-scene=") }).map { String($0.dropFirst(16)) } ?? "home" }
}

/// Production uses the existing standard domain. Visual tests use only an in-memory dictionary.
enum MeowDefaults {
    static let shared: UserDefaults = UIReview.isEnabled ? PreviewDefaults(memoryOnly: true) : .standard
}

private final class PreviewDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    private let lock = NSRecursiveLock()
    init(memoryOnly: Bool) { super.init(suiteName: "com.shane.meowisland.preview.memory")! }
    override func object(forKey key: String) -> Any? {
        lock.lock(); defer { lock.unlock() }; return values[key]
    }
    override func set(_ value: Any?, forKey key: String) {
        lock.lock(); defer { lock.unlock() }; values[key] = value
    }
    override func set(_ value: Bool, forKey key: String) { set(NSNumber(value: value), forKey: key) }
    override func set(_ value: Int, forKey key: String) { set(NSNumber(value: value), forKey: key) }
    override func set(_ value: Float, forKey key: String) { set(NSNumber(value: value), forKey: key) }
    override func set(_ value: Double, forKey key: String) { set(NSNumber(value: value), forKey: key) }
    override func removeObject(forKey key: String) { set(nil, forKey: key) }
    override func bool(forKey key: String) -> Bool { (object(forKey: key) as? NSNumber)?.boolValue ?? false }
    override func integer(forKey key: String) -> Int { (object(forKey: key) as? NSNumber)?.intValue ?? 0 }
    override func double(forKey key: String) -> Double { (object(forKey: key) as? NSNumber)?.doubleValue ?? 0 }
    override func float(forKey key: String) -> Float { (object(forKey: key) as? NSNumber)?.floatValue ?? 0 }
    override func string(forKey key: String) -> String? { object(forKey: key) as? String }
    override func stringArray(forKey key: String) -> [String]? { object(forKey: key) as? [String] }
    override func array(forKey key: String) -> [Any]? { object(forKey: key) as? [Any] }
    override func dictionary(forKey key: String) -> [String: Any]? { object(forKey: key) as? [String: Any] }
    override func data(forKey key: String) -> Data? { object(forKey: key) as? Data }
    override func dictionaryRepresentation() -> [String: Any] { lock.lock(); defer { lock.unlock() }; return values }
    override func register(defaults registrationDictionary: [String: Any]) {
        lock.lock(); defer { lock.unlock() }
        for (key, value) in registrationDictionary where values[key] == nil { values[key] = value }
    }
}
