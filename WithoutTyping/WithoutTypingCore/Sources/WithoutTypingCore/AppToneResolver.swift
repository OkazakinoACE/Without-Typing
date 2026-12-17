import Foundation

/// Maps a frontmost app's bundleIdentifier to a tone category for dictation polish.
/// Pure Swift (no AppKit) so it runs under `swift test`.
///
/// Matching is by bundleIdentifier ONLY — app display names change with the
/// system locale and must never be the key (plan §3 acceptance rule).
public enum ToneCategory: String, Codable, Equatable, Sendable {
    /// Mail-like: formal, complete sentences.
    case formal
    /// Chat / IM: short, natural spoken wording.
    case casual
    /// IDE / terminal: keep code tokens and technical terms, only fix flow and punctuation.
    case codePreserving
}

public struct AppToneResolver: Sendable {
    /// bundleIdentifier -> category. Extend via `overrides`, not by editing this table.
    public static let builtinTable: [String: ToneCategory] = [
        // Mail
        "com.apple.mail": .formal,
        "com.microsoft.Outlook": .formal,
        "com.readdle.smartemail-Mac": .formal,
        // Instant messaging
        "com.tinyspeck.slackmacgap": .casual,
        "ru.keepcoder.Telegram": .casual,
        "net.whatsapp.WhatsApp": .casual,
        "com.apple.MobileSMS": .casual,
        "com.tencent.xinWeChat": .casual,
        "jp.naver.line.mac": .casual,
        // Development
        "com.apple.dt.Xcode": .codePreserving,
        "com.microsoft.VSCode": .codePreserving,
        "com.apple.Terminal": .codePreserving,
        "com.googlecode.iterm2": .codePreserving,
        "dev.warp.Warp-Stable": .codePreserving,
        "com.todesktop.230313mzl4w4u92": .codePreserving, // Cursor
    ]

    /// User overrides: bundleIdentifier -> category rawValue (persisted in UserDefaults by the App layer).
    public var overrides: [String: String]
    /// Master switch `autoAppToneEnabled`; when false, resolution always returns nil.
    public var autoAppToneEnabled: Bool

    public init(overrides: [String: String] = [:], autoAppToneEnabled: Bool = true) {
        self.overrides = overrides
        self.autoAppToneEnabled = autoAppToneEnabled
    }

    /// Resolve a tone category for `bundleID`.
    /// Returns nil when disabled, bundleID is nil/empty, or nothing matches.
    public func category(for bundleID: String?) -> ToneCategory? {
        guard autoAppToneEnabled, let bundleID, !bundleID.isEmpty else { return nil }
        if let raw = overrides[bundleID], let cat = ToneCategory(rawValue: raw) {
            return cat
        }
        return Self.builtinTable[bundleID]
    }

    /// Human-readable instruction line injected into the polish prompt (empty when nil).
    public func promptHint(for bundleID: String?) -> String {
        guard let category = category(for: bundleID) else { return "" }
        switch category {
        case .formal:
            return "目標 App 是郵件類：輸出正式、完整的句子，段落清楚。"
        case .casual:
            return "目標 App 是即時通訊類：輸出簡潔自然的口語短句，不要太正式。"
        case .codePreserving:
            return "目標 App 是程式開發類：保留程式碼與技術術語原文，僅修順語氣與標點。"
        }
    }
}
