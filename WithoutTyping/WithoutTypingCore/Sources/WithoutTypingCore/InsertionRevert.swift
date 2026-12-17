import Foundation

/// 還原計畫（P0-3）：把剛插入的字換成另一版（原稿 ⇄ 潤飾）。
public struct RevertPlan: Equatable, Sendable {
    public let deleteCount: Int      // 要連按 deleteBackward 幾次
    public let insertText: String
    public init(deleteCount: Int, insertText: String) {
        self.deleteCount = deleteCount
        self.insertText = insertText
    }
}

/// 還原成原稿（P0-3）的純邏輯：只有「游標前的文字恰好以剛插入的字結尾」時
/// 才能安全地連按 deleteBackward 再插入替代文字。游標已移動或文字已被改
/// （後綴不符）就回傳 nil，呼叫端要放棄還原並提示使用者。
public enum InsertionRevert {
    /// context 是 documentContextBeforeInput；inserted 是剛插入的字；
    /// replacement 是要換成的字。
    public static func plan(context: String?, inserted: String, replacement: String) -> RevertPlan? {
        guard let context, !context.isEmpty else { return nil }
        guard !inserted.isEmpty else { return nil }
        guard context.hasSuffix(inserted) else { return nil }
        return RevertPlan(deleteCount: inserted.count, insertText: replacement)
    }
}