// TranslationMode.swift — P1-6 翻譯模式：Core 層邏輯（開關、目標語言、instructions 組裝）
// 開關與目標語言存 App Group（與 DictationLanguage 同套機制），鍵盤按鍵與主 App 共用。
// 設計：開啟時 PolishService.polish() 改走翻譯 instructions；關閉時完全維持原本潤飾行為。
import Foundation

public enum TranslationTarget: String, CaseIterable, Sendable {
    case zh, en, ja

    public var label: String {
        switch self {
        case .zh: return "繁中"
        case .en: return "English"
        case .ja: return "日文"
        }
    }

    /// 鍵盤按鍵上的短標籤
    public var shortLabel: String {
        switch self {
        case .zh: return "繁"
        case .en: return "EN"
        case .ja: return "日"
        }
    }

    /// 每按一次換下一個：繁中 → English → 日文 → 繁中
    public var next: TranslationTarget {
        let all = Self.allCases
        let i = all.firstIndex(of: self) ?? 0
        return all[(i + 1) % all.count]
    }
}

public enum TranslationMode {
    static let enabledKey = "withouttyping.translate-enabled"
    static let targetKey = "withouttyping.translate-target"

    /// 翻譯模式開關（讀不到＝關閉）。
    public static var isEnabled: Bool {
        get {
            CoreStorage.defaults.bool(forKey: enabledKey) ?? false
        }
        set {
            CoreStorage.defaults.set(newValue, forKey: enabledKey)
        }
    }

    /// 翻譯目標語言（讀不到＝繁中）。
    public static var targetLanguage: TranslationTarget {
        get {
            let raw = CoreStorage.defaults.string(forKey: targetKey)
            return raw.flatMap(TranslationTarget.init(rawValue:)) ?? .zh
        }
        set {
            CoreStorage.defaults.set(newValue.rawValue, forKey: targetKey)
        }
    }

    /// 翻譯模式的 AFM instructions（依目標語言組裝）。
    public static func instructions(for target: TranslationTarget) -> String {
        let langName: String
        switch target {
        case .zh: langName = "繁體中文（台灣用字）"
        case .en: langName = "English"
        case .ja: langName = "日本語"
        }
        return """
        你是一個聽寫翻譯器。你的唯一工作是把語音轉錄的原稿翻譯成\
        \(langName)。規則：(1) 只輸出翻譯後的文字本身，不要加說明、引號或標題；\
        (2) 專有名詞、人名、品牌名可以保留原文；(3) 忠實翻譯原意，不得增刪資訊；\
        (4) 目標語言的標點依該語言習慣（中文用全形、英文用半形）；\
        (5) 若原稿已是目標語言，只整理標點與明顯錯字，不得改寫內容。
        """
    }
}