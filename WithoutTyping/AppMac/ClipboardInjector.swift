// ClipboardInjector.swift — 剪貼簿插入器
// 備份剪貼簿 → 寫入辨識結果 → CGEvent 合成 ⌘V → 0.3 秒後還原。
import AppKit
import Carbon.HIToolbox

enum ClipboardInjectResult: Equatable {
    case success
    case emptyText
    case accessibilityDenied
    case eventPostFailed
}

/// Temporarily writes text to the pasteboard, synthesizes ⌘V, then restores
/// the previous pasteboard contents. Requires Accessibility permission for
/// the synthetic keystroke to reach other apps.
final class ClipboardInjector {
    static let shared = ClipboardInjector()
    private init() {}

    /// 備份原剪貼簿 -> 寫入新文字 -> 模擬 Cmd+V 貼上 -> 還原原剪貼簿
    ///
    /// `initialSnapshot` (plan §4): callers that captured a snapshot earlier in
    /// their flow — e.g. the voice-edit path, whose synthetic ⌘C has since
    /// overwritten the clipboard — pass it here so the ORIGINAL contents are
    /// restored after the paste instead of the grab-time contents. A failed
    /// ⌘V restores the snapshot immediately rather than after the 0.3 s delay.
    /// Existing call sites keep byte-for-byte behaviour with `nil`.
    @discardableResult
    func injectText(
        _ text: String,
        requireAccessibility: Bool = true,
        initialSnapshot: PasteboardSnapshot? = nil
    ) -> ClipboardInjectResult {
        guard !text.isEmpty else { return .emptyText }

        if requireAccessibility, !AccessibilityPermission.isTrusted {
            return .accessibilityDenied
        }

        let snapshot = initialSnapshot ?? PasteboardSnapshot.capture()

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        let posted = simulateCommandV()
        if posted {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                snapshot.restore()
            }
        } else {
            snapshot.restore()
        }

        return posted ? .success : .eventPostFailed
    }

    private func simulateCommandV() -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return false }
        let vKeyCode = CGKeyCode(kVK_ANSI_V)

        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false)
        else {
            return false
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }
}
