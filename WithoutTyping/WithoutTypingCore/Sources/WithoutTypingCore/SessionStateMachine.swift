// WithoutTypingCore — 五態狀態機
//
// 主 App 只有五種狀態；每一輪錄音從「待命」出發、回到「待命」；任何失敗退回「離線」。
// 合法轉移寫成純函數，非法轉移回傳 nil（失敗）。

import Foundation

/// 五種狀態。
public enum SessionState: String, Codable, Sendable, CaseIterable {
    case offline       // 離線：主 App 沒在待命，鍵盤按鍵要走模式 A 重新暖機
    case warmingUp     // 暖機中：模式 A 從鍵盤跳來主 App／模式 B 開子母畫面那一刻
    case standby       // 待命：麥克風開著但丟棄資料，等 start
    case recording     // 錄音中：收到 start，寫入緩衝並串流上傳
    case processing    // 處理中：收到 stop，等辨識＋潤飾結果
}

/// 狀態轉移純函數。合法回傳新狀態，非法回傳 nil。
///
/// 合法轉移表：
/// - offline      → warmingUp          （鍵盤按鍵喚醒主 App，模式 A 暖機）
/// - offline      → recording          （鍵盤錄音鍵＝使用者明確錄音指令，跳過待命暖機是設計內的）
/// - warmingUp    → standby            （暖機完成，開始待命收音）
/// - warmingUp    → offline            （暖機失敗，例如 561145187）
/// - standby      → recording          （收到 start）
/// - standby      → offline            （待命逾時／音訊中斷）
/// - recording    → processing         （收到 stop）
/// - recording    → offline            （錄音失敗：來電中斷、engine 出錯）
/// - processing   → standby            （結果送達，回到待命等下一輪）
/// - processing   → offline            （網路／模型失敗且不可重試）
public enum SessionStateMachine {

    /// 合法轉移表。
    public static let allowedTransitions: [SessionState: Set<SessionState>] = [
        .offline:    [.warmingUp, .recording],
        .warmingUp:  [.standby, .offline],
        .standby:    [.recording, .offline],
        .recording:  [.processing, .offline],
        .processing: [.standby, .offline],
    ]

    /// 純函數：目前狀態 → 目標狀態；合法回傳新狀態，非法回傳 nil。
    public static func transition(from current: SessionState, to target: SessionState) -> SessionState? {
        guard let allowed = allowedTransitions[current], allowed.contains(target) else {
            return nil
        }
        return target
    }

    /// 是否為合法轉移（不改狀態，只問行不行）。
    public static func isAllowed(from current: SessionState, to target: SessionState) -> Bool {
        transition(from: current, to: target) != nil
    }
}