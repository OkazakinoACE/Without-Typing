// RewriteInstructionTests.swift — P2-1 重做版：指令式語音修改的純邏輯測試
// 覆蓋：意圖判斷（短一點／翻成英文／一般）、依意圖放寬的守門、
// 空指令不改寫、lastSentence 斷句（句號／問號結尾的句子也要能取到）、
// 確定性路徑（AFM 不可用環境＝Mac/CLT）。
import Testing
@testable import WithoutTypingCore

@Suite("P2-1 指令意圖判斷（rewriteIntent）")
struct RewriteIntentTests {
    @Test("短一點／精簡 → shorten")
    func shortenIntent() {
        #expect(PolishService.rewriteIntent("短一點") == .shorten)
        #expect(PolishService.rewriteIntent("精簡一点") == .shorten)
        #expect(PolishService.rewriteIntent("說簡潔一點") == .shorten)
    }

    @Test("翻成英文／翻譯 → translate（簡體、英文都認）")
    func translateIntent() {
        #expect(PolishService.rewriteIntent("翻成英文") == .translate)
        #expect(PolishService.rewriteIntent("幫我翻译成英文") == .translate)
        #expect(PolishService.rewriteIntent("translate to English") == .translate)
    }

    @Test("修錯字／順語句 → general")
    func generalIntent() {
        #expect(PolishService.rewriteIntent("幫我修錯字") == .general)
        #expect(PolishService.rewriteIntent("把語句順一下") == .general)
    }
}

@Suite("P2-1 依意圖的守門（rewriteGuardAllows）")
struct RewriteGuardTests {
    @Test("shorten：輸出少於一半也通過（「短一點」就是要求變短）")
    func shortenAllowsShortOutput() {
        let input = "今天的天氣真的非常好，我們要去戶外的野餐聚會。"
        #expect(PolishService.rewriteGuardAllows(
            input: input, output: "天氣好，去野餐。", intent: .shorten))
    }

    @Test("shorten：輸出變長 → 不通過（沒達到縮短要求）")
    func shortenRejectsLonger() {
        #expect(!PolishService.rewriteGuardAllows(
            input: "天氣好", output: "今天的天氣真的非常好。", intent: .shorten))
    }

    @Test("translate：中文翻英文（輸出無漢字）→ 只要非空就通過（語言保持不適用）")
    func translateAllowsLanguageSwitch() {
        #expect(PolishService.rewriteGuardAllows(
            input: "今天天氣很好，我们去爬山。", output: "The weather is nice; let's go hiking.", intent: .translate))
    }

    @Test("translate：空輸出 → 不通過")
    func translateRejectsEmpty() {
        #expect(!PolishService.rewriteGuardAllows(
            input: "任何文字", output: "  ", intent: .translate))
    }

    @Test("general：輸出少於一半 → 不通過（沿用 rewriteMinLengthRatio）")
    func generalKeepsMinLength() {
        #expect(!PolishService.rewriteGuardAllows(
            input: "今天的天氣真的非常好，我們要去戶外野餐。", output: "野餐。", intent: .general))
    }

    @Test("general：中文翻英文（語言被換掉）→ 不通過（languagePreserved 適用）")
    func generalRejectsLanguageSwitch() {
        #expect(!PolishService.rewriteGuardAllows(
            input: "今天天氣很好", output: "The weather is nice", intent: .general))
    }
}

@Suite("P2-1 空指令與模型路徑（2026-12-14 實測：本機 AFM available、走模型路徑）")
struct RewriteInstructionFallbackTests {
    @Test("指令空 → 不改寫、回原目標（呼叫端提示）")
    func emptyInstructionKeepsInput() async {
        let r = await PolishService().rewrite("帮我记一下。", instruction: "   ")
        #expect(r.text == "帮我记一下。", "空指令應原樣返回：\(r.text)")
    }

    @Test("「短一點」指令：輸出不得比輸入長（縮短要求；模型或確定性路徑都守）")
    func shortenInstructionNoAFM() async {
        let input = "今天的天氣真的非常好，我們要去戶外的野餐聚會。"
        let r = await PolishService().rewrite(input, instruction: "短一點")
        // shorten 守門：輸出字元數 ≤ 輸入（模型路徑守門會挡更長的、
        // 確定性路徑字數恆等）——兩種情況都不會變長。
        #expect(r.text.count <= input.count, "shorten 輸出不得變長：\(r.text)")
    }

    @Test("「翻成英文」指令：輸出非空（模型路徑會翻、確定性路徑保持原文）")
    func translateInstructionNoAFM() async {
        let input = "今天天氣很好，我们去爬山。"
        let r = await PolishService().rewrite(input, instruction: "翻成英文")
        #expect(!r.text.isEmpty, "輸出不得為空")
        if r.layer == .fallbackS2T {
            #expect(r.text.contains("爬山"), "確定性路徑原文應保留：\(r.text)")
        }
    }

    @Test("簡體目標＋一般指令：輸出繁體（模型路徑走 instructions、確定性路徑走 s2t）")
    func simplifiedTargetConverted() async {
        let r = await PolishService().rewrite("帮我记一下，牛奶，鸡蛋。", instruction: "修錯字")
        let simplified = Set("帮记鸡货东车马鸟鱼")   // 「我」繁簡同形、不列入
        #expect(Set(r.text).isDisjoint(with: simplified), "輸出不得殘留簡體：\(r.text)")
    }
}

@Suite("P2-1 游標前最後一句（lastSentence）")
struct LastSentenceTests {
    @Test("句號結尾：取最後一句（游標在最後、句子含句號）")
    func periodEnding() {
        // 游標在句號後（documentContextBeforeInput 以句號結尾）：
        // 取「明天要下雨。」——句號是這一句的結尾標點、要含在内。
        let s = PolishService.lastSentence(before: "今天天氣很好。明天要下雨。")
        #expect(s == "明天要下雨。")
    }

    @Test("問號結尾：取最後一句（含問號）")
    func questionEnding() {
        let s = PolishService.lastSentence(before: "你要不要去？我想去。")
        #expect(s == "我想去。")
    }

    @Test("沒有句號結尾（游標在句中間）：取到游標前全部")
    func noEnding() {
        let s = PolishService.lastSentence(before: "今天天氣很好，我們去")
        #expect(s == "今天天氣很好，我們去")
    }

    @Test("換行也算分隔：取最後一行")
    func newlineEnding() {
        let s = PolishService.lastSentence(before: "第一行\n第二行")
        #expect(s == "第二行")
    }

    @Test("空字串／全空白 → nil")
    func emptyNil() {
        #expect(PolishService.lastSentence(before: "") == nil)
        #expect(PolishService.lastSentence(before: "   ") == nil)
    }
}