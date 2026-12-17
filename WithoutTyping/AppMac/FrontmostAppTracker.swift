// FrontmostAppTracker.swift — 前景 App 追蹤
import AppKit
import Foundation

/// 記錄最近一個「不是 Without Typing 自己」的前景 App（bundleID＋名稱）。
///
/// 為什麼不在貼上當下才讀 `NSWorkspace.shared.frontmostApplication`：
/// 那時候使用者可能已經點到 Without Typing 的視窗，真正的目標 App 就丟了。
/// 每次 activation 都取樣、記住最後一個外來 App；開始聽寫時讀 `targetBundleID`。
@MainActor
@Observable
final class FrontmostAppTracker {
    static let shared = FrontmostAppTracker()

    private(set) var targetBundleID: String?
    private(set) var targetAppName: String?

    /// Token from `NotificationCenter` (NSWorkspace) observation; removed via
    /// `NotificationCenter.default.removeObserver` — NSWorkspace itself only
    /// exposes the KVO-flavoured removeObserver(_:forKeyPath:).
    private var observer: Any?

    private init() {}

    func start() {
        guard observer == nil else { return }
        // Capture whatever is frontmost right now (launch order race).
        capture(NSWorkspace.shared.frontmostApplication)

        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            // Observer closures are nonisolated; hop to MainActor even though
            // queue is .main (Swift 6 concurrency checking). Strong self is
            // fine: this is a app-lifetime singleton and stop() removes it.
            Task { @MainActor in
                self.capture(app)
            }
        }
    }

    func stop() {
        if let observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            self.observer = nil
        }
    }

    private func capture(_ app: NSRunningApplication?) {
        guard let app,
              let id = app.bundleIdentifier,
              id != Bundle.main.bundleIdentifier
        else { return }
        targetBundleID = id
        targetAppName = app.localizedName
    }
}
