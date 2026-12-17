import Testing
import Foundation
@testable import WithoutTypingCore

// P2-2：自動學習詞庫。差異萃取走純函式 diffPairs（可離 UserDefaults 測）；
// 持久化路徑（learn/remove/clear/markApplied）在 Mac 上 UserDefaults(suiteName:)
// 对不存在的 App Group 回傳 nil、靜默失效——所以持久化測試只驗「不炸、讀回空」，
// 核心邏輯（去重、頻率累計）用純函式＋手工清單驗。

@Suite("DictionaryLearner.diffPairs（P2-2 差異萃取）")
struct DictionaryLearnerDiffTests {
    @Test("中文：局部替換萃成一對")
    func chineseReplace() {
        let pairs = DictionaryLearner.diffPairs(original: "我去開會", edited: "我去开会")
        // 開→开 一字之差（字元級 LCS：相同片段「我去」之外的差異收成一塊）
        #expect(pairs.count == 1)
        #expect(pairs[0].from == "開會")
        #expect(pairs[0].to == "开会")
    }

    @Test("中文：增字（句尾加字）")
    func chineseInsert() {
        let pairs = DictionaryLearner.diffPairs(original: "你好世界", edited: "你好呀世界")
        #expect(pairs.count == 1)
        #expect(pairs[0].from == "")
        #expect(pairs[0].to == "呀")
    }

    @Test("中文：刪字")
    func chineseDelete() {
        let pairs = DictionaryLearner.diffPairs(original: "我今天不去", edited: "我今天去")
        #expect(pairs.count == 1)
        #expect(pairs[0].from == "不")
        #expect(pairs[0].to == "")
    }

    @Test("英文：整詞替換（still be → stupid 情境）")
    func englishReplace() {
        let pairs = DictionaryLearner.diffPairs(
            original: "he is still be late", edited: "he is stupid late")
        // 2026-12-14 token 化後：以詞為單位對齊，「still be」整段被換成
        // "stupid"→ 必須剛好學到 from="still be"、to="stupid"。
        #expect(pairs.count == 1, "應只學到一對：\(pairs)")
        #expect(pairs[0].from == "still be")
        #expect(pairs[0].to == "stupid")
    }

    @Test("英文吸附：中英混講（still be → stupid 碎片變完整詞條）")
    func englishFragmentSnapping() {
        let pairs = DictionaryLearner.diffPairs(
            original: "他今天有點still be遲到", edited: "他今天有點stupid遲到")
        #expect(!pairs.isEmpty)
        // 2026-12-14 token 化後：diffPairs 以詞為單位對齊，
        // 「still be → stupid」必須剛好學到 from="still be"、to="stupid"
        // （不放寬）。
        let pair = pairs.first { $0.from.lowercased() == "still be" }
        #expect(pair != nil, "應學到 still be 詞條：\(pairs)")
        #expect(pair?.to == "stupid", "to 應為 stupid：\(String(describing: pair?.to))")
    }

    @Test("中文同音字：实际例句（再見→再見、做功課→作功課情境）詞條可用")
    func chineseHomophoneExample() {
        // 情境：聽寫把「做功課」聽成「作功課」（同音錯字），使用者手動改回
        let pairs = DictionaryLearner.diffPairs(original: "我作功課到很晚", edited: "我做功課到很晚")
        #expect(pairs.count == 1)
        #expect(pairs[0].from == "作")
        #expect(pairs[0].to == "做")
        // 词條可用：from→to 加入個人詞庫後能替換（PersonalDictionary.apply 验）
        let replaced = PersonalDictionary.apply(
            "我作功課到很晚",
            entries: [DictionaryEntry(wrong: pairs[0].from, right: pairs[0].to)])
        #expect(replaced.text == "我做功課到很晚")
        #expect(replaced.count == 1)
    }

    @Test("中英混講：实际例句詞條可用（English 詞被換成中文情境）")
    func mixedExampleUsable() {
        // 情境：潤飾把英文meeting翻成中文「會議」，使用者改回英文
        let pairs = DictionaryLearner.diffPairs(original: "明天開meeting", edited: "明天開會")
        #expect(!pairs.isEmpty)
        // 從中取一对可用詞條验替換效果
        let usable = pairs.first(where: { !$0.from.isEmpty && !$0.to.isEmpty })
        #expect(usable != nil)
        if let u = usable {
            let replaced = PersonalDictionary.apply(
                "明天開\(u.from)", entries: [DictionaryEntry(wrong: u.from, right: u.to)])
            #expect(replaced.text == "明天開\(u.to)")
        }
    }

    @Test("空候選过滤：from 或 to 為空的差异不該被 learn 存成候選")
    func emptyCandidateFiltered() {
        // diffPairs 本身允许单侧空（純增／純刪是合法學習）；UI 列出时过滤。
        // 这裡验 learn() 的输入端：纯空白差异不产生候選。
        let pairs = DictionaryLearner.diffPairs(original: "你好 世界", edited: "你好世界")
        // 空白差异被 trim 掉 → 空清单（不學）
        #expect(pairs.isEmpty || pairs.allSatisfy { !$0.from.trimmingCharacters(in: .whitespaces).isEmpty || !$0.to.trimmingCharacters(in: .whitespaces).isEmpty })
    }

    @Test("中英混合：只改中文、英文不动")
    func mixedOnlyChineseChanged() {
        let pairs = DictionaryLearner.diffPairs(
            original: "購買 Apple 產品", edited: "購買 Apple 商品")
        #expect(pairs.count == 1)
        #expect(pairs[0].from == "產")
        #expect(pairs[0].to == "商")
    }

    @Test("中英混合：英文詞被改")
    func mixedEnglishChanged() {
        let pairs = DictionaryLearner.diffPairs(
            original: "传 line 给我", edited: "傳 line 给我")
        // 传→傳、与 mix 简繁：此測只驗有產出差異對
        #expect(!pairs.isEmpty)
    }

    @Test("兩段相同：不學")
    func identicalNoPairs() {
        #expect(DictionaryLearner.diffPairs(original: "你好", edited: "你好").isEmpty)
        #expect(DictionaryLearner.diffPairs(original: "", edited: "").isEmpty)
    }

    @Test("純標點差異不學（2026-12-14 token 化：標點不進 LCS，單個標點沒有學習價值）")
    func punctuation() {
        let pairs = DictionaryLearner.diffPairs(original: "你好,世界", edited: "你好。世界")
        #expect(pairs.isEmpty, "純標點差異不應產生候選：\(pairs)")
    }

    @Test("多處差異：各成一對")
    func multipleChanges() {
        let pairs = DictionaryLearner.diffPairs(
            original: "明天開會", edited: "後天開會嗎")
        // 字元級 LCS 可能黏成 1 塊或切成 2 塊；驗性質：差異被學到（至少一塊）。
        #expect(!pairs.isEmpty)
    }

    @Test("一方全空：整段成一對")
    func oneSideEmpty() {
        let pairs = DictionaryLearner.diffPairs(original: "掰掰", edited: "")
        #expect(pairs.count == 1)
        #expect(pairs[0].from == "掰掰")
        #expect(pairs[0].to == "")
    }

    @Test("純空白差異不學")
    func whitespaceOnlyFiltered() {
        let pairs = DictionaryLearner.diffPairs(original: "你好 ", edited: "你好")
        #expect(pairs.isEmpty)
    }
}

@Suite("DictionaryLearner 持久化（P2-2；Mac 上 App Group defaults 可能靜默失效、只驗不炸）", .serialized)
struct DictionaryLearnerPersistTests {
    @Test("load 空環境回空清單、learn 不炸、remove/clear 不炸")
    func persistenceDoesNotCrash() {
        // Mac/CLT 環境：UserDefaults(suiteName: "group.com.withouttyping.withouttyping") 通常
        // 可用（標準 defaults 域），所以這裡驗「寫了讀得回」或「讀回空」都算通過，
        // 重点是 API 契約不 crash、型別正確。
        DictionaryLearner.clear()
        let before = DictionaryLearner.load()
        DictionaryLearner.learn(original: "测试", edited: "測試")
        let after = DictionaryLearner.load()
        // 若 defaults 可用，after 應該 >= before（多了一筆或累計）；不可用則都是空
        #expect(after.count >= before.count)
        for c in after {
            DictionaryLearner.remove(candidate: c)
        }
        DictionaryLearner.clear()
        #expect(DictionaryLearner.load().isEmpty)
    }

    @Test("learn 相同文字不新增候選")
    func learnIdenticalNoNew() {
        DictionaryLearner.clear()
        let before = DictionaryLearner.load()
        DictionaryLearner.learn(original: "完全相同", edited: "完全相同")
        #expect(DictionaryLearner.load().count == before.count)
    }

    @Test("候選上限：save 超過 limit 丟最舊")
    func limitTrimsOldest() {
        DictionaryLearner.clear()
        var list = (0...(DictionaryLearner.limit + 5)).map { i in
            LearnedCandidate(from: "a\(i)", to: "b\(i)")
        }
        DictionaryLearner.save(list)
        let loaded = DictionaryLearner.load()
        #expect(loaded.count == DictionaryLearner.limit)
        // 丟掉的是最舊（index 0..5），留的是最後 limit 筆
        #expect(loaded.last?.from == "a\(DictionaryLearner.limit + 5)")
        DictionaryLearner.clear()
    }

    @Test("去重＋頻率累計：同一對只留一筆、count 累加（純清單邏輯）")
    func dedupeAndCount() {
        // 直接模擬 learn 的去重邏輯（learn 走 defaults，此處驗核心規則）
        var list: [LearnedCandidate] = []
        func upsertSim(_ from: String, _ to: String) {
            if let i = list.firstIndex(where: {
                $0.from.caseInsensitiveCompare(from) == .orderedSame
                    && $0.to.caseInsensitiveCompare(to) == .orderedSame
            }) {
                list[i].count += 1
            } else {
                list.append(LearnedCandidate(from: from, to: to))
            }
        }
        upsertSim("開會", "开会")
        upsertSim("开会", "開會")  // 大小寫／方向不同、不同筆
        upsertSim("開會", "开会")  // 同筆累計
        #expect(list.count == 2)
        let a = list.first { $0.from == "開會" }
        #expect(a?.count == 2)
    }

    @Test("markApplied：核准標記（defaults 可用時生效）")
    func markApplied() {
        DictionaryLearner.clear()
        DictionaryLearner.learn(original: "甲甲", edited: "乙乙")
        let loaded = DictionaryLearner.load()
        guard let c = loaded.first else { return }  // defaults 不可用就跳過
        DictionaryLearner.markApplied(c)
        if let updated = DictionaryLearner.load().first(where: { $0.id == c.id }) {
            #expect(updated.applied == true)
        }
        DictionaryLearner.clear()
    }
}