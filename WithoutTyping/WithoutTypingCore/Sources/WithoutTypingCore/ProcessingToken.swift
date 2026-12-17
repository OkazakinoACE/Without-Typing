import Foundation

/// 處理世代記號（P0-2）：辨識／潤飾是非同步的，使用者可能在處理中按取消、
/// 或又開始新的一段。用 UUID 當世代記號：開始處理時設新值，工作回來時
/// 只有「記號還是自己」的結果才被接受，否則丟棄（不插字、不寫歷史）。
public struct ProcessingToken: Equatable, Sendable {
    public let id: UUID
    public init(id: UUID = UUID()) { self.id = id }

    /// 這個結果還算不算「最新世代」。token 已被清掉（取消）或換了新世代
    /// （重新開始）時回傳 false。current 是「可選的當前記號」（nil＝已取消）。
    public static func isCurrent(_ candidate: UUID?, current: UUID?) -> Bool {
        guard let candidate, let current else { return false }
        return candidate == current
    }
}

/// 便利包裝：把「當前世代」包成可變狀態機，方便測試與鍵盤端共用同一邏輯。
/// 主執行緒使用（鍵盤 UI）；不標 Sendable（Swift 6 不允許可變 stored property
/// 的 Sendable class）。
public final class ProcessingGate {
    private var current: UUID?

    public init() {}

    /// 開始新處理：回傳新的世代記號（舊的自動失效）。
    public func begin() -> UUID {
        let id = UUID()
        current = id
        return id
    }

    /// 取消：清掉記號，所有在途的舊結果都會被丟棄。
    public func cancel() {
        current = nil
    }

    /// 這個記號還是當前世代嗎？（取消後或換世代後回傳 false）
    public func isCurrent(_ id: UUID) -> Bool {
        return current == id
    }
}