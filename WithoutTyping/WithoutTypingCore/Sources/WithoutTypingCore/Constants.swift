// WithoutTypingCore — 通訊協定常數
//
// Darwin 通知與 App Group 識別字串。兩側（主 App 與鍵盤擴充）共用這份定義，
// 不各寫一份。

import Foundation

// MARK: - App Group

/// App Group 識別字串。
///
/// 執行期優先讀主 App Info.plist 的自訂 key `WTAppGroupIdentifier`（由
/// Config.xcconfig 的 WT_APP_GROUP 注入）；讀不到才 fallback 預設值。
/// 這樣「只改 Config.xcconfig 一處」就能讓 bundle ID／App Group／entitlements／
/// 程式常數全部跟隨。
public enum WithoutTypingAppGroup {
    /// 預設 App Group 識別字串（Info.plist 未注入時使用）。
    public static let fallbackIdentifier = "group.com.withouttyping.withouttyping"

    /// App Group 識別字串：Info.plist 的 WTAppGroupIdentifier 優先。
    public static let identifier: String = {
        if let injected = Bundle.main.object(forInfoDictionaryKey: "WTAppGroupIdentifier")
            as? String, !injected.isEmpty {
            return injected
        }
        return fallbackIdentifier
    }()

    /// App Group 共用區內的訊息檔名（鍵盤與主 App 各自讀寫）。
    public static let mailboxFileName = "withouttyping-mailbox.json"

    /// 主 App 下載、鍵盤讀取的共用模型目錄（App Group 容器內）。讀它需要完整取用。
    ///
    /// ⚠️ macOS 陷阱（實測確認）：`containerURL(forSecurityApplicationGroupIdentifier:)`
    /// 在**沒有 App Group entitlement 的 macOS App** 上仍可能回傳非 nil 的
    /// `~/Library/Group Containers/<group>/…` URL（實測：本機無 entitlement 時回傳
    /// `<user home>/Library/Group Containers/group.com.withouttyping.withouttyping`，
    /// 但該路徑不存在且不可寫）。所以**不能**用「containerURL 是否為 nil」判斷該不該用
    /// App Group——macOS 版請改用 `macOSModelsDirectory`（直接走 Application Support，
    /// 不碰 Group Containers）。
    public static var sharedModelsDirectory: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: identifier)?
            .appendingPathComponent("FluidAudio/Models", isDirectory: true)
    }

    /// macOS 版模型目錄：一律走 `~/Library/Application Support/FluidAudio/Models`，
    /// **完全不用 App Group / Group Containers**（修正：Mac 獨立 App 無
    /// App Group entitlement，Group Containers 路徑不可寫，createDirectory 會被拒）。
    /// iOS 版仍用 `sharedModelsDirectory`（App Group 容器，鍵盤擴充共用）。
    public static var macOSModelsDirectory: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FluidAudio/Models", isDirectory: true)
    }
}

// MARK: - 共用 storage defaults

/// Core 各 storage 型別（PersonalDictionary／DictationHistory／DictationLanguage／
/// DictationShare／DictionaryLearner／PendingRecording／TranslationMode）共用的
/// UserDefaults 取得點。
///
/// 為什麼需要它：iOS 主 App＋鍵盤擴充靠 App Group entitlement
/// 共用 `UserDefaults(suiteName:)`；macOS 獨立 App 沒註冊 App Group 時，行為依 macOS
/// 版本而異——實測（macOS 26）：`UserDefaults(suiteName:)` 仍回傳非 nil
/// 且可讀寫（plist 落在 `~/Library/Preferences/<suite>.plist`，不是 Group Containers），
/// 但**不保證**所有 macOS 版本都如此，也不能依賴「suite 一定可寫」這個假設。
/// 降級鏈：App Group suite 取不到 → 回退 `.standard`，讓 Mac 版（以及任何無 entitlement
/// 環境）的詞庫／歷史／語言選擇正常運作。iOS 行為不變（entitlement 在時 suite 一定取到）。
public enum CoreStorage {
    /// 取得 storage 用的 defaults：優先 App Group suite，取不到回退 standard。
    public static var defaults: UserDefaults {
        UserDefaults(suiteName: WithoutTypingAppGroup.identifier) ?? .standard
    }

    /// 可注入的 defaults resolver，供測試模擬「suite 不可用」
    /// 或「suite 指向不可寫位置」的情況。production 用 `.defaults`；測試注入自訂 resolver。
    nonisolated(unsafe) private static var _resolver: (() -> UserDefaults)?
    public static var resolver: (() -> UserDefaults)? {
        get { _resolver }
        set { _resolver = newValue }
    }
    /// 實際取得 defaults：有注入 resolver 就用它（測試用），否則用 `.defaults`。
    public static var effectiveDefaults: UserDefaults {
        _resolver?() ?? defaults
    }
}

// MARK: - Darwin 通知名稱

/// Darwin 通知名稱常數。
///
/// Darwin 通知本身不帶資料，只負責「叫醒對方去讀 App Group」；
/// 名稱由 App Group identifier 派生，確保主 App 與鍵盤擴充一致。
public enum WithoutTypingDarwinNotification {
    /// 鍵盤 → 主 App：有新指令（start／stop／cancel）要處理。
    public static let commandFromKeyboard = "\(WithoutTypingAppGroup.identifier).command-from-keyboard"

    /// 主 App → 鍵盤：狀態或結果有更新（state／result）。
    public static let updateFromApp = "\(WithoutTypingAppGroup.identifier).update-from-app"

    /// 主 App → 鍵盤：心跳更新（heartbeat）。
    public static let heartbeatFromApp = "\(WithoutTypingAppGroup.identifier).heartbeat-from-app"
}
