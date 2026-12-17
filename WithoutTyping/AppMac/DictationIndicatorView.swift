// DictationIndicatorView.swift — 浮動錄音指示內容（Mac 版，2026-12-15 S4）
// 浮動錄音指示內容，綁 Mac 版 DictationController。
//
// 注意：FluidAudio Cohere 沒有串流中間結果（非 Apple Speech），
// 所以不顯示逐字稿——只顯示狀態（聆聽中／辨識中／潤飾中）＋目標 App＋停止按鈕。
import SwiftUI

/// 浮動 HUD：靜態小卡片，錄音中紅點呼吸、處理中顯示進度、完成後由 panel 收回。
struct DictationIndicatorView: View {
    @Bindable var controller: DictationController

    private let cardWidth: CGFloat = 320

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerRow

            if let body = bodyText, !body.isEmpty {
                Text(body)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let footer = controller.statusMessage, !footer.isEmpty {
                Text(footer)
                    .font(.caption2)
                    .foregroundStyle(footerIsWarning ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(3)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: cardWidth, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1)
        )
        .padding(8)
        .animation(.easeOut(duration: 0.2), value: controller.sessionState)
        .animation(.easeOut(duration: 0.2), value: controller.isPolishing)
    }

    // MARK: - 標題列

    private var headerRow: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(headerDotColor)
                    .frame(width: 12, height: 12)
                    .scaleEffect(controller.sessionState == .recording ? 1.0 : 0.85)
                    .animation(
                        controller.sessionState == .recording
                            ? .easeInOut(duration: 0.75).repeatForever(autoreverses: true)
                            : .default,
                        value: controller.sessionState
                    )
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if controller.sessionState == .recording {
                Button {
                    controller.toggleDictation()
                } label: {
                    Image(systemName: "stop.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.small)
            } else if controller.sessionState == .processing || controller.isPolishing {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    // MARK: - 文案

    /// 卡片內文（狀態敘述；無逐字稿，FluidAudio 無串流中間結果）。
    private var bodyText: String? {
        switch controller.sessionState {
        case .warmingUp:
            return controller.modelProgressText ?? "模型準備中…"
        case .recording:
            return "放開快捷鍵或點停止結束；完成後自動貼到前景 App。"
        case .processing:
            if controller.isPolishing { return "潤飾中（保留原話／中英日）——完成後插入。" }
            if controller.isTranscribing { return "辨識中…" }
            return "處理中…"
        case .offline, .standby:
            return nil
        }
    }

    private var title: String {
        if controller.isPolishing { return "潤飾中" }
        switch controller.sessionState {
        case .offline:
            return "Without Typing"
        case .warmingUp:
            return "準備中…"
        case .standby:
            return "Without Typing"
        case .recording:
            return "聆聽中"
        case .processing:
            return controller.isTranscribing ? "辨識中" : "潤飾中"
        }
    }

    private var subtitle: String {
        if let app = controller.recordedTargetAppName, !app.isEmpty {
            return "目標 App：\(app)"
        }
        if controller.sessionState == .recording {
            return controller.hotkeys.triggerMode == .hold
                ? "放開快捷鍵結束" : "再按一次快捷鍵結束"
        }
        return ""
    }

    private var headerDotColor: Color {
        if controller.isPolishing { return .orange.opacity(0.9) }
        if controller.sessionState == .recording { return .red.opacity(0.9) }
        if controller.sessionState == .processing { return .orange.opacity(0.6) }
        return .red.opacity(0.35)
    }

    private var footerIsWarning: Bool {
        guard let msg = controller.statusMessage else { return false }
        return msg.contains("失敗") || msg.contains("未") || msg.contains("無法")
    }
}