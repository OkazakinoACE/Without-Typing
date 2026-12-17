// PendingRecordingTests.swift — 方案 B：待處理錄音檔的純邏輯測試。
// 涵蓋四項：正常存取、過期丟棄、太短丟棄、取消後不存在。
// 注意：save/load 的過期判斷用「注入的 now」與 defaults 時間戳；
// Mac 上 App Group defaults 可能回 nil（靜默失效），所以時間戳路徑
// 在 Mac 測試裡用「寫入即現在」近似——過期測試直接驗證「now 差超過
// maxAge 時 load 回 nil 並清檔」，不依賴 defaults 實際写入。
import Testing
import Foundation
@testable import WithoutTypingCore

@Suite("方案 B：PendingRecording（鍵盤收起保全錄音）")
struct PendingRecordingTests {
    /// 建暫存目錄当 App Group 容器（測試隔离、不碰真 App Group）
    private func makeDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pending-rec-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 够長的 PCM（≥ minBytes）
    private func longPCM() -> Data {
        Data(repeating: 0x01, count: PendingRecording.minBytes + 1000)
    }

    @Test("正常存取：存進去讀得到、内容一致")
    func saveAndLoad() {
        let dir = makeDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let pcm = longPCM()
        #expect(PendingRecording.save(pcm: pcm, to: dir))
        #expect(PendingRecording.hasPending(in: dir))
        let loaded = PendingRecording.load(from: dir)
        #expect(loaded != nil)
        #expect(loaded?.pcm == pcm)
    }

    @Test("太短丟棄：不到 0.5 秒（< minBytes）不寫、回 false")
    func tooShortDiscarded() {
        let dir = makeDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let short = Data(repeating: 0x01, count: PendingRecording.minBytes - 1)
        #expect(!PendingRecording.save(pcm: short, to: dir))
        #expect(!PendingRecording.hasPending(in: dir))
        #expect(PendingRecording.load(from: dir) == nil)
    }

    @Test("過期丟棄：保存時間超過 maxAgeSeconds → load 回 nil 並清檔")
    func expiredDiscarded() {
        let dir = makeDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        // 存檔後把檔案 mtime 改到 31 分鐘前：load 的過期判斷用「defaults
        // 時間戳與 mtime 較舊者」，mtime 過期就會判過期→回 nil 並清檔。
        _ = PendingRecording.save(pcm: longPCM(), to: dir)
        let url = PendingRecording.fileURL(in: dir)
        let old = Date().addingTimeInterval(-(PendingRecording.maxAgeSeconds + 60))
        try? FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: url.path)
        let result = PendingRecording.load(from: dir)
        #expect(result == nil, "mtime 超過 30 分鐘應判過期")
        #expect(!PendingRecording.hasPending(in: dir), "過期檔應被清掉")
    }

    @Test("取消後不存在：clear 之後 load 回 nil、hasPending false")
    func cancelClears() {
        let dir = makeDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = PendingRecording.save(pcm: longPCM(), to: dir)
        #expect(PendingRecording.hasPending(in: dir))
        PendingRecording.clear(in: dir)
        #expect(!PendingRecording.hasPending(in: dir))
        #expect(PendingRecording.load(from: dir) == nil)
    }

    @Test("重复存：后写覆盖前写（只留最新一份）")
    func overwriteOnResave() {
        let dir = makeDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let pcm1 = Data(repeating: 0x01, count: PendingRecording.minBytes + 10)
        let pcm2 = Data(repeating: 0x02, count: PendingRecording.minBytes + 20)
        _ = PendingRecording.save(pcm: pcm1, to: dir)
        _ = PendingRecording.save(pcm: pcm2, to: dir)
        let loaded = PendingRecording.load(from: dir)
        #expect(loaded?.pcm == pcm2, "应只留最新一份")
    }

    @Test("空 PCM 不寫")
    func emptyNotSaved() {
        let dir = makeDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(!PendingRecording.save(pcm: Data(), to: dir))
        #expect(!PendingRecording.hasPending(in: dir))
    }
}