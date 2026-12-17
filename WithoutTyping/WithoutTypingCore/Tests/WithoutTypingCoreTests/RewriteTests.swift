// RewriteTests.swift — P2-1「語音修改」（鍵盤內貼上→重新潤飾）的純邏輯測試
// 只測不需 AFM 的部分：rewriteContentGuard 守門、preprocess 前置、
// rewrite() 在 AFM 不可用環境（Mac/CLT）走 FALLBACK_S2T 確定性路徑。
import Testing
@testable import WithoutTypingCore

@Suite("P2-1 rewrite 內容守門（rewriteContentGuard）")
struct RewriteContentGuardTests {
    @Test("長度足夠→通過")
    func passWhenLongEnough() {
        let input = "今天的天氣真的非常好，我們要去戶外野餐。"
        #expect(PolishService.rewriteContentGuard(input: input, output: "今天的天氣非常好，我們去戶外野餐。"))
    }

    @Test("輸出少於一半→擋下")
    func failWhenTooShort() {
        let input = "今天的天氣真的非常好，我們要去戶外野餐。"
        #expect(!PolishService.rewriteContentGuard(input: input, output: "野餐。"))
    }

    @Test("空輸出→擋下")
    func failWhenEmpty() {
        #expect(!PolishService.rewriteContentGuard(input: "任何文字", output: ""))
    }

    @Test("輸出變長→通過（rewrite 允許補充潤飾）")
    func passWhenLonger() {
        let input = "好"
        #expect(PolishService.rewriteContentGuard(input: input, output: "好的，我明白了，就照這樣處理。"))
    }

    @Test("輸出恰好一半→通過（邊界含等號）")
    func boundaryHalf() {
        let input = "一二三四"
        #expect(PolishService.rewriteContentGuard(input: input, output: "一二"))
        #expect(!PolishService.rewriteContentGuard(input: input, output: "一"))
    }
}

@Suite("P2-1 rewrite 確定性路徑（注入 forceDeterministic＝AFM 不可用；不依賴機器實際可用性）")
struct RewriteFallbackTests {
    @Test("簡體輸入→FALLBACK_S2T 輸出繁體（forceDeterministic、必走確定性路徑）")
    func fallbackS2T() async {
        let r = await PolishService(forceDeterministic: true).rewrite("帮我记一下，牛奶，鸡蛋。")
        // forceDeterministic=true → 必走 FALLBACK_S2T（不依賴機器 AFM 是否 available）；
        // 輸出與簡體表無交集＝isDisjoint 為 true。
        // 「我」是繁簡同形字（繁、簡都寫「我」），不是簡體專用字——從表裡移除，
        // 否則任何正確繁體輸出都含「我」、isDisjoint 必 false（測試資料寫錯，
        // 非放寬斷言；對照 RewriteInstructionTests 的同款處理）。
        let simplified = Set("帮记鸡鹅货东车马鸟鱼")
        #expect(Set(r.text).isDisjoint(with: simplified), "輸出不得殘留簡體字：\(r.text)")
    }

    @Test("半形標點→全形（確定性路徑）")
    func fallbackFullwidth() async {
        let r = await PolishService(forceDeterministic: true).rewrite("今天天气很好,我们去爬山!")
        #expect(r.text.contains("，"), "全形逗號：\(r.text)")
        #expect(r.text.contains("！"), "全形驚嘆號：\(r.text)")
    }

    @Test("純英文→原樣保留（不轉全形、不翻譯）")
    func englishUntouched() async {
        let r = await PolishService(forceDeterministic: true).rewrite("hello, world!")
        #expect(r.text == "hello, world!", "純英文應原樣：\(r.text)")
    }
}