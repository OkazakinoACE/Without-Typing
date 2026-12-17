// AccessibilityPermission.swift — 系統權限檢查（輔助使用／輸入監控／麥克風）
// 輔助使用：AXIsProcessTrusted 檢查＋系統提示／設定頁開啟。Without Typing 需要它
// 來合成 ⌘V 與全域快捷鍵監聽。
// 0.1.3：補輸入監控（CGPreflightListenEventAccess／CGRequestListenEventAccess）
// 與麥克風（AVCaptureDevice）的「實際狀態」查詢，給主視窗三顯示用。
import ApplicationServices
import AppKit
import AVFoundation

enum AccessibilityPermission {
    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// Shows the system Accessibility trust prompt when possible.
    @discardableResult
    static func requestTrustPrompt() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    // MARK: 輸入監控（0.1.3）

    /// 輸入監控目前是否已授權（只查不請求；CGPreflight 不彈窗）。
    static var isInputMonitoringGranted: Bool {
        CGPreflightListenEventAccess()
    }

    /// 請求輸入監控（未確定時系統會彈窗；已拒絕時只回傳 false 不彈窗）。
    @discardableResult
    static func requestInputMonitoring() -> Bool {
        CGRequestListenEventAccess()
    }

    // MARK: 麥克風（0.1.3）

    /// 麥克風權限目前狀態（給 UI 三顯示）。不發請求——請求走
    /// RecordingService.requestPermission()（首次使用時才打擾使用者）。
    static var microphoneAuthorizationStatus: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    static func openSystemSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        ]
        for candidate in candidates {
            if let url = URL(string: candidate), NSWorkspace.shared.open(url) {
                return
            }
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 0.1.2：輸入監控（Input Monitoring）設定頁。CGEvent session tap（全域快捷鍵
    /// flagsChanged 監聽）靠這個權限；NSEvent global monitor 則靠輔助使用——兩個
    /// 都要授權，全域快捷鍵才能可靠送達。URL 同輔助使用：新版 settings pane ID
    /// 優先、舊版 preference.security 備援。
    static func openInputMonitoringSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_InputMonitoring",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        ]
        for candidate in candidates {
            if let url = URL(string: candidate), NSWorkspace.shared.open(url) {
                return
            }
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
            NSWorkspace.shared.open(url)
        }
    }
}
