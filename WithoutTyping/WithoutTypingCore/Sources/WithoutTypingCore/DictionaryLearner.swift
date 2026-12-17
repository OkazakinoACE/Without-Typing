import Foundation

/// 一筆「自動學習」候選詞條（P2-2）。
///
/// 由 `DictionaryLearner.learn(original:edited:)` 從「潤飾插入的文字」與
/// 「使用者實際改後的文字」差異萃取而來。`applied == false` 時**不會**影響
/// 潤飾行為——先學起來、由使用者在詞庫頁決定要不要加入個人詞庫。
public struct LearnedCandidate: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// 萃取出的「原寫法」（被改掉的部分）
    public var from: String
    /// 萃取出的「新寫法」（使用者改成什麼）
    public var to: String
    /// 出現次數（同一對 from→to 累加）
    public var count: Int
    /// 首次學到的時間
    public var learnedAt: Date
    /// 使用者是否已核准加入個人詞庫（核准後才套用到潤飾流程）
    public var applied: Bool

    public init(id: UUID = UUID(), from: String, to: String, count: Int = 1,
                learnedAt: Date = Date(), applied: Bool = false) {
        self.id = id
        self.from = from
        self.to = to
        self.count = count
        self.learnedAt = learnedAt
        self.applied = applied
    }
}

/// 自動學習詞庫（P2-2）：從「插入的文字 vs 使用者改後的文字」萃取差異、
/// 管理候選詞條。資料存 App Group UserDefaults（與 PersonalDictionary 同容器），
/// 鍵盤與主 App 共用。
///
/// ⚠️ 設計原則：**不自動改潤飾行為**。learn() 只累積候選；使用者在詞庫頁
/// 按「加入詞庫」才寫進 PersonalDictionary（apply 時生效）。
public enum DictionaryLearner {
    static let key = "withouttyping.learned-candidates"
    /// 候選上限（超出丟最舊的，避免無限成長）
    static let limit = 200

    private static var defaults: UserDefaults? {
        CoreStorage.defaults
    }

    // MARK: - 持久化

    public static func load() -> [LearnedCandidate] {
        guard let data = defaults?.data(forKey: key),
              let list = try? JSONDecoder().decode([LearnedCandidate].self, from: data) else { return [] }
        return list
    }

    public static func save(_ list: [LearnedCandidate]) {
        var trimmed = list
        if trimmed.count > limit { trimmed.removeFirst(trimmed.count - limit) }
        if let data = try? JSONEncoder().encode(trimmed) {
            defaults?.set(data, forKey: key)
        }
    }

    // MARK: - 學習

    /// 從「插入的文字 original」與「使用者改後的文字 edited」萃取差異並存檔。
    /// 相同（或其中一個空白）就不學。回傳新的完整清單。
    @discardableResult
    public static func learn(original: String, edited: String) -> [LearnedCandidate] {
        let pairs = diffPairs(original: original, edited: edited)
        guard !pairs.isEmpty else { return load() }
        var list = load()
        for (from, to) in pairs {
            // 去重＋頻率累計：同一對（忽略大小寫與前後空白）只留一筆、count+1
            if let i = list.firstIndex(where: {
                $0.from.caseInsensitiveCompare(from) == .orderedSame
                    && $0.to.caseInsensitiveCompare(to) == .orderedSame
            }) {
                list[i].count += 1
            } else {
                list.append(LearnedCandidate(from: from, to: to))
            }
        }
        save(list)
        return list
    }

    /// 移除一個候選（依 id）。
    public static func remove(candidate: LearnedCandidate) {
        var list = load()
        list.removeAll { $0.id == candidate.id }
        save(list)
    }

    /// 清空全部候選。
    public static func clear() {
        defaults?.removeObject(forKey: key)
    }

    /// 標記候選已核准（加入個人詞庫後呼叫，避免重複提示）。
    public static func markApplied(_ candidate: LearnedCandidate) {
        var list = load()
        if let i = list.firstIndex(where: { $0.id == candidate.id }) {
            list[i].applied = true
            save(list)
        }
    }

    // MARK: - 差異萃取（純函式、可測試）

    /// 把兩段文字 diff 成「from → to」替換對。
    ///
    /// 演算法（2026-12-14 改）：以「**詞**」為單位做 LCS——token 化規則：
    /// 連續英數字（含詞内空白與連接號，如 "still be"）算一個 token；
    /// 中文每字一個 token；其他字元（標點、空白）跳過不進 LCS。
    /// 相鄰的差异 token 合并成一對（from＝原文侧、to＝改後侧），
    /// 所以「still be → stupid」學到的就是 from="still be"、to="stupid"
    /// 這種可用粒度，不需要字元級 LCS 的碎片吸附。
    ///
    /// - 中英混合：各自成 token、天然支援。
    /// - 標點差異：不進 LCS（單個標點沒有學習價值）。
    /// - 只有一方空字串：整段視為一筆替換。
    public static func diffPairs(original: String, edited: String) -> [(from: String, to: String)] {
        // 整段空／其中一段空：維持舊行為（整段一筆替換）
        let oTrim = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let eTrim = edited.trimmingCharacters(in: .whitespacesAndNewlines)
        if oTrim.isEmpty && eTrim.isEmpty { return [] }
        if oTrim.isEmpty || eTrim.isEmpty {
            return [(from: oTrim, to: eTrim)]
        }
        if original == edited { return [] }

        let tokensA = tokenize(original)
        let tokensB = tokenize(edited)
        if tokensA.isEmpty || tokensB.isEmpty { return [] }

        // token 級 LCS 表
        let n = tokensA.count, m = tokensB.count
        var dp = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                dp[i][j] = tokensA[i] == tokensB[j]
                    ? dp[i + 1][j + 1] + 1
                    : max(dp[i + 1][j], dp[i][j + 1])
            }
        }
        // 走 LCS 收差异：相連的差异 token 合并成一個區塊（與旧版同原則，
        // 避免「我去開會」→「我去開會嗎」拆成碎片）。
        // 結算條件＝「之後還有 ≥1 個相同 token」且區塊兩側都非空
        // （純增／純刪不結算、留到區塊結束一次收）。
        // 合并規則：token 是中文單字（1 字元、非英文）时直接相接；
        // 是英文詞時用空格相接（「still」「be」→「still be」，
        // 這才是 PersonalDictionary 比對得到的完整粒度）。
        func joinTokens(_ toks: [String]) -> String {
            var out = ""
            for tk in toks {
                if out.isEmpty { out = tk; continue }
                let prevIsEnglish = out.last!.isASCII && out.last! != " "
                let curIsEnglish = tk.first!.isASCII
                out += (prevIsEnglish && curIsEnglish) ? " " + tk : tk
            }
            return out
        }
        var blocks: [(from: String, to: String)] = []
        var pendingFrom: [String] = []
        var pendingTo: [String] = []
        var i = 0, j = 0
        while i < n && j < m {
            if tokensA[i] == tokensB[j] {
                if !pendingFrom.isEmpty || !pendingTo.isEmpty {
                    if dp[i + 1][j + 1] >= 1 && !pendingFrom.isEmpty && !pendingTo.isEmpty {
                        blocks.append((joinTokens(pendingFrom), joinTokens(pendingTo)))
                        pendingFrom = []; pendingTo = []
                    }
                }
                i += 1; j += 1
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                pendingFrom.append(tokensA[i]); i += 1
            } else {
                pendingTo.append(tokensB[j]); j += 1
            }
        }
        while i < n { pendingFrom.append(tokensA[i]); i += 1 }
        while j < m { pendingTo.append(tokensB[j]); j += 1 }
        if !pendingFrom.isEmpty || !pendingTo.isEmpty {
            blocks.append((joinTokens(pendingFrom), joinTokens(pendingTo)))
        }
        return blocks.filter { !$0.0.isEmpty || !$0.1.isEmpty }
    }

    /// Token 化：連續英數字（含詞内空白與连接號）算一個 token、
    /// 中文（及其他非英文字符）每字一個 token；純標點與純空白跳過。
    /// 回傳的 token 已 trim 頭尾空白。
    static func tokenize(_ s: String) -> [String] {
        var out: [String] = []
        var idx = s.startIndex
        while idx < s.endIndex {
            let ch = s[idx]
            if isEnglishWordChar(ch.unicodeScalars.first!) {
                // 英文詞：往後收「英數字＋詞內空白／连接號」，直到非英文內容
                var word = String(ch)
                var k = s.index(after: idx)
                var trailingSpace = ""
                while k < s.endIndex {
                    let c = s[k]
                    if isEnglishWordChar(c.unicodeScalars.first!) {
                        word += trailingSpace + String(c)
                        trailingSpace = ""
                    } else if (c == " " || c == "-" || c == "'") && !trailingSpace.isEmpty {
                        // 詞内空白／连接號：先記著，下一字若還是英文就接回去
                        trailingSpace += String(c)
                    } else {
                        break
                    }
                    k = s.index(after: k)
                }
                let trimmed = word.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { out.append(trimmed) }
                idx = k
            } else if ch.isWhitespace || ch.isPunctuation || ch.isSymbol {
                idx = s.index(after: idx)   // 標點與空白不進 LCS
            } else {
                out.append(String(ch))      // 中文等每字一個 token
                idx = s.index(after: idx)
            }
        }
        return out
    }


    /// 從原句切出英文單字（舊碎片吸附用；token 化後 diffPairs 不再呼叫）
    static func englishWordsWithRanges(_ s: String) -> [(range: Range<String.Index>, word: String)] {
        var out: [(Range<String.Index>, String)] = []
        var start: String.Index?
        var idx = s.startIndex
        func flush(_ end: String.Index) {
            guard let st = start else { return }
            var wordStart: String.Index? = nil
            var k = st
            while k < end {
                let ch = s[k]
                if isEnglishWordChar(ch.unicodeScalars.first!) {
                    if wordStart == nil { wordStart = k }
                } else if let ws = wordStart {
                    let w = s[ws..<k].trimmingCharacters(
                        in: CharacterSet(charactersIn: " -–—'\"“”()（）"))
                    if !w.isEmpty { out.append((ws..<k, w)) }
                    wordStart = nil
                }
                k = s.index(after: k)
            }
            if let ws = wordStart {
                let w = s[ws..<end].trimmingCharacters(
                    in: CharacterSet(charactersIn: " -–—'\"“”()（）"))
                if !w.isEmpty { out.append((ws..<end, w)) }
            }
            start = nil
        }
        while idx < s.endIndex {
            let ch = s[idx]
            if isEnglishWordChar(ch.unicodeScalars.first!) || ch == " " || ch == "-" || ch == "'" {
                if start == nil { start = idx }
            } else {
                flush(idx)
            }
            idx = s.index(after: idx)
        }
        flush(s.endIndex)
        return out
    }

    /// ASCII 字母、數字（英文詞的組成字元；中文不屬英文詞）
    static func isEnglishWordChar(_ c: Unicode.Scalar) -> Bool {
        (48...57).contains(c.value) || (65...90).contains(c.value) || (97...122).contains(c.value)
    }
}
