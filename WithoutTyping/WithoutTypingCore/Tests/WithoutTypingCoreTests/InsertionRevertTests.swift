import Testing
import Foundation
@testable import WithoutTypingCore

@Suite("InsertionRevert 還原計畫（P0-3）")
struct InsertionRevertTests {
    @Test("後綴相符→回傳計畫、deleteCount＝Character 數")
    func suffixMatch() {
        let p = InsertionRevert.plan(context: "今天天氣很好，今天天氣很好", inserted: "今天天氣很好", replacement: "今天天气很好")
        #expect(p != nil)
        #expect(p?.deleteCount == 6)
        #expect(p?.insertText == "今天天气很好")
    }

    @Test("後綴不相符→nil")
    func suffixMismatch() {
        #expect(InsertionRevert.plan(context: "今天天氣", inserted: "明天", replacement: "X") == nil)
    }

    @Test("context 為 nil 或空字串→nil")
    func nilOrEmpty() {
        #expect(InsertionRevert.plan(context: nil, inserted: "abc", replacement: "X") == nil)
        #expect(InsertionRevert.plan(context: "", inserted: "abc", replacement: "X") == nil)
    }

    @Test("inserted 為空字串→nil（無從刪除）")
    func emptyInserted() {
        #expect(InsertionRevert.plan(context: "abc", inserted: "", replacement: "X") == nil)
    }

    @Test("含 emoji：👨‍👩‍👧 算一個 Character")
    func emojiCountsAsOne() {
        let family = "👨‍👩‍👧"
        let p = InsertionRevert.plan(context: "你好" + family, inserted: family, replacement: "家人")
        #expect(p?.deleteCount == 1)   // 不是 8（UTF-16 長度）
    }

    @Test("含換行：後綴比對照樣成立")
    func newlineSuffix() {
        let p = InsertionRevert.plan(context: "第一行\n第二行", inserted: "\n第二行", replacement: "\n第2行")
        #expect(p?.deleteCount == 4)
    }

    @Test("inserted 比 context 長→nil（不可能為後綴）")
    func insertedLongerThanContext() {
        #expect(InsertionRevert.plan(context: "短", inserted: "長很多的一句", replacement: "X") == nil)
    }
}