// PolishServiceTests.swift — PolishService 純邏輯單元測試（不用 AFM）
import XCTest
@testable import WithoutTypingCore

final class PolishServiceTests: XCTestCase {
func testClauseCountKnownSentences() {
XCTAssertEqual(PolishService.clauseCount("嗯,我觉得这个方案应该是可行了,可是可是我们要先确认一下预算够不够。"), 3)
XCTAssertEqual(PolishService.clauseCount("帮我记一下,牛奶,鸡蛋,还有那个卫生纸快用完了,要去买。"), 5)
XCTAssertEqual(PolishService.clauseCount("帮我把明天的行程改到下午三点"), 1)
XCTAssertEqual(PolishService.clauseCount("这件事情我觉得不太可行,先放着好了"), 2)
XCTAssertEqual(PolishService.clauseCount("那个,我明天下午两点要跟客户开会,你帮我把那个会议室先定下来好不好?"), 3)
}

func testClauseListContents() {
XCTAssertEqual(PolishService.clauseList("牛奶,雞蛋。買"), ["牛奶", "雞蛋", "買"])
}

func testIntegrityCheck() {
XCTAssertTrue(PolishService.integrityCheck("甲,乙,丙。", "甲、乙、丙。").passed)
XCTAssertFalse(PolishService.integrityCheck("甲,乙,丙。", "甲、丙。").passed)
}

func testFallbackS2TCharCountIdentity() {
let input = "这件事情我觉得不太可行,先放着好了"
let out = PolishService.fallbackS2TProcess(input)
XCTAssertEqual(out.count, 17)
XCTAssertEqual(out, "這件事情我覺得不太可行，先放著好了")
}

func testFallbackS2TPunctuationAndNumbersKept() {
XCTAssertEqual(PolishService.fallbackS2TProcess("你好,吗?"), "你好，嗎？")
// 數字與拉丁字母不轉全形（這就是不用 Halfwidth-Fullwidth transform 的原因）
XCTAssertEqual(PolishService.fallbackS2TProcess("3点,ID"), "3點，ID")
}

func testMainAndLightInstructionsNotEmpty() {
XCTAssertFalse(PolishService.mainInstructions.isEmpty)
XCTAssertTrue(PolishService.mainInstructions.contains("幫我"))
XCTAssertFalse(PolishService.lightInstructions.isEmpty)
}

func testFallbackKeepsEnglishAndJapanese() {
XCTAssertEqual(PolishService.fallbackS2TProcess("Hello, world!"), "Hello, world!")
XCTAssertEqual(PolishService.fallbackS2TProcess("今日は国に帰ります。"), "今日は国に帰ります。")
XCTAssertEqual(PolishService.fallbackS2TProcess("我用iPhone,很好"), "我用iPhone，很好")
}

func testLanguagePreserved() {
XCTAssertTrue(PolishService.languagePreserved("send the report", "Send the report."))
XCTAssertFalse(PolishService.languagePreserved("send the report", "寄出報告"))
XCTAssertFalse(PolishService.languagePreserved("明日会議です", "明天開會"))
XCTAssertTrue(PolishService.languagePreserved("我明天要meeting", "我明天要 meeting。"))
}

func testDictationLanguageCycle() {
XCTAssertEqual(DictationLanguage.auto.next, .zh)
XCTAssertEqual(DictationLanguage.ja.next, .auto)
}

func testDictionaryReplacesMixedText() {
let e = [DictionaryEntry(wrong: "still be", right: "stupid")]
let r = PersonalDictionary.apply("為什麼你的頭腦要這麼still be呢？", entries: e)
XCTAssertEqual(r.text, "為什麼你的頭腦要這麼stupid呢？")
XCTAssertEqual(r.count, 1)
}

func testDictionaryWholeWordCaseAndSpacing() {
let e = [DictionaryEntry(wrong: "still be", right: "stupid")]
XCTAssertEqual(PersonalDictionary.apply("I am still being here", entries: e).text, "I am still being here")
XCTAssertEqual(PersonalDictionary.apply("Still Be 好", entries: e).text, "stupid 好")
XCTAssertEqual(PersonalDictionary.apply("stillbe 好", entries: e).text, "stupid 好")
}

func testDictionaryChineseAndNoCascade() {
let e = [
DictionaryEntry(wrong: "記者在", right: "記得帶"),
DictionaryEntry(wrong: "a", right: "b"),
DictionaryEntry(wrong: "b", right: "c"),
]
XCTAssertEqual(PersonalDictionary.apply("改到三點，記者在 laptop。", entries: e).text, "改到三點，記得帶 laptop。")
XCTAssertEqual(PersonalDictionary.apply("a", entries: e).text, "b")
}
}