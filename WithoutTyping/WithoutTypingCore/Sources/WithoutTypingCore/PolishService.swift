// PolishService.swift — Mac 原型 polish3/polish4 的潤飾管線，搬進 App 的正式元件
// 流程：主層（instructions v3）→ 子句完整性檢查 → 降級層 → 完整性檢查 → FALLBACK_S2T（確定性加工）
// 來源：prototype/afm/polish3/polish3.swift、prototype/afm/polish4/polish4.swift
import Foundation
import FoundationModels
import CoreFoundation

public enum PolishLayer: String, Sendable {
case main = "主層"
case light = "降級層"
case fallbackS2T = "FALLBACK_S2T"
}

public struct PolishResult: Sendable {
public let layer: PolishLayer
public let text: String
public let elapsed: Double
public let attempts: Int
public init(layer: PolishLayer, text: String, elapsed: Double, attempts: Int) {
self.layer = layer
self.text = text
self.elapsed = elapsed
self.attempts = attempts
}
}

public struct PolishService: Sendable {
    /// 測試注入用：true＝ pretend AFM 不可用、強制走確定性路徑（production 一律 false）。
    /// 讓「確定性路徑」測試不依賴機器上 AFM 是否 available（這台 Mac AFM available、
    /// 不注入的話會走模型路徑、輸出非確定性，斷言會 randomly FAIL）。
    public let forceDeterministic: Bool
    public init(forceDeterministic: Bool = false) { self.forceDeterministic = forceDeterministic }

// instructions v3（主層）＝原型 R5 裁決原文，多語言版（保持原稿語言、不翻外語）
public static let mainInstructions = "你是一個多語言聽寫文字整理器。你的唯一工作是把語音轉錄的原稿整理成可直接使用的文字。規則：(1) 保持原稿的語言：中文部分一律用繁體中文（台灣用字）；英文、日文等其他語言的字詞照原文保留，不得翻譯、不得音譯成中文；(2) 中文句子使用全形標點，整句英文使用半形標點，依語意斷句；(3) 只能刪除單獨的贅字詞（嗯、那個、可是可是、um、uh、えーと 這類），不得刪除任何承載時間、地點、人物或事件的子句；口誤的自我更正（例如「週五開會，不對，是週四開會」）可以合併成更正後的版本，相鄰重複的子句可以合併成一個；(4) 不得新增原文沒有的資訊或詞彙；(5) 只輸出整理後的文字本身，不要加說明、引號或標題；(6) 句子開頭的請求語或指令語（例如「幫我…」「請幫我…」）是內容的一部分，必須完整保留，不得刪除或改寫成敘述句；(7) 中文部分的繁簡轉換必須逐字完成，不得殘留簡體字；日文的漢字照日文原樣，不得改成繁體字。"

// 降級層 instructions（只在主層被拒或完整性檢查失敗時用；多語言版：外語照原文）
public static let lightInstructions = "只做兩件事：把中文部分逐字轉成繁體中文（不得殘留簡體字；英文與日文照原文保留、不得翻譯，日文漢字不改）、中文句子的標點改成全形並依語意斷句（英文句子維持半形標點）。不刪任何字、不加任何字。"

// P2-1：「語音修改」instructions——文字是使用者已打好的內容（例如從別處貼進鍵盤），
// 請 AI 重新潤飾：修錯字、順語句、簡轉繁、全形標點。
// 與聽寫潤飾（mainInstructions）的差別：不假設是口語逐字稿、允許更大的改寫幅度。
public static let rewriteInstructions = "你是一個文字潤飾器。輸入是使用者已打好的文字（可能是從別處貼上的）。請在保留原意的前提下重新潤飾：(1) 修正錯別字與明顯的打字錯誤；(2) 讓語句通順自然；(3) 中文部分一律用繁體中文（台灣用字）、逐字完成簡繁轉換、不得殘留簡體字；(4) 中文句子使用全形標點，整句英文使用半形標點；(5) 英文、日文照原文保留，不得翻譯；(6) 不得新增原文沒有的資訊；(7) 只輸出潤飾後的文字本身，不要加說明、引號或標題。"

// P2-1：「語音修改」——對「使用者已打好的文字」重新潤飾（不同於聽寫逐字稿，
// 允許更大的改寫幅度：修錯字、順語句）。
// 管線：preprocess（簡轉繁＋全形標點）→ rewrite 層 → 檢查（語言保持＋內容長度守門）
// → 沒過就降級到確定性加工（至少簡轉繁＋全形標點）。
// 內容守門：輸出字元數不得少於輸入的 1/2（防止模型大幅縮寫或漏整段）。
public static let rewriteMinLengthRatio = 0.5

// MARK: - P2-1 重做：語音修改（目標＝選取文字或游標前最後一句；指令＝語音說的修改要求）

/// 使用者語音指令的意圖（純規則判斷、不用 AFM）。
/// 不同意圖套不同守門：「短一點」放寬長度下限、「翻成…」放寬語言保持，
/// 否則既有守門會把合法指令的輸出誤擋成 FALLBACK。
public enum RewriteIntent: Equatable, Sendable {
    /// 要求縮短（「短一點」「精簡」之類）
    case shorten
    /// 要求翻譯成特定語言（「翻成英文」「translate to English」之類）
    case translate
    /// 一般潤飾／修錯字（無長度與語言方向的明確要求）
    case general
}

public static func rewriteIntent(_ instruction: String) -> RewriteIntent {
    let t = s2tViaICU(instruction.lowercased())
    if t.contains("短") || t.contains("簡潔") || t.contains("精簡") || t.contains("精简") {
        return .shorten
    }
    if t.contains("翻") || t.contains("translate") || t.contains("翻譯") {
        return .translate
    }
    return .general
}

/// 指令式 rewrite 的守門放寬規則（依指令意圖）：
/// - shorten：輸出字元數 ≤ 輸入（有縮短即通過），不適用 rewriteMinLengthRatio 下限
///   （「短一點」本來就可能少於一半）。
/// - translate：只要求輸出非空（內容與長度守門都不適用——翻譯改寫幅度無法預期）。
/// - general：沿用 rewriteContentGuard 的 ≥1/2 下限＋languagePreserved。
public static func rewriteGuardAllows(input: String, output: String, intent: RewriteIntent) -> Bool {
    switch intent {
    case .shorten:
        return output.count <= max(1, input.count)
    case .translate:
        return !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    case .general:
        return languagePreserved(input, output) && rewriteContentGuard(input: input, output: output)
    }
}

/// 指令式語音修改（P2-1 重做版）：目標文字＋使用者口說的修改指令。
/// 與 `rewrite(_:)`（無指令、純潤飾）分開。
/// - 指令為空 → 不改寫，回原目標（呼叫端顯示提示）。
/// - 翻譯模式開啟、或指令是 .translate → 一律用 TranslationMode 目標語言翻譯。
/// - AFM 不可用／模型失敗 → 降級：確定性加工原目標（原文保持可用、不丟字）。
public func rewrite(_ input: String, instruction: String) async -> PolishResult {
    let cmd = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !cmd.isEmpty else {
        // 指令空：不做任何修改，原目標返回（呼叫端負責提示「沒聽到指令」）
        return PolishResult(layer: .fallbackS2T, text: input, elapsed: 0, attempts: 0)
    }
    let intent = Self.rewriteIntent(cmd)
    let prepared = Self.preprocess(input)
    // 決定要不要走翻譯：翻譯模式開著、或指令本身就要求翻譯
    if TranslationMode.isEnabled || intent == .translate {
        let target = TranslationMode.targetLanguage
        if let r = await runLayer(TranslationMode.instructions(for: target), prepared) {
            let cleaned = Self.fallbackS2TProcess(r.text)
            if !cleaned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return PolishResult(layer: .main, text: cleaned, elapsed: r.elapsed, attempts: r.attempts)
            }
        }
        return PolishResult(layer: .fallbackS2T, text: Self.fallbackS2TProcess(prepared), elapsed: 0, attempts: 0)
    }
    if forceDeterministic || SystemLanguageModel.default.availability != .available {
        return PolishResult(layer: .fallbackS2T, text: Self.fallbackS2TProcess(prepared), elapsed: 0, attempts: 0)
    }
    // 指令附在 prompt：明確告訴模型只做指令要求的事
    let prompt = "修改指令：\(cmd)\n請依指令改寫以下文字，只輸出改寫後的文字本身：\n\(prepared)"
    if let r = await runLayer(Self.rewriteInstructions, prompt) {
        let out = Self.fallbackS2TProcess(r.text)
        if Self.rewriteGuardAllows(input: prepared, output: out, intent: intent) {
            return PolishResult(layer: .main, text: out, elapsed: r.elapsed, attempts: r.attempts)
        }
    }
    // 沒過＝降級到確定性加工（原文至少完成簡轉繁＋全形標點、不丟內容）
    return PolishResult(layer: .fallbackS2T, text: Self.fallbackS2TProcess(prepared), elapsed: 0, attempts: 0)
}

/// 從游標前文字取「最後一句」——P2-1 沒有選取文字時的修改目標。
/// 游標在句尾標點**後**時，取「標點前那一句」（含標點）——這是最常見的
/// 情況（打完一句、游標停在句號後，要改的就是剛剛那句）；游標在句子
/// 中間時取「游標前最近的分隔符之後、游標前」的部分；全空白回 nil。
public static func lastSentence(before context: String) -> String? {
    let separators: Set<Character> = ["。", "？", "！", "!", "?", "\n"]
    let chars = Array(context)
    // 情況一：游標停在句尾標點後（結尾是標點）——取「上一個分隔符之後、
    // 游標前（含標點）」＝剛剛打完的那一句（含它的句號）。
    let last = chars.last
    if let last, separators.contains(last) {
        var start = 0
        for i in stride(from: chars.count - 2, through: 0, by: -1) {
            if separators.contains(chars[i]) { start = i + 1; break }
        }
        let sentence = String(chars[start...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return sentence.isEmpty ? nil : sentence
    }
    // 情況二：游標在句子中間（結尾不是標點）——取「游標前最近的分隔符
    // 之後、游標前」的部分（分隔符屬於前面那句）。
    var start = 0
    for i in stride(from: chars.count - 1, through: 0, by: -1) {
        if separators.contains(chars[i]) { start = i + 1; break }
    }
    let sentence = String(chars[start...]).trimmingCharacters(in: .whitespacesAndNewlines)
    return sentence.isEmpty ? nil : sentence
}

public func rewrite(_ input: String) async -> PolishResult {
let prepared = Self.preprocess(input)
// 翻譯模式開啟時照翻譯instructions走（與 polish 一致：使用者按了「譯」就是要有翻譯）
if TranslationMode.isEnabled {
let target = TranslationMode.targetLanguage
if let r = await runLayer(TranslationMode.instructions(for: target), prepared) {
let cleaned = Self.fallbackS2TProcess(r.text)
if Self.languagePreserved(prepared, cleaned) {
return PolishResult(layer: .main, text: cleaned, elapsed: r.elapsed, attempts: r.attempts)
}
}
return PolishResult(layer: .fallbackS2T, text: prepared, elapsed: 0, attempts: 0)
}
if forceDeterministic || SystemLanguageModel.default.availability != .available {
return PolishResult(layer: .fallbackS2T, text: Self.fallbackS2TProcess(prepared), elapsed: 0, attempts: 0)
}
if let r = await runLayer(Self.rewriteInstructions, prepared) {
let out = Self.fallbackS2TProcess(r.text)
if Self.languagePreserved(prepared, out)
&& Self.rewriteContentGuard(input: prepared, output: out) {
return PolishResult(layer: .main, text: out, elapsed: r.elapsed, attempts: r.attempts)
}
}
// 沒過＝降級到確定性加工（至少簡轉繁＋全形標點）
return PolishResult(layer: .fallbackS2T, text: Self.fallbackS2TProcess(prepared), elapsed: 0, attempts: 0)
}

/// rewrite 的內容守門：輸出字元數不得少於輸入的 rewriteMinLengthRatio。
/// （rewrite 允許改寫，不適用 clauseCount／characterDiff 這類「只能微調」的檢查，
/// 改用長度守門＋languagePreserved 雙重保底。）
public static func rewriteContentGuard(input: String, output: String) -> Bool {
let inCount = max(1, input.count)
let outCount = output.count
return Double(outCount) >= Double(inCount) * Double(rewriteMinLengthRatio)
}

// P1-4：辨識結果是否為空（trim 後空字串、或只剩標點／空白）
public static func isDictationEmpty(_ s: String) -> Bool {
let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
if trimmed.isEmpty { return true }
// 只剩標點／符號（含全形）＝沒有內容
let letters = trimmed.filter { !$0.isPunctuation && !$0.isSymbol && !$0.isWhitespace }
return letters.isEmpty
}

public func polish(_ input: String) async -> PolishResult {
    await polish(input, learningHints: [], extraHints: [])
}

/// 2026-12-15（Mac 版開工）：加 hints 參數的润饰入口。
///
/// `learningHints`＝學習記憶（修正記憶＋自訂詞彙，LearningMemoryStore 的
/// promptConstraintsBlock 產出）；`extraHints`＝App 語氣提示（AppToneResolver 的
/// promptHint）等。兩者在主 instructions 尾端組成一个「參考」區塊附加，不改主邏輯；
/// 空陣列時與 `polish(_:)` 完全相同（向後相容，iOS 路徑不受影響）。
public func polish(_ input: String, learningHints: [String], extraHints: [String]) async -> PolishResult {
    let hintsBlock = Self.hintsBlock(learningHints: learningHints, extraHints: extraHints)
    let instructions = hintsBlock.isEmpty ? Self.mainInstructions : Self.mainInstructions + "\n" + hintsBlock
    // P1-6：翻譯模式（開關在 App Group；關閉時完全維持原本潤飾行為）
    if TranslationMode.isEnabled {
        let target = TranslationMode.targetLanguage
        if let r = await runLayer(TranslationMode.instructions(for: target), Self.preprocess(input)) {
            let cleaned = Self.fallbackS2TProcess(r.text)
            return PolishResult(layer: .main, text: cleaned, elapsed: r.elapsed, attempts: r.attempts)
        }
        return PolishResult(layer: .fallbackS2T, text: Self.preprocess(input), elapsed: 0, attempts: 0)
    }
    // AFM 不可用時直接走確定性加工，不空手而回
    if forceDeterministic || SystemLanguageModel.default.availability != .available {
        return PolishResult(layer: .fallbackS2T, text: Self.fallbackS2TProcess(input), elapsed: 0, attempts: 0)
    }
    // P1-1：送 AFM 前先簡→繁＋半形標點→全形（AFM 仍可能帶回簡體，輸出後再確定性補一道）
    let prepared = Self.preprocess(input)
    if let r = await runLayer(instructions, prepared) {
        let out = Self.fallbackS2TProcess(r.text)
        if Self.integrityCheck(input, out).passed && Self.languagePreserved(input, out)
            && Self.characterDiffCount(input, out) <= 2 {
            return PolishResult(layer: .main, text: out, elapsed: r.elapsed, attempts: r.attempts)
        }
    }
    if let r = await runLayer(Self.lightInstructions, prepared) {
        let out = Self.fallbackS2TProcess(r.text)
        if Self.integrityCheck(input, out).passed && Self.languagePreserved(input, out)
            && Self.characterDiffCount(input, out) <= 2 {
            return PolishResult(layer: .light, text: out, elapsed: r.elapsed, attempts: r.attempts)
        }
    }
    // 兩層都沒過＝降級到確定性加工（至少簡轉繁＋全形標點）
    return PolishResult(layer: .fallbackS2T, text: Self.fallbackS2TProcess(prepared), elapsed: 0, attempts: 0)
}

/// hints 區塊組裝（純函式，可單元測試）：空陣列回空字串；否則包成「参考」區塊。
public static func hintsBlock(learningHints: [String], extraHints: [String]) -> String {
    let all = (learningHints + extraHints).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    guard !all.isEmpty else { return "" }
    let bullets = all.map { "- \($0)" }.joined(separator: "\n")
    return "以下是使用者偏好的參考（若與本文衝突，以不改變原意為前提採納）：\n\(bullets)"
}

// P1-1：AFM 前的確定性前置——簡→繁＋半形標點→全形。
// 已知限制：整段含假名（日文）或整段無漢字（純英文）時原樣返回（與 fallbackS2TProcess 同規則）；
// 中日夾雜的極端情況（假名＋簡體中文混排）會被原樣送給 AFM，屬已知限制。
public static func preprocess(_ s: String) -> String {
if containsKana(s) { return s }
if !containsHan(s) { return s }
return punctToFullwidth(s2tViaICU(s))
}

// P1-3：口誤自我更正的偵測——「X，不對，是Y」／「X，不是，是Y」配對，
// 允許輸出合併成更正後的版本（子句數變少不算違反完整性）。
static let correctionMarkers: [String] = ["不对", "不對", "不是", "错了", "錯了"]

public static func containsCorrectionMarker(_ s: String) -> Bool {
let t = s2tViaICU(s)
return correctionMarkers.contains { t.contains($0) }
}

// P1-2：字元級增刪——原稿與輸出的字元多重集合差（丟失＋新增）。
// 比對前兩邊都先做簡→繁＋全形標點（避免簡→繁這類純轉換被算成增刪）。
public static func characterDiffCount(_ input: String, _ output: String) -> Int {
let a = preprocess(input), b = preprocess(output)
var ca = [Character: Int](); for c in a { ca[c, default: 0] += 1 }
var cb = [Character: Int](); for c in b { cb[c, default: 0] += 1 }
var diff = 0
for (k, v) in ca { diff += max(0, v - (cb[k] ?? 0)) }
for (k, v) in cb { diff += max(0, v - (ca[k] ?? 0)) }
return diff
}



private struct LayerAttempt {
let text: String
let elapsed: Double
let attempts: Int
}

// 一層執行器：最多 3 次重試（與原型一致）；回傳 nil 代表整層被拒
private func runLayer(_ instructions: String, _ prompt: String) async -> LayerAttempt? {
let session = LanguageModelSession(instructions: instructions)
let start = Date()
for attempt in 1...3 {
do {
let resp = try await session.respond(to: prompt)
let cleaned = resp.content.trimmingCharacters(in: .whitespacesAndNewlines)
return LayerAttempt(text: cleaned, elapsed: Date().timeIntervalSince(start), attempts: attempt)
} catch {
if attempt < 3 { try? await Task.sleep(nanoseconds: 500_000_000)}
}
}
return nil
}

// ---- 純邏輯（可單元測試，不用 AFM）----
public static let clauseDelims: Set<Character> = [",", "，", ";", "；", "。", "？", "!", "！", "?", "、"]

public static func clauseList(_ s: String) -> [String] {
var out: [String] = []
var cur = ""
for ch in s {
if clauseDelims.contains(ch) {
if !cur.trimmingCharacters(in: .whitespaces).isEmpty { out.append(cur)}
cur = ""
} else {
cur.append(ch)
}
}
if !cur.trimmingCharacters(in: .whitespaces).isEmpty { out.append(cur)}
return out
}

public static func clauseCount(_ s: String) -> Int { clauseList(s).count}

// 完整性檢查：輸出子句數不得少於輸入子句數（程式硬防線，不靠模型自覺）
// 回傳值附 passed 標籤供呼叫端判讀（與既有測試寫法相容）
public struct IntegrityResult: Equatable, Sendable {
public let passed: Bool
public init(_ passed: Bool) { self.passed = passed }
}

public static func integrityCheck(_ input: String, _ output: String) -> IntegrityResult {
// P1-3：相鄰重複子句合併、或口誤自我更正（不對／不是／錯了）→ 放寬：
// 先從原稿移除「被合并的重複部分」再算字元 diff（否則重複子句的字數會被
// 算成遺失、閾值形同虛設）；其他子句刪除仍然擋。
if hasAdjacentDuplicateClause(input) || containsCorrectionMarker(input) {
let deduped = removeDuplicateClauses(input)
return IntegrityResult(characterDiffCount(deduped, output) <= 3)
}
return IntegrityResult(clauseCount(output) >= clauseCount(input))
}

// P1-3：移除相鄰重複子句（保留第一份）——供 integrityCheck 放寬路徑用。
static func removeDuplicateClauses(_ s: String) -> String {
let list = clauseList(s)
var seen = Set<String>()
var kept: [String] = []
for c in list {
if seen.contains(c) { continue } // 相鄰或全句重複→丢棄
seen.insert(c)
kept.append(c)
}
return kept.joined(separator: "。")
}

// P1-3：是否有相鄰重複子句（「這個方案我覺得可以,這個方案我覺得可以」）
public static func hasAdjacentDuplicateClause(_ s: String) -> Bool {
let list = clauseList(s)
for i in 0..<max(0, list.count - 1) {
if list[i] == list[i + 1] { return true }
}
return false
}

// MARK: - 語言判斷（多語言聽寫用）
public static func containsKana(_ s: String) -> Bool {
s.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) }
}

public static func containsHan(_ s: String) -> Bool {
s.unicodeScalars.contains {
(0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value)
}
}

/// 潤飾不得換語言：原文有假名、輸出卻沒有＝日文被改掉；原文沒有漢字、輸出卻有＝外語被翻成中文。
/// 2026-12-14 補：中文→英文也要擋——原文有漢字、輸出完全沒有漢字但有英文字母
/// ＝整句被翻成英文（general 意圖的指令不允許換語言；translate 意圖另走放寬路徑）。
public static func languagePreserved(_ input: String, _ output: String) -> Bool {
    if containsKana(input) && !containsKana(output) { return false }
    if !containsHan(input) && containsHan(output) { return false }
    if containsHan(input) && !containsHan(output)
        && output.unicodeScalars.contains(where: { (97...122).contains($0.value) || (65...90).contains($0.value) }) {
        return false
    }
    return true
}

// FALLBACK_S2T 純程式確定性加工（原型 polish4）：先簡→繁，再半形標點→全形；字元數恆等
public static let halfwidthToFullwidthPunct: [Character: Character] = [
",": "，", ";": "；", "?": "？", "!": "！", ":": "：",
"(": "（", ")": "）", "<": "〈", ">": "〉", "@": "＠",
]

public static func s2tViaICU(_ s: String) -> String {
let mut = (s as NSString).mutableCopy() as! CFMutableString
CFStringTransform(mut, nil, "Hans-Hant" as CFString, false)
return mut as String
}

public static func punctToFullwidth(_ s: String) -> String {
var out = ""
out.reserveCapacity(s.count)
for ch in s { out.append(halfwidthToFullwidthPunct[ch] ?? ch)}
return out
}

public static func fallbackS2TProcess(_ s: String) -> String {
// 日文（有假名）：漢字不能轉繁體、標點照日文習慣 → 原樣
if containsKana(s) { return s }
// 沒有任何漢字（整句英文等）：不轉全形標點 → 原樣
if !containsHan(s) { return s }
return punctToFullwidth(s2tViaICU(s))
}

// P1-5：語氣句尾插入——一鍵把游標前一句收尾改成「。嗎？」
// 規則：句尾已是句號／問號／感嘆號（全半形）→ 去掉結尾標點再補「。嗎？」；
// 無標點結尾 → 直接加「。嗎？」。換行轉空格（按鍵插入不換行）。
public static func appendToneParticle(_ text: String, particle: String = "嗎") -> String {
let trimmed = text.replacingOccurrences(of: "\n", with: " ")
let core = trimmed.hasSuffix("？") || trimmed.hasSuffix("。") || trimmed.hasSuffix("!")
|| trimmed.hasSuffix("！") || trimmed.hasSuffix("?")
? String(trimmed.dropLast()) : trimmed
return core + "。" + particle + "？"
}
}