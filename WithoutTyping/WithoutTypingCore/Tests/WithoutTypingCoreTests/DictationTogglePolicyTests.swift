// DictationTogglePolicyTests.swift — 快捷鍵切換模式判定測試（0.1.3 任務 4）
//
// 對應任務 4 的四個單元測試：
//   ①單按右⌘→開始、再單按→停止（toggle 放開事件判定＋狀態機合法性）
//   ②右⌘按住期間打其他鍵（⌘C）＝dirty tap → 不觸發
//   ③左⌘不觸發（ keyCode 精確比對：右⌘ spec 只認 54、不認 55）
//   ④錄音中 Esc 取消、其他鍵放行、非本 App 放行
//
// 這些純函式是 HotkeyManager／DictationController 接線時實際呼叫的判定核心
// （見 DictationTogglePolicy.swift 註解）；App 層引擎端對端（真實按鍵）
// 仍需真人驗證，如實標記。

import Foundation
import Testing
@testable import WithoutTypingCore

@Suite("DictationTogglePolicy 切換模式判定")
struct DictationTogglePolicyTests {

    // 右⌘（kVK_RightCommand＝54）／左⌘（kVK_Command＝55）的 keyCode。
    private let rightCmd: UInt32 = 54
    private let leftCmd: UInt32 = 55
    private let debounce: TimeInterval = 0.1

    // MARK: - ①單按右⌘→開始、再單按→停止

    @Test("① toggle：單按一次＝fire，第二次單按再 fire（開→關交替由 App 端狀態機執行）")
    func singleTapToggles() async throws {
        let t0 = Date(timeIntervalSince1970: 1_000)
        // 第一次單按（右⌘ keyCode 精確比對通過、非 dirty、距上次觸發很遠）。
        let first = DictationTogglePolicy.evaluateRelease(
            dirty: false, now: t0, lastToggleDate: .distantPast, debounce: debounce)
        #expect(first == .fire)

        // App 端記錄 lastToggleDate = t0，狀態機 standby→recording（開始）。
        let second = DictationTogglePolicy.evaluateRelease(
            dirty: false, now: t0.addingTimeInterval(0.5), lastToggleDate: t0, debounce: debounce)
        #expect(second == .fire)  // 再單按→停止
    }

    @Test("① 配套：toggle 狀態機走合法轉移（standby→recording→processing）")
    func toggleStateTransitions() async throws {
        // 開始：standby → recording（合法）。
        #expect(SessionStateMachine.transition(from: .standby, to: .recording) == .recording)
        // 停止：recording → processing（合法，之後辨識完成→standby）。
        #expect(SessionStateMachine.transition(from: .recording, to: .processing) == .processing)
    }

    @Test("① 配套：debounce 視窗內的第二個放開事件被忽略（鍵彈跳不雙觸發）")
    func debounceIgnoresBounce() async throws {
        let t0 = Date(timeIntervalSince1970: 2_000)
        // 第一次 fire 後 50ms 又來一個放開（彈跳）：忽略。
        let bounce = DictationTogglePolicy.evaluateRelease(
            dirty: false, now: t0.addingTimeInterval(0.05), lastToggleDate: t0, debounce: debounce)
        #expect(bounce == .ignore)
        // 100ms 後（>= debounce）：可觸發。
        let ok = DictationTogglePolicy.evaluateRelease(
            dirty: false, now: t0.addingTimeInterval(0.1), lastToggleDate: t0, debounce: debounce)
        #expect(ok == .fire)
    }

    // MARK: - ②右⌘＋C 不觸發（dirty tap）

    @Test("② dirty tap：按住右⌘期間打了其他鍵（⌘C）→ 放開不觸發")
    func dirtyTapDoesNotFire() async throws {
        let t0 = Date(timeIntervalSince1970: 3_000)
        let decision = DictationTogglePolicy.evaluateRelease(
            dirty: true, now: t0, lastToggleDate: .distantPast, debounce: debounce)
        #expect(decision == .ignore)
    }

    @Test("② dirty tap 的按鍵比對本身仍成立（是右⌘的鍵、但被 dirty 擋下）")
    func dirtyTapStillMatchesKeyCode() async throws {
        // 確認 dirty 不是 keyCode 層攔掉——比對通過、decision 層才擋。
        #expect(DictationTogglePolicy.matches(eventKeyCode: rightCmd, specKeyCode: rightCmd))
        let t0 = Date(timeIntervalSince1970: 3_100)
        #expect(DictationTogglePolicy.evaluateRelease(
            dirty: true, now: t0, lastToggleDate: .distantPast, debounce: debounce) == .ignore)
    }

    // MARK: - ③左⌘不觸發

    @Test("③ 右⌘ spec 只認 keyCode 54：左⌘（55）比對失敗、不觸發")
    func leftCommandDoesNotMatchRightSpec() async throws {
        #expect(!DictationTogglePolicy.matches(eventKeyCode: leftCmd, specKeyCode: rightCmd))
        #expect(DictationTogglePolicy.matches(eventKeyCode: rightCmd, specKeyCode: rightCmd))
    }

    @Test("③ 左右反向：左⌘ spec 也只認 55（左右隔離雙向成立）")
    func leftSpecRejectsRightKey() async throws {
        #expect(!DictationTogglePolicy.matches(eventKeyCode: rightCmd, specKeyCode: leftCmd))
        #expect(DictationTogglePolicy.matches(eventKeyCode: leftCmd, specKeyCode: leftCmd))
    }

    // MARK: - ④錄音中 Esc 取消

    @Test("④ 錄音中（本 App 前景）按 Esc → 攔截取消")
    func escapeInterceptedWhileRecording() async throws {
        #expect(DictationTogglePolicy.shouldInterceptEscape(
            isFrontmostApp: true, isRecording: true))
    }

    @Test("④ 非錄音狀態 Esc 放行（不干擾一般輸入）")
    func escapePassesWhenNotRecording() async throws {
        #expect(!DictationTogglePolicy.shouldInterceptEscape(
            isFrontmostApp: true, isRecording: false))
    }

    @Test("④ 非本 App 前景時 Esc 放行（目標 App 的 Esc 不歸我們管）")
    func escapePassesWhenNotFrontmost() async throws {
        #expect(!DictationTogglePolicy.shouldInterceptEscape(
            isFrontmostApp: false, isRecording: true))
    }

    // MARK: - 預設值（0.1.3：toggle）

    @Test("預設觸發模式＝toggle；空字串／未知值解析回 nil 讓呼叫端套預設")
    func defaultTriggerModeIsToggle() async throws {
        #expect(DictationTogglePolicy.defaultTriggerMode == .toggle)
        #expect(DictationTogglePolicy.defaultTriggerModeRaw == "toggle")
        #expect(HotkeyTriggerModePolicy.parse(raw: nil) == nil)
        #expect(HotkeyTriggerModePolicy.parse(raw: "") == nil)
        #expect(HotkeyTriggerModePolicy.parse(raw: "unknown") == nil)
        #expect(HotkeyTriggerModePolicy.parse(raw: "hold") == .hold)
        #expect(HotkeyTriggerModePolicy.parse(raw: "toggle") == .toggle)
    }
}