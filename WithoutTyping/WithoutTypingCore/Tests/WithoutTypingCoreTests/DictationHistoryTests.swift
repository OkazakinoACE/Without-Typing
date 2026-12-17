// DictationHistoryTests.swift — 2026-12-15 Mac 版開工
// 覆蓋：200 筆截斷、最新在前、search（大小写／全半角不敏感）、updatePolished、
// remove、clear、usedModel 向後相容（舊 JSON 無欄位 decode 出 nil）。
import Testing
import Foundation
@testable import WithoutTypingCore

@Suite("DictationHistory 擴充", .serialized)
struct DictationHistoryTests {
    /// 用獨立 key 測，避免污染正式 storage。
    /// DictationHistory 是 static enum 直接用 CoreStorage.defaults——
    /// 測試改走「直接操作同一 defaults 的 key」方式：先 clear 再測。
    private func withCleanHistory(_ body: () throws -> Void) rethrows {
        DictationHistory.clear()
        defer { DictationHistory.clear() }
        try body()
    }

    @Test("200 筆截斷＋最新在前")
    func truncation() throws {
        try withCleanHistory {
            for i in 1...250 {
                DictationHistory.append(raw: "r\(i)", final: "f\(i)")
            }
            let all = DictationHistory.load()
            #expect(all.count == 200, "應截斷到 200 筆：\(all.count)")
            #expect(all.first?.raw == "r250", "最新在前：first 應為 r250，實際 \(all.first?.raw ?? "nil")")
            #expect(all.last?.raw == "r51", "最舊應為 r51，實際 \(all.last?.raw ?? "nil")")
        }
    }

    @Test("search：大小写／全半角不敏感")
    func search() throws {
        try withCleanHistory {
            DictationHistory.append(raw: "Hello World", final: "Hello, World!")
            DictationHistory.append(raw: "今天天氣很好", final: "今天天氣很好。")
            #expect(DictationHistory.search("hello").count == 1, "小写 hello 應命中")
            #expect(DictationHistory.search("HELLO").count == 1, "大写 HELLO 應命中")
            #expect(DictationHistory.search("ｈｅｌｌｏ").count == 1, "全形 ｈｅｌｌｏ 應命中（全半角不敏感）")
            #expect(DictationHistory.search("天氣").count == 1, "中文比對 final")
            #expect(DictationHistory.search("").count == 2, "空字串回全部")
            #expect(DictationHistory.search("不存在").isEmpty, "無命中回空")
        }
    }

    @Test("updatePolished／remove／clear")
    func mutate() throws {
        try withCleanHistory {
            DictationHistory.append(raw: "a", final: "b")
            let id = DictationHistory.load().first!.id
            DictationHistory.updatePolished(id: id, final: "改過的結果")
            #expect(DictationHistory.load().first?.final == "改過的結果")
            DictationHistory.remove(id: id)
            #expect(DictationHistory.load().isEmpty, "remove 後應空")
            DictationHistory.append(raw: "x", final: "y")
            DictationHistory.clear()
            #expect(DictationHistory.load().isEmpty, "clear 後應空")
        }
    }

    @Test("usedModel 向後相容：舊 JSON 無欄位 decode 出 nil")
    func usedModelBackCompat() throws {
        // 舊格式（無 usedModel）的 JSON——用字典組再 encode，避免手寫 JSON 的跳脫地獄
        let oldDict: [String: Any] = [
            "id": UUID().uuidString,
            "date": 0.0,          // Date 的 JSON 形態是時間戳（Double）
            "raw": "舊資料",
            "final": "舊結果",
        ]
        let oldData = try JSONSerialization.data(withJSONObject: [oldDict])
        let list = try JSONDecoder().decode([DictationRecord].self, from: oldData)
        #expect(list.count == 1)
        #expect(list.first?.usedModel == nil, "舊資料 usedModel 應為 nil")
        #expect(list.first?.raw == "舊資料")
        // 新格式（有 usedModel）：走 encode 路徑確認有寫進去的欄位讀得回來
        var rec = DictationRecord(raw: "新", final: "新結果")
        rec.usedModel = true
        let newData = try JSONEncoder().encode([rec])
        let list2 = try JSONDecoder().decode([DictationRecord].self, from: newData)
        #expect(list2.first?.usedModel == true)
    }

    @Test("normalize：全形→半形、去空白、小写")
    func normalizeFn() {
        #expect(DictationHistory.normalize("ＡＢＣ １２３") == "abc123")
        #expect(DictationHistory.normalize("Hello World") == "helloworld")
        #expect(DictationHistory.normalize("今天 天氣") == "今天天氣")
    }
}
