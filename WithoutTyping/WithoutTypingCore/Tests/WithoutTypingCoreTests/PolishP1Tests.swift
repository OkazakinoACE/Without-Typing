// PolishP1Tests.swift — P1 六項的 Core 邏輯測試（P1-1 簡體殘留、P1-2 增刪保護、
// P1-3 口誤寬容、P1-4 空辨識、P1-5 語氣鍵、P1-6 翻譯模式）。
import Testing
@testable import WithoutTypingCore

@Suite("P1-1 簡體殘留：preprocess＋輸出後備")
struct P11Tests {
  @Test("preprocess 把簡體轉繁體")
  func preprocessS2T() {
    let out = PolishService.preprocess("我明天早上九点要去台北车站")
    #expect(!out.contains("点"))
    #expect(!out.contains("车"))
  }

  @Test("preprocess 半形標點轉全形")
  func preprocessPunct() {
    let out = PolishService.preprocess("你好,世界!")
    #expect(out.contains("，"))
    #expect(out.contains("！"))
  }

  @Test("日文假名不被誤轉（守門）")
  func preprocessJapaneseGuard() {
    let jp = "こんにちは、今日はいい天気ですね"
    let out = PolishService.preprocess(jp)
    #expect(out == jp) // 無漢字簡體風險→原樣
  }

  @Test("英文原樣保留")
  func preprocessEnglish() {
    let en = "Hello, world! This is a test."
    let out = PolishService.preprocess(en)
    #expect(out == en)
  }

  @Test("fallbackS2TProcess 輸出無簡體（確定性補刀）")
  func fallbackNoSimplified() {
    let input = "我明天早上九点要去台北车站开会，大概十点會到"
    let out = PolishService.fallbackS2TProcess(input)
    let simpChars: Set<Character> = ["点", "车", "说", "对", "复", "发", "现", "个", "马", "觉", "该"]
    for c in out {
      #expect(!simpChars.contains(c), "殘留簡體字: \(c)")
    }
  }
}

@Suite("P1-2 字元級增刪保護")
struct P12Tests {
  @Test("characterDiffCount 相同字串＝0")
  func diffSame() {
    #expect(PolishService.characterDiffCount("你好世界", "你好世界") == 0)
  }

  @Test("characterDiffCount 丟字＞0")
  func diffLoss() {
    #expect(PolishService.characterDiffCount("我去台北車站開會", "我去開會") > 0)
  }

  @Test("characterDiffCount 加字＞0")
  func diffAdd() {
    #expect(PolishService.characterDiffCount("我去開會", "我去台北車站開會") > 0)
  }

  @Test("正規化：全形半形標點不計入 diff")
  func diffNormalize() {
    #expect(PolishService.characterDiffCount("你好，世界", "你好,世界") == 0)
  }
}

@Suite("P1-3 口誤／重複／自我更正")
struct P13Tests {
  @Test("containsCorrectionMarker 偵測更正語")
  func correctionMarker() {
    #expect(PolishService.containsCorrectionMarker("我去台北、不是，我去高雄"))
    #expect(!PolishService.containsCorrectionMarker("今天天氣很好"))
  }

  @Test("hasAdjacentDuplicateClause 偵測相鄰重複")
  func adjacentDuplicate() {
    #expect(PolishService.hasAdjacentDuplicateClause("我去開會。我去開會。"))
    #expect(!PolishService.hasAdjacentDuplicateClause("我去開會。然後吃飯。"))
  }

  @Test("integrityCheck 對相鄰重複放寬")
  func integrityRelaxDuplicate() {
    // 相鄰重複子句被刪除→放寬為字元 diff≤3（不算違反）
    let raw = "我去開會。我去開會。晚上吃飯。"
    let polished = "我去開會。晚上吃飯。"
    let result = PolishService.integrityCheck(raw, polished)
    #expect(result.passed)
  }

  @Test("integrityCheck 一般子句刪除仍擋")
  func integrityBlockDeletion() {
    // 無更正語境、子句被大量刪除→擋（passed=false）
    let raw = "我去開會。然後吃飯。再看報告。最後睡觉。"
    let polished = "我去開會。"
    let result = PolishService.integrityCheck(raw, polished)
    #expect(!result.passed)
  }
}

@Suite("P1-4 空辨識判定")
struct P14Tests {
  @Test("空字串＝空辨識")
  func emptyString() {
    #expect(PolishService.isDictationEmpty(""))
  }

  @Test("純空格＝空辨識")
  func whitespace() {
    #expect(PolishService.isDictationEmpty("   "))
  }

  @Test("純標點＝空辨識")
  func punctOnly() {
    #expect(PolishService.isDictationEmpty("。。。"))
    #expect(PolishService.isDictationEmpty("，。！"))
  }

  @Test("有實字＝非空")
  func hasContent() {
    #expect(!PolishService.isDictationEmpty("你好"))
    #expect(!PolishService.isDictationEmpty("嗯。我去"))
  }
}

@Suite("P1-5 語氣鍵")
struct P15Tests {
  @Test("appendToneParticle 句尾加語氣")
  func toneParticle() {
    let out = PolishService.appendToneParticle("你今天不來")
    #expect(out.hasSuffix("嗎？"))
  }

  @Test("已有句號也能加語氣")
  func toneAfterPeriod() {
    let out = PolishService.appendToneParticle("你今天不來。")
    #expect(out.hasSuffix("嗎？"))
  }
}

@Suite("P1-6 翻譯模式")
struct P16Tests {
  @Test("TranslationMode 預設關閉")
  func translationDefault() {
    #expect(!TranslationMode.isEnabled)
  }

  @Test("translationInstructions 含目標語言")
  func translationInstructions() {
    let instr = TranslationMode.instructions(for: .zh)
    #expect(!instr.isEmpty)
  }

  @Test("TranslationTarget 有中文目標")
  func targetHasChinese() {
    #expect(TranslationTarget.allCases.contains(.zh))
  }
}
// ---- 2026-12-15 Mac 版開工：hints 區塊組裝 ----
@Suite("PolishService hintsBlock")
struct PolishHintsBlockTests {
    @Test("空陣列回空字串（向後相容）")
    func empty() {
        #expect(PolishService.hintsBlock(learningHints: [], extraHints: []) == "")
    }

    @Test("有hints時包成参考區塊")
    func withHints() {
        let block = PolishService.hintsBlock(
            learningHints: ["「函式」不要寫成「函數」"],
            extraHints: ["语气：正式（Mail）"])
        #expect(block.contains("函式"), "應含學習記憶：\(block)")
        #expect(block.contains("正式（Mail）"), "應含語氣提示：\(block)")
        #expect(block.hasPrefix("以下是使用者偏好的參考"), "應有區塊標題")
    }

    @Test("空白條目被過濾")
    func blanksFiltered() {
        let block = PolishService.hintsBlock(learningHints: ["  ", "有效提示"], extraHints: [""])
        #expect(block.contains("有效提示"))
        #expect(!block.contains("- \n"), "空白條目不應產生空 bullet")
    }
}
