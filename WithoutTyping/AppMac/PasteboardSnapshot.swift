// PasteboardSnapshot.swift — 剪貼簿快照
// ClipboardInjector dependence：備份／還原剪貼簿用。
import AppKit

/// 一般剪貼簿的完整時間點快照：每個 item、每個 type 的資料都保留。
/// 還原時把 items 當新的 pasteboard objects 寫回（內容保留、ownership 丟失——
/// 對「跨合成 ⌘C / ⌘V 往返使用者剪貼簿」夠用了）。
struct PasteboardSnapshot: Sendable {
    /// 每個 pasteboard item：(pasteboard type raw value, data)。
    let items: [[(type: String, data: Data)]]
    /// 快照時的 `NSPasteboard.changeCount`。
    let changeCount: Int

    /// 取當前一般剪貼簿快照。
    static func capture() -> PasteboardSnapshot {
        let pasteboard = NSPasteboard.general
        let items: [[(type: String, data: Data)]] = (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in
                guard let data = item.data(forType: type) else { return nil }
                return (type.rawValue, data)
            }
        }
        return PasteboardSnapshot(items: items, changeCount: pasteboard.changeCount)
    }

    /// 把快照寫回剪貼簿（取代全部內容）。
    func restore() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        let restored: [NSPasteboardItem] = items.map { entries in
            let item = NSPasteboardItem()
            for (rawType, data) in entries {
                item.setData(data, forType: NSPasteboard.PasteboardType(rawType))
            }
            return item
        }
        pasteboard.writeObjects(restored)
    }

    /// 只在剪貼簿真的變了才還原（中間沒人動過就跳過多餘的重寫）。
    func restoreIfNeeded() {
        guard NSPasteboard.general.changeCount != changeCount else { return }
        restore()
    }
}