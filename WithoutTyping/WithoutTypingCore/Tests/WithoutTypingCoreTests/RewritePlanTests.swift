// RewritePlanTests.swift — P2-1 修正：改寫套用計畫（rewriteApply）純函式測試
// 涵蓋五個情境：有選取、尾端空白、尾端換行、改寫失敗、文字已變動。
import Testing
@testable import WithoutTypingCore

@Suite("P2-1 修正：rewriteApply（該刪幾個字、要插什麼、要不要套用）")
struct RewritePlanTests {
    private func ok(_ text: String) -> PolishResult {
        PolishResult(layer: .main, text: text, elapsed: 0.1, attempts: 1)
    }
    private func failed(_ text: String) -> PolishResult {
        PolishResult(layer: .fallbackS2T, text: text, elapsed: 0, attempts: 0)
    }

    @Test("無選取、無尾端空白：删目標字數、插改寫結果")
    func plainSentence() {
        let plan = PolishService.rewriteApply(
            target: "明天要下雨。",
            currentSelection: nil,
            result: ok("明天會下雨。"),
            hasSelection: false,
            contextBefore: "今天天氣很好。明天要下雨。",
            contextAfter: "",
            snapshotBefore: "今天天氣很好。明天要下雨。",
            snapshotAfter: "")
        #expect(plan == .deleteThenInsert(count: 6, insert: "明天會下雨。"))
    }

    @Test("有選取：insertText 直接取代、零次 deleteBackward")
    func selectionReplaces() {
        let plan = PolishService.rewriteApply(
            target: "選取的字",
            currentSelection: "選取的字",
            result: ok("改寫後"),
            hasSelection: true,
            contextBefore: "前面文字",
            contextAfter: "後面文字",
            snapshotBefore: "前面文字",
            snapshotAfter: "後面文字")
        #expect(plan == .replaceSelection(insert: "改寫後"))
    }

    @Test("有選取但 selectedText 已變：不套用（避免取代錯東西）")
    func selectionChanged() {
        let plan = PolishService.rewriteApply(
            target: "選取的字",
            currentSelection: "别的选取",
            result: ok("改寫後"),
            hasSelection: true,
            contextBefore: "前面文字",
            contextAfter: "",
            snapshotBefore: "前面文字",
            snapshotAfter: "")
        #expect(plan == .none)
    }

    @Test("尾端空白：刪除範圍含空白、插入時保留")
    func trailingWhitespace() {
        // 舊 bug：目標 trim 成 "Hello world"（11 字）卻删 11 下，
        // "Hello world " 會剩下 "H"。新版删 12（含空白）、插回時保留。
        let plan = PolishService.rewriteApply(
            target: "Hello world",
            currentSelection: nil,
            result: ok("Hi there"),
            hasSelection: false,
            contextBefore: "Hello world ",
            contextAfter: "",
            snapshotBefore: "Hello world ",
            snapshotAfter: "")
        #expect(plan == .deleteThenInsert(count: 12, insert: "Hi there "))
    }

    @Test("尾端換行：刪除範圍含換行、插入時保留")
    func trailingNewline() {
        let plan = PolishService.rewriteApply(
            target: "明天要下雨。",
            currentSelection: nil,
            result: ok("明天會下雨。"),
            hasSelection: false,
            contextBefore: "明天要下雨。\n",
            contextAfter: "",
            snapshotBefore: "明天要下雨。\n",
            snapshotAfter: "")
        #expect(plan == .deleteThenInsert(count: 7, insert: "明天會下雨。\n"))
    }

    @Test("改寫失敗（layer != .main）：原文完全不動")
    func rewriteFailureKeepsOriginal() {
        let plan = PolishService.rewriteApply(
            target: "任何文字",
            currentSelection: nil,
            result: failed("任何文字"),
            hasSelection: false,
            contextBefore: "任何文字",
            contextAfter: "",
            snapshotBefore: "任何文字",
            snapshotAfter: "")
        #expect(plan == .none)
    }

    @Test("文字已變動（游標前與快照不符）：不套用")
    func contextChangedBefore() {
        let plan = PolishService.rewriteApply(
            target: "明天要下雨。",
            currentSelection: nil,
            result: ok("改寫"),
            hasSelection: false,
            contextBefore: "今天天氣很好。明天要下雨了。",
            contextAfter: "",
            snapshotBefore: "今天天氣很好。明天要下雨。",
            snapshotAfter: "")
        #expect(plan == .none)
    }

    @Test("文字已變動（游標後與快照不符）：不套用")
    func contextChangedAfter() {
        let plan = PolishService.rewriteApply(
            target: "明天要下雨。",
            currentSelection: nil,
            result: ok("改寫"),
            hasSelection: false,
            contextBefore: "明天要下雨。",
            contextAfter: "刚變多的字",
            snapshotBefore: "明天要下雨。",
            snapshotAfter: "")
        #expect(plan == .none)
    }

    @Test("目標已不在游標前文字結尾（結尾比對不符）：不套用")
    func targetNotSuffix() {
        // 快照檢查通過但結尾比對不符（測試isolates結尾安全網）→ .none
        let plan = PolishService.rewriteApply(
            target: "明天要下雨。",
            currentSelection: nil,
            result: ok("改寫"),
            hasSelection: false,
            contextBefore: "完全不同的文字",
            contextAfter: "",
            snapshotBefore: "完全不同的文字",
            snapshotAfter: "")
        #expect(plan == .none)
    }

    @Test("多餘尾端空白（目標本身含句號＋多個空白）：全部纳入刪除範圍")
    func multipleTrailingWhitespace() {
        let plan = PolishService.rewriteApply(
            target: "好。",
            currentSelection: nil,
            result: ok("好的。"),
            hasSelection: false,
            contextBefore: "好。  ",
            contextAfter: "",
            snapshotBefore: "好。  ",
            snapshotAfter: "")
        #expect(plan == .deleteThenInsert(count: 4, insert: "好的。  "))
    }
}