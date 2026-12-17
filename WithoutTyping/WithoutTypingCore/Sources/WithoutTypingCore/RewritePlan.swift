// RewritePlan.swift — P2-1 修正（2026-12-14 修正）：
// 把「該刪幾個字、要插什麼、要不要套用」抽成純函式，鍵盤端只負責執行
// 計畫、不再自己算刪除範圍。舊版鍵盤自算刪除範圍有兩個致命 bug
// （有選取時 deleteBackward 第一下刪掉整個選取、尾端空白時按 trim 後
// 長度刪會留下殘字），全部收斂到這裡＋RewritePlanTests 守著。
import Foundation

/// 改寫套用計畫（純資料、可測試）。
public enum RewriteApplyPlan: Equatable, Sendable {
    /// 不套用：原文完全不動（改寫失敗、或目標在等待期間已變動）
    case none
    /// 有選取：insertText 直接取代選取，**零次 deleteBackward**
    /// （有選取時 documentContextBeforeInput 是「選取起點之前」的文字、
    /// 不含選取內容；deleteBackward 第一下會刪掉整個選取，之後的
    /// count-1 下會誤刪前面的字——修正原因 1）
    case replaceSelection(insert: String)
    /// 無選取：先删掉游標前 count 個字元（含尾端空白／換行），再插入；
    /// 尾端空白／換行保留在 insert 末尾（修正原因 2：舊版用 trim 後
    /// 長度刪會刪錯、留下殘字）
    case deleteThenInsert(count: Int, insert: String)
}

public extension PolishService {
    /// 計算改寫套用計畫（純函式：無 UI、無模型、無 Async）。
    ///
    /// 判定順序（任何一步不過 → .none，原文完全不動、只顯示提示）：
    /// 1. result.layer != .main（模型不可用／守門攔下／空指令降級）→ .none
    ///    （修正原因 3：舊版失敗時仍會删掉並插入整理過的文字）
    /// 2. 游標前／後文字與錄音開始時的快照不符（等待期間文字已變動）→ .none
    /// 3. 有選取：selectedText 必須仍等於原目標，否則 .none；
    ///    仍相等 → .replaceSelection（insertText 取代選取、零刪除）
    /// 4. 無選取：目標必須仍是游標前文字的結尾（允許尾端空白／換行）；
    ///    刪除範圍＝目標＋尾端空白／換行，插入＝改寫結果＋尾端空白（保留）
    ///
    /// 已知_edge：句首分隔符與句子之間若有空白（lastSentence 會 trim 掉），
    /// 該空白不在刪除範圍內——無害殘留、不會誤刪使用者的字。
    static func rewriteApply(
        target: String,
        currentSelection: String?,
        result: PolishResult,
        hasSelection: Bool,
        contextBefore: String,
        contextAfter: String,
        snapshotBefore: String,
        snapshotAfter: String
    ) -> RewriteApplyPlan {
        // 1. 改寫失敗 → 原文完全不動（只有 layer == .main 才套用）
        guard result.layer == .main else { return .none }
        // 2. 目標文字在等待期間已變動 → 不套用（避免改錯位置）
        guard contextBefore == snapshotBefore,
              contextAfter == snapshotAfter else { return .none }
        // 3. 有選取：selectedText 仍等於原目標才套用；零次刪除
        if hasSelection {
            guard currentSelection == target else { return .none }
            return .replaceSelection(insert: result.text)
        }
        // 4. 無選取：用「實際游標前文字」算刪除範圍（含尾端空白／換行）
        let ctx = Array(contextBefore)
        let tgt = Array(target)
        guard !tgt.isEmpty, ctx.count >= tgt.count else { return .none }
        // 去掉尾端空白後與目標比對結尾（目標是 trim 過的句子）
        var end = ctx.count
        while end > 0 && ctx[end - 1].isWhitespace { end -= 1 }
        let coreCount = end
        guard coreCount >= tgt.count else { return .none }
        guard String(ctx[coreCount - tgt.count..<coreCount]) == String(tgt) else { return .none }
        // 刪除範圍＝目標＋尾端空白／換行（修正原因 2）
        let deleteCount = ctx.count - coreCount + tgt.count
        let trailing = String(ctx[coreCount...])
        return .deleteThenInsert(count: deleteCount, insert: result.text + trailing)
    }
}