// HotkeyRecorder.swift — 快捷鍵錄製 UI（0.1.2）
// 「錄製新快捷鍵」流程：進入錄製模式（引擎暫停）→ NSEvent local monitor 抓
// flagsChanged（單修飾鍵）與 keyDown（組合鍵／單一一般鍵）→ Esc 取消 →
// 錄到後走 applyDictationHotkey／applyEditHotkey 驗證，錯誤顯示 lastApplyError。
import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 錄製目標：錄音快捷鍵或語音編輯快捷鍵。
enum HotkeyRecordTarget: String, CaseIterable, Identifiable {
    case dictation
    case edit

    var id: String { rawValue }

    var label: String {
        switch self {
        case .dictation: return "錄音快捷鍵"
        case .edit: return "語音編輯快捷鍵"
        }
    }
}

/// 錄製模式狀態機（與引擎分離，方便測試與顯示）。
@MainActor
@Observable
final class HotkeyRecorder {
    /// 目前是否正在錄製。
    private(set) var isRecording = false
    /// 錄製目標。
    private(set) var target: HotkeyRecordTarget = .dictation
    /// 錄製過程中的提示文字（顯示在 UI）。
    private(set) var hintText = ""

    private var manager: HotkeyManager?
    private var flagsMonitor: Any?
    private var keyMonitor: Any?

    /// 開始錄製指定目標的快捷鍵。會暫停引擎（避免錄到舊快捷鍵時觸發聽寫）。
    func start(target: HotkeyRecordTarget, manager: HotkeyManager) {
        guard !isRecording else { return }
        self.target = target
        self.manager = manager
        isRecording = true
        hintText = "請按下要錄製的快捷鍵（Esc 取消）…"
        manager.setPaused(true)
        installMonitors()
    }

    /// 取消錄製（Esc 或使用者按取消）。恢復引擎。
    func cancel() {
        guard isRecording else { return }
        teardown()
        manager?.setPaused(false)
        manager = nil
    }

    /// 錄製完成後的一次性出口。成功回傳 true。
    @discardableResult
    private func commit(_ spec: HotkeySpec) -> Bool {
        guard let manager else { return false }
        let ok: Bool
        switch target {
        case .dictation:
            ok = manager.applyDictationHotkey(spec)
        case .edit:
            ok = manager.applyEditHotkey(spec)
        }
        if ok, target == .edit {
            // 編輯熱鍵 kind 變更時 applyEditHotkey 會關掉監聽；這裡不自動重開，
            // 由使用者在 UI 上決定（沿用既有守門語意）。
        }
        teardown()
        manager.setPaused(false)
        self.manager = nil
        return ok
    }

    private func installMonitors() {
        // flagsChanged：收單修飾鍵（比對 builtInModifierKeyCodes）。
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleFlagsChanged(event)
            }
            return event
        }
        // keyDown：收組合鍵（有修飾鍵）或單一一般鍵（無修飾鍵）。
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleKeyDown(event)
            }
            // Esc 取消錄製；其他鍵放行（讓系統正常處理）。
            return event
        }
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        guard isRecording else { return }
        // Esc 放開不算；只認內建修飾鍵清單。
        guard HotkeySpec.builtInModifierKeyCodes.contains(event.keyCode) else { return }
        // 按下修飾鍵的瞬間（flag 亮起）才算；放開不算。
        let flag = HotkeyManager.modifierFlag(forKeyCode: UInt32(event.keyCode))
        let pressed = flag.map { event.modifierFlags.contains($0) } ?? false
        guard pressed else { return }
        guard let spec = HotkeySpec.builtInModifier(for: event.keyCode) else { return }
        _ = commit(spec)
    }

    private func handleKeyDown(_ event: NSEvent) {
        guard isRecording else { return }
        // Esc：取消錄製（按下的瞬間就取消，不放行）。
        if UInt32(event.keyCode) == UInt32(kVK_Escape) {
            cancel()
            return
        }
        // 有修飾鍵 → chord；無修飾鍵 → bareKey（0.1.2 新增）。
        let mask = HotkeySpec.carbonMask(from: event.modifierFlags)
        if mask != 0, let spec = HotkeySpec.chord(from: event) {
            _ = commit(spec)
            return
        }
        if mask == 0, let spec = HotkeySpec.bareKey(from: event) {
            _ = commit(spec)
            return
        }
        // 其他鍵（無顯示名稱）忽略。
        hintText = "這個鍵無法錄製，請再試一次（Esc 取消）。"
    }

    private func teardown() {
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
            self.flagsMonitor = nil
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        isRecording = false
        hintText = ""
    }
}