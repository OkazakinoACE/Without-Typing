// PendingRecording.swift — 方案 B（2026-12-14）：鍵盤收起時保全鍵盤內錄音。
// 鍵盤擴充隨時會被 iOS 暫停，所以 viewWillDisappear 只做「停收音＋把 PCM
// 寫進 App Group 待處理檔」，辨識留到 viewDidAppear（或之後）再做。
// 存／讀／清／過期判斷全部是純邏輯（檔案路徑注入、可單元測試）。
import Foundation

/// 待處理錄音檔的存取（App Group 容器內）。
public enum PendingRecording {
    /// 待處理檔名（App Group 共用區）。
    public static let fileName = "withouttyping-pending-recording.bin"

    /// 最短保留長度：不到 0.5 秒（16kHz mono Int16＝16000 字節）直接丟。
    public static let minBytes = 16_000

    /// 過期秒數：超過 30 分鐘的待處理檔丟棄、不插入。
    public static let maxAgeSeconds: TimeInterval = 30 * 60

    /// App Group 容器（測試可注入自訂目錄）。
    public static var containerURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: WithoutTypingAppGroup.identifier)
    }

    /// 待處理檔完整路徑。
    public static func fileURL(in directory: URL) -> URL {
        directory.appendingPathComponent(fileName)
    }

    // MARK: - 存

    /// 把 PCM（16kHz mono Int16）寫進待處理檔。太短（< minBytes）不寫、回 false。
    /// 回傳是否寫入。
    @discardableResult
    public static func save(pcm: Data, to directory: URL, now: Date = Date()) -> Bool {
        guard pcm.count >= minBytes else { return false }
        let url = fileURL(in: directory)
        do {
            try pcm.write(to: url, options: .atomic)
            // 時間戳另存 sidecar（.meta）：寫入時間，供過期判斷。
            // 用 UserDefaults 較穩（原子寫入不怕半檔），但 App Group defaults
            // 在鍵盤與主 App 共享、正是我们要的。
            CoreStorage.defaults.set(now.timeIntervalSince1970, forKey: fileName + ".saved-at")
            return true
        } catch {
            return false
        }
    }

    // MARK: - 讀

    /// 讀取待處理檔。回傳 (pcm, 保存時間)；沒有的話回 nil。
    /// 已過期（超過 maxAgeSeconds）的檔直接清掉、回 nil（不插入）。
    /// 過期判斷用「defaults 時間戳與檔案 mtime 兩者較舊者」——defaults 在
    /// 某些環境會靜默失效，mtime 是可靠的第二来源（save 用 .atomic 寫、
    /// mtime 就是写入時間）。
    public static func load(from directory: URL, now: Date = Date()) -> (pcm: Data, savedAt: Date)? {
        let url = fileURL(in: directory)
        guard let pcm = try? Data(contentsOf: url), !pcm.isEmpty else { return nil }
        let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate ?? now
        let defaultsTime = savedAtDate() ?? mtime
        let savedAt = min(mtime, defaultsTime)   // 較舊者为准
        if now.timeIntervalSince(savedAt) > maxAgeSeconds {
            clear(in: directory)   // 過期：清掉、不插入
            return nil
        }
        return (pcm, savedAt)
    }

    /// 保存時間（sidecar defaults）。讀不到回 nil。
    public static func savedAtDate() -> Date? {
        guard let t = CoreStorage.defaults.object(forKey: fileName + ".saved-at") as? TimeInterval else {
            return nil
        }
        return Date(timeIntervalSince1970: t)
    }

    // MARK: - 清

    /// 清掉待處理檔與時間戳（處理完成、取消、過期都呼叫）。
    public static func clear(in directory: URL) {
        try? FileManager.default.removeItem(at: fileURL(in: directory))
        CoreStorage.defaults.removeObject(forKey: fileName + ".saved-at")
    }

    /// 是否有待處理檔（過期也算有、load 會清）。
    public static func hasPending(in directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(in: directory).path)
    }
}