// MenuBarMenu.swift — 選單列內容（Mac 版，2026-12-15 S4，MAC_PARITY #15）
// 選單列內容：Start/Stop Dictation、Open 主窗口、
// Accessibility…、Quit；圖示隨狀態換（mic／mic.fill／wand.and.stars，
// 邏輯在 DictationController.menuBarSymbolName）。
import SwiftUI

struct MenuBarMenu: View {
    @Bindable var controller: DictationController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // 0.1.3：第一項直接顯示目前是否在錄音（Stop Dictation＝錄音中）。
        Button(controller.sessionState == .recording ? "Stop Dictation" : "Start Dictation") {
            controller.toggleDictation()
        }
        .disabled(
            controller.sessionState == .warmingUp
                || controller.isTranscribing
                || controller.isPolishing
                || controller.isPreparingModels
        )

        if controller.sessionState == .recording {
            Text("● 錄音中")
                .foregroundStyle(.red)
                .font(.headline)
        }

        Button("Copy Last Result") {
            controller.copyLastResult()
        }
        .disabled(controller.lastFinalText.isEmpty || controller.isPolishing)

        Divider()

        Button("Open Without Typing") {
            controller.showMainWindow()
            openWindow(id: "main")
        }

        Button("Accessibility…") {
            controller.showMainWindow()
            openWindow(id: "main")
            controller.openAccessibilitySettings()
        }

        Divider()

        Button("Quit Without Typing") {
            NSApplication.shared.terminate(nil)
        }
    }
}