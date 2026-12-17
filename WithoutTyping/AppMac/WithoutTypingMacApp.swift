// WithoutTypingMacApp.swift — Mac 版入口（2026-12-15 S4）
// 接上 DictationController：模型下載、錄音（熱鍵為主、按鈕／選單列備用）、
// 權限狀態、最後結果、浮動錄音指示（FloatingIndicatorPanel）、選單列
// （MenuBarExtra）、歷史 UI（HistoryTabView）。
import AppKit
import WithoutTypingCore
import SwiftUI

@main
struct WithoutTypingMacApp: App {
    @State private var controller = DictationController()
    @State private var appModel = MacAppModel()

    var body: some Scene {
        // 主窗口：id "main" 給 MenuBarExtra 的 openWindow 用。
        Window("Without Typing", id: "main") {
            MacRootView(controller: controller, appModel: appModel)
                .onAppear {
                    controller.bootstrap()
                    appModel.attach(controller: controller)
                }
        }
        .defaultSize(width: 560, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

        // 選單列：圖示隨狀態換（mic／mic.fill／wand.and.stars）。
        // 2026-12-15 補強：另備單色 template 小圖示（MenuBarTemplate.imageset，
        // 沿用 iOS 圖示來源縮成剪影）——目前 label 仍用 SF Symbols（隨狀態換比較有意義），
        // template 圖放在 Assets 供需要時取用（例如未來要做自訂狀態圖）。
        MenuBarExtra {
            MenuBarMenu(controller: controller)
        } label: {
            Label("Without Typing", systemImage: controller.menuBarSymbolName)
        }
    }
}

/// 把 ObservableObject 的 @Published 橋接到 @Observable 的 DictationController，
/// 並驅動浮動錄音指示（FloatingIndicatorPanel）。
@MainActor
final class MacAppModel: ObservableObject {
    /// 浮動錄音指示面板（warmingUp／recording／processing 顯示，其餘隱藏）。
    let indicator = FloatingIndicatorPanel()
    private var controller: DictationController?
    private var pollTimer: Timer?

    func attach(controller: DictationController) {
        self.controller = controller
        indicator.attach(controller: controller)
        guard pollTimer == nil else { return }
        // 每 0.5 秒把 controller 狀態同步到 UI＋HUD（下一輪再改 Observation 直綁）。
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.syncIfNeeded() }
        }
    }

    func syncIfNeeded() {
        guard let controller else { return }
        indicator.sync(with: controller)
    }
}

// 標記：MacAppModel 只負責 HUD 同步；主窗口內容直接綁 @Observable 的 controller。

struct MacRootView: View {
    @Bindable var controller: DictationController
    @ObservedObject var appModel: MacAppModel

    /// 歷史「載入編輯」：填入編輯區的文字。
    @State private var editDraft = ""
    @State private var editRecordID: UUID?
    @State private var historyExpanded = false

    /// 快捷鍵錄製（0.1.2）。
    @State private var recorder = HotkeyRecorder()
    @State private var recordTarget: HotkeyRecordTarget = .dictation

    var body: some View {
        VStack(spacing: 20) {
            // 標題列
            HStack {
                Image(systemName: "mic.fill")
                    .resizable()
                    .frame(width: 36, height: 36)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading) {
                    Text("Without Typing for Mac")
                        .font(.title2)
                        .fontWeight(.semibold)
                    Text("快捷鍵→錄音→辨識→貼上")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            // 模型區
            GroupBox("模型（Cohere Transcribe 2.0 Nano，約 500MB）") {
                HStack {
                    Button("下載＋載入模型") {
                        Task { await controller.prepareModels() }
                    }
                    .disabled(controller.isPreparingModels)
                    if let p = controller.modelProgressText {
                        Text(p).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(4)
            }

            // 錄音區
            GroupBox("聽寫") {
                HStack {
                    Button {
                        controller.toggleDictation()
                    } label: {
                        Label(
                            controller.sessionState == .recording ? "停止" : "開始聽寫",
                            systemImage: controller.sessionState == .recording
                                ? "stop.circle.fill" : "mic.circle.fill")
                    }
                    Text("狀態：\(statusText)")
                        .font(.callout)
                    if let app = controller.recordedTargetAppName, !app.isEmpty {
                        Text("目標：\(app)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(4)
                if let msg = controller.statusMessage {
                    Text(msg).font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            // 快捷鍵區（0.1.2：自訂快捷鍵＋錄製 UI）
            GroupBox("快捷鍵") {
                VStack(alignment: .leading, spacing: 8) {
                    // 錄音快捷鍵
                    HStack {
                        Text("錄音快捷鍵：")
                        Text(controller.hotkeys.dictationHotkey.displayName)
                            .fontWeight(.medium)
                        Text("（\(triggerModeHint)）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    HStack {
                        Text("觸發方式")
                        Picker("觸發方式", selection: Bindable(controller.hotkeys).triggerMode) {
                            Text("按住說話放開貼上").tag(HotkeyTriggerMode.hold)
                            Text("按一下開始再按一下停止").tag(HotkeyTriggerMode.toggle)
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        Spacer()
                        Button("還原預設") {
                            // 0.1.3：預設觸發方式＝toggle（DictationTogglePolicy.defaultTriggerModeRaw）。
                            controller.hotkeys.triggerMode = HotkeyTriggerMode(
                                rawValue: DictationTogglePolicy.defaultTriggerModeRaw) ?? .toggle
                            controller.hotkeys.applyDictationHotkey(HotkeySpec.defaultDictation)
                        }
                    }
                    HStack {
                        Picker("錄製目標", selection: $recordTarget) {
                            ForEach(HotkeyRecordTarget.allCases) { target in
                                Text(target.label).tag(target)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .disabled(recorder.isRecording)
                        Button(recorder.isRecording ? "錄製中…" : "錄製新快捷鍵") {
                            controller.hotkeys.lastApplyError = nil
                            recorder.start(target: recordTarget, manager: controller.hotkeys)
                        }
                        .disabled(recorder.isRecording)
                        if recorder.isRecording {
                            Text(recorder.hintText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("取消") { recorder.cancel() }
                        }
                        Spacer()
                    }
                    // 語音編輯快捷鍵
                    HStack {
                        Text("語音編輯快捷鍵：")
                        Text(controller.hotkeys.editHotkey.displayName)
                            .fontWeight(.medium)
                        Toggle("監聽", isOn: Bindable(controller.hotkeys).editListeningEnabled)
                            .toggleStyle(.checkbox)
                        Button("錄製") {
                            controller.hotkeys.lastApplyError = nil
                            recorder.start(target: .edit, manager: controller.hotkeys)
                        }
                        .disabled(recorder.isRecording)
                        Spacer()
                    }
                    if let err = controller.hotkeys.lastApplyError, !err.isEmpty {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    Text(controller.hotkeys.healthSummary)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    // 0.1.3 任務 4：快捷鍵衝突排解提示（全域監聽只能聽、
                    // 不能攔修飾鍵——只能請使用者去佔用的 App 那邊改）。
                    Text("若按下快捷鍵時其他 App 也有反應，代表該 App 佔用同一組鍵——請到那個 App 的設定改掉它的快捷鍵，或在這裡換一個鍵。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(4)
            }

            // 權限區（0.1.3：三顯示＋自動重掛＋移除重加提示）
            GroupBox("權限") {
                VStack(alignment: .leading, spacing: 6) {
                    // 輔助使用
                    HStack {
                        Text("輔助使用（貼上＋全域快捷鍵）：")
                        Text(controller.accessibilityTrusted ? "✓ 已授權" : "✗ 未授權")
                            .foregroundStyle(controller.accessibilityTrusted ? .green : .red)
                        if !controller.accessibilityTrusted {
                            Button("開啟系統設定") {
                                AccessibilityPermission.openSystemSettings()
                            }
                        }
                        Spacer()
                    }
                    // 輸入監控
                    HStack {
                        Text("輸入監控（全域快捷鍵監聽）：")
                        Text(controller.inputMonitoringGranted ? "✓ 已授權" : "✗ 未授權")
                            .foregroundStyle(controller.inputMonitoringGranted ? .green : .red)
                        if !controller.inputMonitoringGranted {
                            Button("開啟系統設定") {
                                AccessibilityPermission.openInputMonitoringSettings()
                            }
                        }
                        Spacer()
                    }
                    // 麥克風
                    HStack {
                        Text("麥克風（錄音）：")
                        Text(microphoneStatusText)
                            .foregroundStyle(microphoneStatusColor)
                        if controller.microphoneStatus == .denied || controller.microphoneStatus == .restricted {
                            Button("開啟系統設定") {
                                AccessibilityPermission.openSystemSettings()
                            }
                        }
                        Spacer()
                    }
                    // 重新檢查（與自動重查同一條路）
                    HStack {
                        Button("重新檢查") {
                            controller.refreshAccessibilityStatus()
                        }
                        Spacer()
                    }
                    // 移除重加提示（任一權限未授權時顯示）
                    if controller.hasMissingPermission {
                        Text("若系統設定裡已打開仍顯示未授權，請在清單中選 Without Typing 按「−」移除，再重新加入，然後重開 App。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                .padding(4)
            }

            // 編輯區（歷史「載入編輯」用；存回走 DictationHistory.updatePolished）
            GroupBox("編輯區") {
                VStack(alignment: .leading, spacing: 6) {
                    TextEditor(text: $editDraft)
                        .font(.callout)
                        .frame(minHeight: 60, maxHeight: 120)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(.quaternary, lineWidth: 1)
                        )
                    HStack {
                        Button("存回歷史") {
                            if let id = editRecordID {
                                controller.updateHistoryPolished(id: id, final: editDraft)
                                controller.statusMessage = "已存回歷史紀錄。"
                            } else {
                                controller.statusMessage = "尚未載入歷史紀錄，無從存回。"
                            }
                        }
                        .disabled(editRecordID == nil || editDraft.isEmpty)
                        Button("複製") {
                            guard !editDraft.isEmpty else { return }
                            let pb = NSPasteboard.general
                            pb.clearContents()
                            pb.setString(editDraft, forType: .string)
                            controller.statusMessage = "已複製到剪貼簿。"
                        }
                        .disabled(editDraft.isEmpty)
                        Spacer()
                    }
                }
                .padding(4)
            }

            // 最後結果
            GroupBox("最後結果") {
                VStack(alignment: .leading, spacing: 4) {
                    if controller.lastFinalText.isEmpty {
                        Text("（尚無）").foregroundStyle(.secondary)
                    } else {
                        Text(controller.lastFinalText)
                            .textSelection(.enabled)
                        if let layer = controller.lastPolishLayer {
                            Text("潤飾層：\(layer)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }

            // 歷史區（MAC_PARITY #14：收起式 DisclosureGroup，可滾動避免撐爆窗口）
            Divider()
            DisclosureGroup(isExpanded: $historyExpanded) {
                HistoryTabView(controller: controller) { record in
                    editRecordID = record.id
                    editDraft = record.final
                }
            } label: {
                HStack(spacing: 6) {
                    Text("歷史")
                        .font(.headline)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(maxHeight: historyExpanded ? 340 : nil)

            Spacer()
        }
        .padding(24)
        .frame(minWidth: 480, minHeight: 420)
    }

    private var statusText: String {
        var state = controller.sessionState.rawValue
        if controller.isPreparingModels { state = "模型下載／載入中" }
        else if controller.isTranscribing { state = "辨識中" }
        else if controller.isPolishing { state = "潤飾中" }
        return state
    }

    /// 0.1.3：麥克風權限狀態文字（權限區三顯示用）。
    private var microphoneStatusText: String {
        switch controller.microphoneStatus {
        case .authorized: return "✓ 已授權"
        case .denied: return "✗ 已拒絕"
        case .restricted: return "✗ 受限"
        case .notDetermined: return "△ 尚未決定（首次錄音時會提問）"
        @unknown default: return "△ 未知"
        }
    }

    private var microphoneStatusColor: Color {
        switch controller.microphoneStatus {
        case .authorized: return .green
        default: return .orange
        }
    }

    /// 觸發方式的簡短說明（快捷鍵列上用）。
    private var triggerModeHint: String {
        controller.hotkeys.triggerMode == .hold
            ? "按住→放開插入" : "按一下開始／再按插入"
    }
}