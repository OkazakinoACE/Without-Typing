// WithoutTypingCoreTests — 通訊協定 Codable 來回測試（swift-testing；CLT 無 XCTest）
//
// 覆蓋：六種訊息各一次 encode → decode 來回（含外殼 WireMessage 與 payload 型別判別）。

import Foundation
import Testing
@testable import WithoutTypingCore

@Suite("Protocol Codable 來回")
struct ProtocolCodableTests {

    /// 通用 Codable 來回：encode → decode → 相等。
    private func roundTrip<T: Codable & Equatable>(_ value: T) throws -> T {
        let data = try JSONEncoder().encode(value)
        let decoded = try JSONDecoder().decode(T.self, from: data)
        #expect(decoded == value)
        return decoded
    }

    // MARK: - 六種訊息各一次 Codable 來回

    @Test("start 來回")
    func startRoundTrip() async throws {
        let m = StartMessage(requestID: UUID(), language: "zh-Hant", inputType: .text)
        let back = try roundTrip(m)
        #expect(back.inputType == .text)
        #expect(back.language == "zh-Hant")
        #expect(back.requestID == m.requestID)
    }

    @Test("stop 來回")
    func stopRoundTrip() async throws {
        let m = StopMessage(requestID: UUID())
        let back = try roundTrip(m)
        #expect(back.requestID == m.requestID)
    }

    @Test("cancel 來回")
    func cancelRoundTrip() async throws {
        let m = CancelMessage(requestID: UUID())
        let back = try roundTrip(m)
        #expect(back.requestID == m.requestID)
    }

    @Test("state 來回")
    func stateRoundTrip() async throws {
        let m = StateMessage(state: .recording, volume: 0.42, requestID: UUID())
        let back = try roundTrip(m)
        #expect(back.state == .recording)
        #expect(abs(back.volume - 0.42) < 1e-9)
    }

    @Test("heartbeat 來回")
    func heartbeatRoundTrip() async throws {
        let m = HeartbeatMessage()
        let back = try roundTrip(m)
        #expect(abs(back.timestamp.timeIntervalSince1970 - m.timestamp.timeIntervalSince1970) < 1e-6)
    }

    @Test("result 來回（含 rawText 與 error 欄位）")
    func resultRoundTrip() async throws {
        let m = ResultMessage(requestID: UUID(), text: "明天的行程改到下午三點。",
                              rawText: "帮我把明天的行程改到下午三点", error: nil)
        let back = try roundTrip(m)
        #expect(back.text == m.text)
        #expect(back.rawText == m.rawText)
        #expect(back.error == nil)

        let m2 = ResultMessage(requestID: UUID(), text: "原稿", error: .polishFailed)
        let back2 = try roundTrip(m2)
        #expect(back2.error == .polishFailed)
    }

    // MARK: - 外殼（WireMessage）來回＋payload 型別判別

    @Test("六種外殼訊息來回＋payload 判別")
    func wireMessageRoundTripAllSixTypes() async throws {
        let rid = UUID()
        let cases: [WireMessage] = [
            .wrap(StartMessage(requestID: rid, language: "auto", inputType: .email)),
            .wrap(StopMessage(requestID: rid)),
            .wrap(CancelMessage(requestID: rid)),
            .wrap(StateMessage(state: .processing, volume: 0, requestID: rid)),
            .wrap(HeartbeatMessage()),
            .wrap(ResultMessage(requestID: rid, text: "牛奶、雞蛋。", error: .polishFailed)),
        ]
        #expect(cases.count == 6)
        for original in cases {
            let back = try roundTrip(original)
            #expect(back.type == original.type)
            #expect(back.requestID == original.requestID)
            switch (original.payload, back.payload) {
            case (.start(let a), .start(let b)): #expect(a == b)
            case (.stop(let a), .stop(let b)): #expect(a == b)
            case (.cancel(let a), .cancel(let b)): #expect(a == b)
            case (.state(let a), .state(let b)): #expect(a == b)
            case (.heartbeat(let a), .heartbeat(let b)):
                #expect(abs(a.timestamp.timeIntervalSince1970 - b.timestamp.timeIntervalSince1970) < 1e-6)
            case (.result(let a), .result(let b)): #expect(a == b)
            default:
                Issue.record("payload 型別判別錯誤：\(original.type.rawValue)")
            }
        }
    }

    // MARK: - 常數

    @Test("常數：App Group 佔位、Darwin 通知、六種訊息型別")
    func constants() async throws {
                // App Group identifier 有值（預設或 Info.plist 注入）
        #expect(!WithoutTypingAppGroup.identifier.isEmpty)
        #expect(WithoutTypingAppGroup.identifier.hasPrefix("group."))
        #expect(!WithoutTypingDarwinNotification.commandFromKeyboard.isEmpty)
        #expect(!WithoutTypingDarwinNotification.updateFromApp.isEmpty)
        #expect(!WithoutTypingDarwinNotification.heartbeatFromApp.isEmpty)
        #expect(MessageType.allCases.count == 6)
    }
}