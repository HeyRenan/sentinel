import Foundation

enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case auto
    case en
    case pt

    var id: String { rawValue }
}

enum L10n {
    private static let lock = NSLock()
    private static var setting: AppLanguage = .auto

    static func set(_ language: AppLanguage) {
        lock.lock()
        setting = language
        lock.unlock()
    }

    static var currentSetting: AppLanguage {
        lock.lock()
        defer { lock.unlock() }
        return setting
    }

    static var resolved: AppLanguage {
        let configured = currentSetting
        if configured != .auto {
            return configured
        }
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
        return preferred.hasPrefix("pt") ? .pt : .en
    }

    static var isPortuguese: Bool {
        resolved == .pt
    }
}

func tr(_ en: String, pt: String) -> String {
    L10n.isPortuguese ? pt : en
}
