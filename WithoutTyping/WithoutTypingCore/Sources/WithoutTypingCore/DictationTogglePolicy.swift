// DictationTogglePolicy.swift — 快捷鍵切換模式判定純函式（0.1.3 任務 4）
//
// 從 HotkeyManager 的 toggle／dirty-tap／Esc 取消邏輯抽出可測核心，
// App 層（HotkeyManager.handleDictationFlagsChanged、DictationController）
// 接線時呼叫這些純函式，測試直接在 WithoutTypingCoreTests 覆蓋四種情況：
//   ①單按右⌘→開始、再單按→停止（toggle 狀態機）
//   ②右⌘按住期間打了其他鍵（⌘C）＝dirty tap，不觸發
//   ③左⌘不觸發（keyCode 精確比對）
//   ④錄音中 Esc 取消、其他鍵放行
//
// ⚠️ 這幾個函式是「判定」不是「執行」：App 層仍自己維護狀態，
// 呼叫端負責把 decision 對應到實際動作（開始／停止／取消／忽略）。

import Foundation

/// 快捷鍵觸發模式（與 App 層 HotkeyManager 的 triggerMode 同名同義；
/// Core 不 import AppKit，所以獨立定義，兩邊 rawValue 一致："hold"/"toggle"）。
public enum HotkeyTriggerModePolicy: String, Codable, Sendable, CaseIterable {
    /// 按住開始、放開結束（push-to-talk）。
    case hold
    /// 按一次開始、再按一次停止（0.1.3 起為預設）。
    case toggle

    /// 從持久化字串解析；空字串／未知值回傳 nil，由呼叫端套預設值。
    public static func parse(raw: String?) -> HotkeyTriggerModePolicy? {
        guard let raw, !raw.isEmpty else { return nil }
        return HotkeyTriggerModePolicy(rawValue: raw)
    }
}

/// toggle 模式下的放開事件判定。
///
/// - dirty（按住快捷鍵期間打過其他鍵，例如 ⌘C）：不觸發，回傳 .ignore
///   （App 端對應：快捷鍵誤觸、這輪不算數）。
/// - 距上次觸發不足 debounce 視窗（鍵彈跳、或 Carbon 自動repeat）：忽略。
/// - 否則觸發一次開／關交替，並更新 lastToggle（呼叫端存回）。
public enum ToggleDecision: Equatable, Sendable {
    /// 忽略（dirty tap 或 debounce 視窗內）。
    case ignore
    /// 觸發（toggle 開／關各一次）。
    case fire
}

public enum DictationTogglePolicy {
    /// 0.1.3 起預設觸發模式＝toggle（使用者未設定時）。
    public static let defaultTriggerMode: HotkeyTriggerModePolicy = .toggle

    /// 0.1.3：預設觸發模式＝toggle（供 App 層 init 與「還原預設」按鈕使用）。
    public static let defaultTriggerModeRaw: String = HotkeyTriggerModePolicy.toggle.rawValue

    /// 修飾鍵快捷鍵的 keyCode 精確比對（左右隔離：右⌘=54、左⌘=55 是
    /// 不同 keyCode，比對不到就不觸發——這是 0.1.2 左右隔離的基礎）。
    ///
    /// App 端呼叫時把 NSEvent.keyCode（UInt16）轉成 UInt32 傳入。
    public static func matches(eventKeyCode: UInt32, specKeyCode: UInt32) -> Bool {
        eventKeyCode == specKeyCode
    }

    /// toggle 模式放開事件判定（見型別註解）。
    ///
    /// - Parameters:
    ///   - dirty: 本次按住期間是否打過其他鍵（modifierDirty）。
    ///   - now: 目前時間。
    ///   - lastToggleDate: 上次觸發時間（never 用 Date.distantPast）。
    ///   - debounce: 最小間隔（HotkeyManager.toggleDebounceWindow＝0.1s）。
    ///   - now >= lastToggleDate + debounce 才算可觸發；觸發回傳的
    ///     ToggleDecision.fire 由呼叫端把 lastToggleDate 更新為 now。
    public static func evaluateRelease(
        dirty: Bool,
        now: Date,
        lastToggleDate: Date,
        debounce: TimeInterval
    ) -> ToggleDecision {
        if dirty { return .ignore }
        guard now.timeIntervalSince(lastToggleDate) >= debounce else { return .ignore }
        return .fire
    }

    /// 全域 Esc 攔截判定：只在「目前 App 是 Without Typing 且正在錄音」時
    /// 攔截 Esc（取消本輪，不辨識不貼上）；其他狀態、其他 App 一律放行，
    /// 不干擾使用者一般輸入。
    ///
    /// App 端呼叫：NSEvent.addGlobalMonitorForEvents(.keyDown) 只能「看」
    /// 不能「吃」事件，所以 Without Typing 自己的 Esc 由全域監聽偵測（目標
    /// App 的 Esc 不歸我們管）；App 當前的 local monitor 也走同一判定。
    public static func shouldInterceptEscape(isFrontmostApp: Bool, isRecording: Bool) -> Bool {
        isFrontmostApp && isRecording
    }
}