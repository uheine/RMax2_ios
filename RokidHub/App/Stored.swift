import Foundation

/// Kleine Hilfe, um Einstellungen in den UserDefaults zu sichern.
/// (`@AppStorage` funktioniert nicht innerhalb von `@Observable`-Klassen.)
enum Stored {
    private static var defaults: UserDefaults { .standard }

    static func double(_ key: String, _ fallback: Double) -> Double {
        defaults.object(forKey: key) as? Double ?? fallback
    }

    static func bool(_ key: String, _ fallback: Bool) -> Bool {
        defaults.object(forKey: key) as? Bool ?? fallback
    }

    static func string(_ key: String, _ fallback: String) -> String {
        defaults.string(forKey: key) ?? fallback
    }

    static func value<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
        defaults.string(forKey: key).flatMap(T.init(rawValue:)) ?? fallback
    }

    static func codable<T: Decodable>(_ key: String, _ fallback: T) -> T {
        guard let data = defaults.data(forKey: key), let value = try? JSONDecoder().decode(T.self, from: data) else {
            return fallback
        }
        return value
    }

    static func set(_ value: Any?, _ key: String) { defaults.set(value, forKey: key) }

    static func set<T: RawRepresentable>(_ value: T, _ key: String) where T.RawValue == String {
        defaults.set(value.rawValue, forKey: key)
    }

    static func setCodable<T: Encodable>(_ value: T, _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }
}
