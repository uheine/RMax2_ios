import Foundation
import Security

/// Welche KI der Assistent nutzt.
enum AIProvider: String, CaseIterable, Identifiable, Sendable {
    case apple, claude, openai

    var id: String { rawValue }

    var title: String {
        switch self {
        case .apple: "Apple Intelligence"
        case .claude: "Claude (Anthropic)"
        case .openai: "ChatGPT (OpenAI)"
        }
    }

    var defaultModel: String {
        switch self {
        case .apple: ""
        case .claude: "claude-opus-5-5"
        case .openai: "gpt-5.1"
        }
    }

    /// Firma hinter dem Dienst, für Hinweise und die Zustimmungsabfrage.
    var company: String {
        switch self {
        case .apple: "Apple"
        case .claude: "Anthropic"
        case .openai: "OpenAI"
        }
    }

    var keyPlaceholder: String {
        switch self {
        case .apple: ""
        case .claude: "sk-ant-…"
        case .openai: "sk-…"
        }
    }
}

/// Anbieter, Modelle und API-Keys. Die Keys liegen im Schlüsselbund, nicht in den UserDefaults.
@MainActor
@Observable
final class AISettings {
    static let shared = AISettings()

    var provider = Stored.value("ai.provider", AIProvider.apple) { didSet { Stored.set(provider, "ai.provider") } }
    var claudeModel = Stored.string("ai.claude.model", AIProvider.claude.defaultModel) {
        didSet { Stored.set(claudeModel, "ai.claude.model") }
    }
    var openAIModel = Stored.string("ai.openai.model", AIProvider.openai.defaultModel) {
        didSet { Stored.set(openAIModel, "ai.openai.model") }
    }
    var claudeKey = Keychain.read("ai.claude.key") { didSet { Keychain.write(claudeKey, "ai.claude.key") } }
    var openAIKey = Keychain.read("ai.openai.key") { didSet { Keychain.write(openAIKey, "ai.openai.key") } }

    /// Anbieter, denen der Nutzer ausdrücklich erlaubt hat, seine Fragen zu bekommen.
    private var consented = Set(Stored.codable("ai.consent", [String]())) {
        didSet { Stored.setCodable(consented.sorted(), "ai.consent") }
    }

    private init() {}

    /// Hat der Nutzer zugestimmt, dass Fragen an diesen Anbieter gehen? Apple Intelligence braucht das nicht.
    func hasConsent(for provider: AIProvider) -> Bool {
        provider == .apple || consented.contains(provider.rawValue)
    }

    func setConsent(_ granted: Bool, for provider: AIProvider) {
        guard provider != .apple else { return }
        if granted {
            consented.insert(provider.rawValue)
        } else {
            consented.remove(provider.rawValue)
            if self.provider == provider { self.provider = .apple }
        }
    }

    func key(for provider: AIProvider) -> String {
        switch provider {
        case .apple: ""
        case .claude: claudeKey.trimmingCharacters(in: .whitespacesAndNewlines)
        case .openai: openAIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    func model(for provider: AIProvider) -> String {
        let name: String
        switch provider {
        case .apple: return ""
        case .claude: name = claudeModel
        case .openai: name = openAIModel
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? provider.defaultModel : trimmed
    }
}

/// Minimaler Zugriff auf den Schlüsselbund (nur auf diesem Gerät, nicht in iCloud).
enum Keychain {
    private static let service = "com.uheine.RokidHub"

    static func read(_ account: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func write(_ value: String, _ account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}
