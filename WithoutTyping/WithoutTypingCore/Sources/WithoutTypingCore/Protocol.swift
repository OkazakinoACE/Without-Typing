// WithoutTypingCore — 通訊協定型別
//
// 六種訊息：start／stop／cancel（鍵盤 → 主 App）、state／heartbeat／result（主 App → 鍵盤）。
// 每筆訊息都帶 requestID，避免讀到上一輪的舊資料；全部 Codable，寫入 App Group 共用區。

import Foundation

// MARK: - 輔助型別

/// 輸入框類型（start 訊息帶，供主 App 決定插入策略）。
public enum TextInputType: String, Codable, Sendable, CaseIterable {
    case text
    case number
    case password
    case email
    case url
    case unknown
}

/// 結果錯誤代碼（result 訊息帶；對照 SPEC 第 6 節錯誤表）。
public enum ResultError: String, Codable, Sendable {
    case networkFailed
    case modelTimeout
    case polishFailed          // 潤飾失敗：插入原始辨識文字
    case requestIDMismatch
    case unknown
}

// MARK: - 六種訊息本體

/// start：鍵盤 → 主 App。新的請求 ID、語言、輸入框類型。
public struct StartMessage: Codable, Sendable, Equatable {
    public let requestID: UUID
    public let language: String          // BCP-47，例如 "zh-Hant"；"auto" 自動偵測
    public let inputType: TextInputType
    public let sentAt: Date

    public init(requestID: UUID, language: String, inputType: TextInputType, sentAt: Date = Date()) {
        self.requestID = requestID
        self.language = language
        self.inputType = inputType
        self.sentAt = sentAt
    }
}

/// stop：鍵盤 → 主 App。請求 ID。
public struct StopMessage: Codable, Sendable, Equatable {
    public let requestID: UUID
    public let sentAt: Date

    public init(requestID: UUID, sentAt: Date = Date()) {
        self.requestID = requestID
        self.sentAt = sentAt
    }
}

/// cancel：鍵盤 → 主 App。請求 ID。
public struct CancelMessage: Codable, Sendable, Equatable {
    public let requestID: UUID
    public let sentAt: Date

    public init(requestID: UUID, sentAt: Date = Date()) {
        self.requestID = requestID
        self.sentAt = sentAt
    }
}

/// state：主 App → 鍵盤。目前狀態、音量（畫波形用）。
public struct StateMessage: Codable, Sendable, Equatable {
    public let state: SessionState
    public let volume: Double            // 0.0...1.0，波形用；非錄音狀態為 0
    public let requestID: UUID?          // 目前這輪的請求 ID（待命時可為 nil）
    public let sentAt: Date

    public init(state: SessionState, volume: Double, requestID: UUID?, sentAt: Date = Date()) {
        self.state = state
        self.volume = volume
        self.requestID = requestID
        self.sentAt = sentAt
    }
}

/// heartbeat：主 App → 鍵盤。時間戳，每秒更新（只寫 App Group，不發 Darwin 通知）。
public struct HeartbeatMessage: Codable, Sendable, Equatable {
    public let timestamp: Date

    public init(timestamp: Date = Date()) {
        self.timestamp = timestamp
    }
}

/// result：主 App → 鍵盤。請求 ID、最終文字（App Group 檔案＋Darwin 通知）。
public struct ResultMessage: Codable, Sendable, Equatable {
    public let requestID: UUID
    public let text: String              // 最終插入文字（潤飾失敗時為原始辨識文字）
    public let rawText: String?          // 原始辨識文字（歷史頁對照用）
    public let error: ResultError?       // 非 nil 代表這輪有問題
    public let sentAt: Date

    public init(requestID: UUID, text: String, rawText: String? = nil,
                error: ResultError? = nil, sentAt: Date = Date()) {
        self.requestID = requestID
        self.text = text
        self.rawText = rawText
        self.error = error
        self.sentAt = sentAt
    }
}

// MARK: - 訊息外殼（寫進 App Group 的統一封裝）

/// 訊息型別判別。
public enum MessageType: String, Codable, Sendable, CaseIterable {
    case start
    case stop
    case cancel
    case state
    case heartbeat
    case result
}

/// 六種 payload 的封箱（外殼的 payload 欄位）。
public enum MessagePayload: Codable, Sendable, Equatable {
    case start(StartMessage)
    case stop(StopMessage)
    case cancel(CancelMessage)
    case state(StateMessage)
    case heartbeat(HeartbeatMessage)
    case result(ResultMessage)

    enum CodingKeys: String, CodingKey {
        case start, stop, cancel, state, heartbeat, result
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let v = try? c.decode(StartMessage.self, forKey: .start) { self = .start(v); return }
        if let v = try? c.decode(StopMessage.self, forKey: .stop) { self = .stop(v); return }
        if let v = try? c.decode(CancelMessage.self, forKey: .cancel) { self = .cancel(v); return }
        if let v = try? c.decode(StateMessage.self, forKey: .state) { self = .state(v); return }
        if let v = try? c.decode(HeartbeatMessage.self, forKey: .heartbeat) { self = .heartbeat(v); return }
        if let v = try? c.decode(ResultMessage.self, forKey: .result) { self = .result(v); return }
        throw DecodingError.dataCorruptedError(
            forKey: .start, in: c, debugDescription: "無法判別 MessagePayload 的型別")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .start(let v): try c.encode(v, forKey: .start)
        case .stop(let v): try c.encode(v, forKey: .stop)
        case .cancel(let v): try c.encode(v, forKey: .cancel)
        case .state(let v): try c.encode(v, forKey: .state)
        case .heartbeat(let v): try c.encode(v, forKey: .heartbeat)
        case .result(let v): try c.encode(v, forKey: .result)
        }
    }
}

/// 寫入 App Group 的统一封裝：type 判別＋requestID 快速索引＋payload。
/// 對方讀到後依 type 解出對應 payload；requestID 對不上目前輪次就丟棄。
public struct WireMessage: Codable, Sendable, Equatable {
    public let type: MessageType
    public let requestID: UUID?
    public let payload: MessagePayload

    public init(type: MessageType, requestID: UUID?, payload: MessagePayload) {
        self.type = type
        self.requestID = requestID
        self.payload = payload
    }

    /// 從六種訊息直接包成外殼（自動填 type 與 requestID）。
    public static func wrap(_ m: StartMessage) -> WireMessage {
        .init(type: .start, requestID: m.requestID, payload: .start(m))
    }
    public static func wrap(_ m: StopMessage) -> WireMessage {
        .init(type: .stop, requestID: m.requestID, payload: .stop(m))
    }
    public static func wrap(_ m: CancelMessage) -> WireMessage {
        .init(type: .cancel, requestID: m.requestID, payload: .cancel(m))
    }
    public static func wrap(_ m: StateMessage) -> WireMessage {
        .init(type: .state, requestID: m.requestID, payload: .state(m))
    }
    public static func wrap(_ m: HeartbeatMessage) -> WireMessage {
        .init(type: .heartbeat, requestID: nil, payload: .heartbeat(m))
    }
    public static func wrap(_ m: ResultMessage) -> WireMessage {
        .init(type: .result, requestID: m.requestID, payload: .result(m))
    }
}