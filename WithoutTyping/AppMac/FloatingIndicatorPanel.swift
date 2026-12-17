// FloatingIndicatorPanel.swift — 浮動錄音指示面板（Mac 版，2026-12-15 S4）
// 無邊界 NSPanel（borderless、nonactivating、
// floating level、canJoinAllSpaces＋fullScreenAuxiliary），右上角定位、高度向下成長；
// 綁 Mac 版 DictationController（SessionStateMachine 五態）。
//
// 顯示時機：warmingUp／recording／processing 顯示；回 standby／offline 自動隱藏。
import AppKit
import SwiftUI

/// 邊界外浮動 HUD：獨立於主窗口生命週期，熱鍵聽寫時照樣顯示畫面指示。
@MainActor
final class FloatingIndicatorPanel {
    private var panel: NSPanel?
    private var hosting: NSHostingController<DictationIndicatorView>?
    private weak var controller: DictationController?

    /// 綁定 controller（bootstrap 時呼叫一次即可）。
    func attach(controller: DictationController) {
        self.controller = controller
    }

    /// 依 controller 狀態顯示／隱藏（MacAppController 的輪詢每 0.5 秒呼叫）。
    func sync(with controller: DictationController) {
        self.controller = controller
        if shouldShow(controller) {
            show()
            refreshLayout()
        } else {
            hide()
        }
    }

    private func shouldShow(_ controller: DictationController) -> Bool {
        if controller.isPolishing || controller.isTranscribing || controller.isPreparingModels {
            return true
        }
        switch controller.sessionState {
        case .warmingUp, .recording, .processing:
            return true
        case .offline, .standby:
            return false
        }
    }

    private func show() {
        guard let controller else { return }
        if panel == nil {
            let root = DictationIndicatorView(controller: controller)
            let hosting = NSHostingController(rootView: root)
            self.hosting = hosting

            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 336, height: 88),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.contentViewController = hosting
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.hidesOnDeactivate = false
            self.panel = panel
        } else if let hosting {
            hosting.rootView = DictationIndicatorView(controller: controller)
        }

        refreshLayout()
        panel?.orderFrontRegardless()
    }

    /// 依 SwiftUI fitting 高度調整尺寸，錨定「上緣」讓內容往下長。
    func refreshLayout() {
        guard let panel, let hosting else { return }

        hosting.view.layoutSubtreeIfNeeded()
        var fit = hosting.view.fittingSize
        if fit.width < 10 || fit.height < 10 {
            fit = hosting.view.intrinsicContentSize
        }
        let width = max(fit.width, 336)
        let height = min(max(fit.height, 72), 320)

        let topTrailingOrigin: NSPoint
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            // 上緣固定在右上角附近；面板變高時往下延伸。
            let x = visible.maxX - width - 24
            let topY = visible.maxY - 24
            let y = topY - height
            topTrailingOrigin = NSPoint(x: x, y: y)
        } else {
            topTrailingOrigin = panel.frame.origin
        }

        panel.setFrame(NSRect(origin: topTrailingOrigin, size: NSSize(width: width, height: height)), display: true)
        hosting.view.frame = NSRect(origin: .zero, size: NSSize(width: width, height: height))
    }

    private func hide() {
        panel?.orderOut(nil)
    }
}