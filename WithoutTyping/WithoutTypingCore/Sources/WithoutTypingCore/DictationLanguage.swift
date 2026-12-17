import Foundation

/// 聽寫的主要語言。auto＝讓 Cohere Transcribe 2.0 自己偵測；指定語言時，混講會以它為主要語言、
/// 其他語言當夾雜詞處理（例如中文夾英文單字選「中文」通常較準）。主 App 與鍵盤透過 App Group 共用。
public enum DictationLanguage: String, CaseIterable, Sendable {
    case auto, zh, en, ja

    public var label: String {
        switch self {
        case .auto: return "自動"
        case .zh: return "中文"
        case .en: return "English"
        case .ja: return "日本語"
        }
    }

    /// 鍵盤按鍵上的短標籤
    public var shortLabel: String {
        switch self {
        case .auto: return "自動"
        case .zh: return "中"
        case .en: return "EN"
        case .ja: return "日"
        }
    }

    /// 鍵盤每按一次換下一個：自動 → 中 → EN → 日 → 自動
    public var next: DictationLanguage {
        let all = Self.allCases
        let i = all.firstIndex(of: self) ?? 0
        return all[(i + 1) % all.count]
    }

    static let key = "withouttyping.dictation-language"

    /// 讀不到就是 auto。
    public static var current: DictationLanguage {
        get {
            let raw = CoreStorage.defaults.string(forKey: key)
            return raw.flatMap(DictationLanguage.init(rawValue:)) ?? .auto
        }
        set {
            CoreStorage.defaults.set(newValue.rawValue, forKey: key)
        }
    }
}