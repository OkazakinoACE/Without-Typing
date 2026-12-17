// WithoutTypingCoreTests — 狀態機測試（swift-testing；CLT 無 XCTest，見 BUILD.md）
//
// 覆蓋：每條合法轉移（10 條）、代表性非法轉移（8 條＋自環 5 條）。

import Testing
@testable import WithoutTypingCore

@Suite("SessionStateMachine 狀態機")
struct SessionStateMachineTests {

    // MARK: - 每條合法轉移（10 條）

    static let legalPairs: [(SessionState, SessionState)] = [
        (.offline, .warmingUp),
        (.offline, .recording),      // 鍵盤錄音鍵＝明確錄音指令，跳過待命暖機是設計內的
        (.warmingUp, .standby),
        (.warmingUp, .offline),
        (.standby, .recording),
        (.standby, .offline),
        (.recording, .processing),
        (.recording, .offline),
        (.processing, .standby),
        (.processing, .offline),
    ]

    @Test("每條合法轉移都成功", arguments: Self.legalPairs)
    func legalTransition(pair: (SessionState, SessionState)) async throws {
        let (from, to) = pair
        #expect(SessionStateMachine.transition(from: from, to: to) == to)
        #expect(SessionStateMachine.isAllowed(from: from, to: to))
    }

    @Test("合法轉移共 10 條")
    func legalCount() async throws {
        #expect(Self.legalPairs.count == 10)
    }

    @Test("完整 happy cycle：離線→暖機→待命→錄音→處理→待命")
    func happyCycle() async throws {
        var state = SessionState.offline
        for target in [SessionState.warmingUp, .standby, .recording, .processing, .standby] {
            let next = SessionStateMachine.transition(from: state, to: target)
            #expect(next == target, "\(state.rawValue) → \(target.rawValue) 應合法")
            state = next ?? state
        }
        #expect(state == .standby)
    }

    // MARK: - 非法轉移（至少兩條；這裡列 8 條代表性非法組合）

    static let illegalPairs: [(SessionState, SessionState)] = [
        (.offline, .standby),        // 不能跳過暖機直接待命
        (.standby, .warmingUp),      // 待命不能回頭暖機（要先回離線）
        (.standby, .processing),     // 待命不能跳過錄音直接處理
        (.recording, .standby),      // 錄音中不能直接回待命（要先處理）
        (.recording, .warmingUp),    // 錄音中不能暖機
        (.processing, .recording),   // 處理中不能回頭錄音
        (.processing, .warmingUp),   // 處理中不能暖機
        (.warmingUp, .recording),    // 暖機中不能直接錄音
    ]

    @Test("每條非法轉移都回傳 nil", arguments: Self.illegalPairs)
    func illegalTransition(pair: (SessionState, SessionState)) async throws {
        let (from, to) = pair
        #expect(SessionStateMachine.transition(from: from, to: to) == nil)
        #expect(!SessionStateMachine.isAllowed(from: from, to: to))
    }

    @Test("非法轉移測試至少兩條")
    func illegalCount() async throws {
        #expect(Self.illegalPairs.count >= 2)
    }

    @Test("自環轉移一律非法")
    func selfTransitionIllegal() async throws {
        for s in SessionState.allCases {
            #expect(SessionStateMachine.transition(from: s, to: s) == nil,
                    "\(s.rawValue) → \(s.rawValue) 應為非法")
        }
    }
}