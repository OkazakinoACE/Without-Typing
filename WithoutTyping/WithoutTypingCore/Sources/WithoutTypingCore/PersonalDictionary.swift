import Foundation

/// 一筆詞庫：辨識常聽錯的寫法 → 正確寫法。
public struct DictionaryEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var wrong: String
    public var right: String

    public init(id: UUID = UUID(), wrong: String, right: String) {
        self.id = id
        self.wrong = wrong
        self.right = right
    }
}

/// 個人詞庫：潤飾之後用程式確定性替換（不經 AFM）。主 App 與鍵盤透過 App Group 共用。
public enum PersonalDictionary {
    static let key = "withouttyping.personal-dictionary"

    private static var defaults: UserDefaults? {
        CoreStorage.defaults
    }

    public static func load() -> [DictionaryEntry] {
        guard let data = defaults?.data(forKey: key),
              let list = try? JSONDecoder().decode([DictionaryEntry].self, from: data) else { return [] }
        return list
    }

    public static func save(_ list: [DictionaryEntry]) {
        if let data = try? JSONEncoder().encode(list) {
            defaults?.set(data, forKey: key)
        }
    }

    /// 新增／覆蓋一筆詞條（P0-4）：錯字不分大小寫相同就覆蓋舊的；
    /// 前後空白被 trim；空字串（trim 後）被拒。回傳新的清單。
    public static func upsert(_ entry: DictionaryEntry, in list: [DictionaryEntry]) -> [DictionaryEntry] {
        let w = entry.wrong.trimmingCharacters(in: .whitespaces)
        let r = entry.right.trimmingCharacters(in: .whitespaces)
        guard !w.isEmpty, !r.isEmpty else { return list }
        var out = list
        out.removeAll { $0.wrong.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(w) == .orderedSame }
        out.append(DictionaryEntry(wrong: w, right: r))
        return out
    }

    /// 回傳替換後的文字與替換次數。
    /// - 一次掃描全部詞條（長的優先），替換結果不會再被別的詞條改到。
    /// - 英文不分大小寫；開頭／結尾是英數字時只比對完整單字（still be 不會動到 still being）。
    ///   注意：不能用 \b，因為中文和英文中間（「這麼still be呢」）在 ICU 裡沒有字界。
    /// - 詞條中間的空白可有可無（still be 也能比對到 stillbe、still  be）。
    public static func apply(_ text: String, entries: [DictionaryEntry]) -> (text: String, count: Int) {
        let usable = entries
            .filter { !$0.wrong.trimmingCharacters(in: .whitespaces).isEmpty && $0.wrong != $0.right }
            .sorted { $0.wrong.count > $1.wrong.count }
        guard !usable.isEmpty else { return (text, 0) }

        let combined = usable.map { "(" + pattern(for: $0.wrong) + ")" }.joined(separator: "|")
        guard let re = try? NSRegularExpression(pattern: combined, options: [.caseInsensitive]) else {
            return (text, 0)
        }
        var out = text
        let matches = re.matches(in: out, range: NSRange(out.startIndex..., in: out))
        var count = 0
        // 由後往前換，前面的位置才不會跑掉
        for m in matches.reversed() {
            guard let r = Range(m.range, in: out) else { continue }
            for i in 0..<usable.count where m.range(at: i + 1).location != NSNotFound {
                out.replaceSubrange(r, with: usable[i].right)
                count += 1
                break
            }
        }
        return (out, count)
    }

    static func pattern(for wrong: String) -> String {
        let trimmed = wrong.trimmingCharacters(in: .whitespaces)
        var p = NSRegularExpression.escapedPattern(for: trimmed)
            .replacingOccurrences(of: " ", with: "\\s*")
        if let f = trimmed.unicodeScalars.first, isASCIIAlnum(f) { p = "(?<![A-Za-z0-9])" + p }
        if let l = trimmed.unicodeScalars.last, isASCIIAlnum(l) { p += "(?![A-Za-z0-9])" }
        return p
    }

    static func isASCIIAlnum(_ s: Unicode.Scalar) -> Bool {
        (48...57).contains(s.value) || (65...90).contains(s.value) || (97...122).contains(s.value)
    }
}

/// 一筆辨識紀錄（給主 App 的詞庫頁顯示「最近辨識結果」，方便使用者找出常錯的字）。
///
/// 2026-12-15（Mac 版開工）：加 `usedModel` 可选欄位（是否走過
/// AFM 模型路徑；nil＝舊資料或未知）。Codable 向後相容：舊 JSON 沒有這個欄位
/// 時 decode 出 nil。
public struct DictationRecord: Codable, Identifiable, Sendable {
    public var id: UUID
    public var date: Date
    public var raw: String
    public var final: String
    public var usedModel: Bool?

    public init(id: UUID = UUID(), date: Date = Date(), raw: String, final: String, usedModel: Bool? = nil) {
        self.id = id
        self.date = date
        self.raw = raw
        self.final = final
        self.usedModel = usedModel
    }

    private enum CodingKeys: String, CodingKey {
        case id, date, raw, final, usedModel
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        date = try c.decode(Date.self, forKey: .date)
        raw = try c.decode(String.self, forKey: .raw)
        final = try c.decode(String.self, forKey: .final)
        usedModel = try c.decodeIfPresent(Bool.self, forKey: .usedModel)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(date, forKey: .date)
        try c.encode(raw, forKey: .raw)
        try c.encode(final, forKey: .final)
        try c.encodeIfPresent(usedModel, forKey: .usedModel)
    }
}

/// 辨識歷史（App Group／CoreStorage.defaults）。
///
/// 2026-12-15（Mac 版開工）：30→200 筆、最新在前、search
/// （大小写／全半角不敏感比對 raw＋final）、updatePolished／remove／clear。
/// iOS 詞庫頁的「最近辨識結果」仍用 load()（最新在前取前幾筆即可）。
public enum DictationHistory {
    static let key = "withouttyping.dictation-history"
    /// 2026-12-15：30→200（MAC_PARITY #13）。
    static let limit = 200

    private static var defaults: UserDefaults? {
        CoreStorage.defaults
    }

    /// 全部紀錄（最新在前）。
    public static func load() -> [DictationRecord] {
        guard let data = defaults?.data(forKey: key),
              let list = try? JSONDecoder().decode([DictationRecord].self, from: data) else { return [] }
        return list
    }

    /// 新增一筆（最新在前）。
    ///
    /// 存檔順序＝最新在前（與 load() 回傳一致）。append 把新資料插在索引 0，
    /// 超過 limit 時砍尾端（最舊），寫回時不反轉（存檔順序即最新在前）。
    /// （2026-12-15 實測教訓：曾寫成「load 回 reversed＋insert at 0」與
    /// 「append 尾端＋removeFirst」兩種相反方向混用，截斷時砍掉最新資料。）
    public static func append(raw: String, final: String, usedModel: Bool? = nil) {
        var list = load()
        list.insert(DictationRecord(raw: raw, final: final, usedModel: usedModel), at: 0)
        if list.count > limit { list.removeLast(list.count - limit) }
        if let data = try? JSONEncoder().encode(list) {
            defaults?.set(data, forKey: key)
        }
    }

    /// 搜尋：大小写／全半角不敏感比對 raw＋final；空字串回全部。
    public static func search(_ query: String) -> [DictationRecord] {
        let all = load()
        let q = normalize(query)
        guard !q.isEmpty else { return all }
        return all.filter { normalize($0.raw).contains(q) || normalize($0.final).contains(q) }
    }

    /// 更新某筆的潤飾結果（MAC_PARITY #13，HistoryTabView「載入編輯」用）。
    public static func updatePolished(id: UUID, final: String) {
        var list = load()
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].final = final
        if let data = try? JSONEncoder().encode(list) {
            defaults?.set(data, forKey: key)
        }
    }

    /// 刪除某筆。
    public static func remove(id: UUID) {
        var list = load()
        list.removeAll { $0.id == id }
        if let data = try? JSONEncoder().encode(list) {
            defaults?.set(data, forKey: key)
        }
    }

    /// 清空。
    public static func clear() {
        defaults?.removeObject(forKey: key)
    }

    /// 比對前的正規化：全形→半形（英數字與標點）、去空白、轉小写。
    /// 全半角不敏感：「ＡＢＣ」與「abc」視為相同。
    static func normalize(_ s: String) -> String {
        var out = String()
        out.unicodeScalars.reserveCapacity(s.unicodeScalars.count)
        for v in s.unicodeScalars {
            // 全形 ASCII 區間（FF01–FF5E）→ 半形（0021–007E）
            if v.value >= 0xFF01 && v.value <= 0xFF5E {
                out.unicodeScalars.append(Unicode.Scalar(UInt32(v.value) - 0xFEE0)!)
            } else if v == " " {
                continue // 去空白
            } else {
                out.unicodeScalars.append(v)
            }
        }
        return out.lowercased()
    }
}