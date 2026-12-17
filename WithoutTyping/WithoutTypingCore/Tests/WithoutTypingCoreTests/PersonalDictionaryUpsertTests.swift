import Testing
import Foundation
@testable import WithoutTypingCore

@Suite("PersonalDictionary.upsert（P0-4）")
struct PersonalDictionaryUpsertTests {
    @Test("新增：空清單加入一筆")
    func add() {
        let list = PersonalDictionary.upsert(DictionaryEntry(wrong: "still be", right: "stupid"), in: [])
        #expect(list.count == 1)
        #expect(list.first?.wrong == "still be")
        #expect(list.first?.right == "stupid")
    }

    @Test("覆蓋同名：大小寫不同也算同名")
    func overwriteCaseInsensitive() {
        let base = [DictionaryEntry(wrong: "Still Be", right: "old")]
        let list = PersonalDictionary.upsert(DictionaryEntry(wrong: "still be", right: "stupid"), in: base)
        #expect(list.count == 1)
        #expect(list.first?.right == "stupid")
    }

    @Test("前後空白被 trim")
    func trimsWhitespace() {
        let list = PersonalDictionary.upsert(
            DictionaryEntry(wrong: "  still be  ", right: " stupid "), in: [])
        #expect(list.first?.wrong == "still be")
        #expect(list.first?.right == "stupid")
    }

    @Test("空字串被拒：错字或正確寫法trim後為空→清單不變")
    func rejectsEmpty() {
        let base = [DictionaryEntry(wrong: "a", right: "b")]
        #expect(PersonalDictionary.upsert(DictionaryEntry(wrong: "   ", right: "b"), in: base).count == 1)
        #expect(PersonalDictionary.upsert(DictionaryEntry(wrong: "a", right: "  "), in: base).count == 1)
        #expect(PersonalDictionary.upsert(DictionaryEntry(wrong: "", right: ""), in: base).count == 1)
    }

    @Test("不同名：兩筆并存")
    func keepsDifferent() {
        let base = [DictionaryEntry(wrong: "a", right: "b")]
        let list = PersonalDictionary.upsert(DictionaryEntry(wrong: "c", right: "d"), in: base)
        #expect(list.count == 2)
    }
}