import Foundation
import FoundationModels

/// Snapshot of Apple on-device `SystemLanguageModel` readiness (Foundation Models /
/// Apple Intelligence). Separate from Speech `AssetInventory` locale downloads.
public enum FoundationModelStatus: Equatable, Sendable {
    case available
    case deviceNotEligible
    case appleIntelligenceNotEnabled
    case modelNotReady
    case unavailable(String)

    /// Chinese status line for the main UI (matches the product reference copy).
    public var localizedDescription: String {
        switch self {
        case .available:
            return "Apple Intelligence 模型可用"
        case .deviceNotEligible:
            return "此裝置硬體不支援 Apple Intelligence"
        case .appleIntelligenceNotEnabled:
            return "請至「設定」開啟 Apple Intelligence"
        case .modelNotReady:
            return "模型檔案仍在背景下載或準備中，請稍後再試"
        case .unavailable(let other):
            return "模型暫時無法使用：\(other)"
        }
    }

    public var isReady: Bool {
        if case .available = self { return true }
        return false
    }

    /// What the user must change in Settings when blocked.
    public var userActionHint: String? {
        switch self {
        case .available, .modelNotReady:
            return nil
        case .deviceNotEligible:
            #if os(iOS)
            return "此裝置硬體不支援 Apple Intelligence，無法使用 FoundationModels。"
            #else
            return "此 Mac 硬體不支援 Apple Intelligence，無法使用 FoundationModels。"
            #endif
        case .appleIntelligenceNotEnabled:
            #if os(iOS)
            return "請至「設定 → Apple Intelligence」開啟 Apple Intelligence，並完成任何模型下載。"
            #else
            return "請至「系統設定 → Apple Intelligence（與 Siri）」開啟 Apple Intelligence，並完成任何模型下載。"
            #endif
        case .unavailable:
            #if os(iOS)
            return "請至「設定 → Apple Intelligence」確認已開啟，並稍後再試。"
            #else
            return "請至「系統設定 → Apple Intelligence」確認已開啟，並稍後再試。"
            #endif
        }
    }
}

public struct FoundationModelSmokeResult: Equatable, Sendable {
    public var availability: FoundationModelStatus
    public var waitedSeconds: Int
    public var generationSucceeded: Bool
    public var samplePrompt: String
    public var sampleResponse: String?
    public var errorDescription: String?

    public var summaryLine: String {
        if generationSucceeded {
            let preview = (sampleResponse ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let short = preview.count > 80 ? String(preview.prefix(80)) + "…" : preview
            return "PASS 生成成功：\(short)"
        }
        if let errorDescription {
            return "FAIL 生成失敗：\(errorDescription)"
        }
        if let hint = availability.userActionHint {
            return "BLOCKED：\(hint)"
        }
        if case .modelNotReady = availability {
            return "WAITING：模型仍在準備中（已等待 \(waitedSeconds)s）"
        }
        return "FAIL：\(availability.localizedDescription)"
    }
}

/// Checks / waits on `SystemLanguageModel.default` and runs a minimal generation smoke.
public enum FoundationModelAvailability {
    /// Returns whether the default system language model can be used right now.
    @discardableResult
    public static func checkModelAvailability() -> Bool {
        switch SystemLanguageModel.default.availability {
        case .available:
            return true
        case .unavailable(.deviceNotEligible):
            print("此裝置硬體不支援 Apple Intelligence")
            return false
        case .unavailable(.appleIntelligenceNotEnabled):
            print("請引導使用者至「設定」開啟 Apple Intelligence")
            return false
        case .unavailable(.modelNotReady):
            print("模型檔案仍在背景下載或準備中，請稍後再試")
            return false
        case .unavailable(let other):
            print("模型暫時無法使用：\(other)")
            return false
        }
    }

    /// Typed status for UI binding.
    public static func currentStatus() -> FoundationModelStatus {
        switch SystemLanguageModel.default.availability {
        case .available:
            return .available
        case .unavailable(.deviceNotEligible):
            return .deviceNotEligible
        case .unavailable(.appleIntelligenceNotEnabled):
            return .appleIntelligenceNotEnabled
        case .unavailable(.modelNotReady):
            return .modelNotReady
        case .unavailable(let other):
            return .unavailable(String(describing: other))
        }
    }

    /// Poll while `.modelNotReady`. Touching a session / `prewarm` can nudge system prep.
    /// Permanent blockers (device / Apple Intelligence off) return immediately.
    public static func waitUntilReady(
        timeoutSeconds: Int = 180,
        pollIntervalSeconds: Double = 2.0
    ) async -> (status: FoundationModelStatus, waitedSeconds: Int) {
        let started = Date()
        var status = currentStatus()
        _ = checkModelAvailability()

        while true {
            status = currentStatus()
            switch status {
            case .available:
                return (status, Int(Date().timeIntervalSince(started)))
            case .deviceNotEligible, .appleIntelligenceNotEnabled, .unavailable:
                return (status, Int(Date().timeIntervalSince(started)))
            case .modelNotReady:
                // Nudge the system language model stack; download is OS-managed.
                let session = LanguageModelSession()
                session.prewarm()
                let waited = Int(Date().timeIntervalSince(started))
                if waited >= timeoutSeconds {
                    return (status, waited)
                }
                try? await Task.sleep(for: .seconds(pollIntervalSeconds))
            }
        }
    }

    /// Wait for readiness (if needed), then run a short Chinese prompt through
    /// `LanguageModelSession.respond(to:)`.
    public static func runGenerationSmoke(
        prompt: String = "用一句繁體中文打招呼，不要超過十五個字。",
        timeoutSeconds: Int = 180
    ) async -> FoundationModelSmokeResult {
        let (status, waited) = await waitUntilReady(timeoutSeconds: timeoutSeconds)
        guard status.isReady else {
            return FoundationModelSmokeResult(
                availability: status,
                waitedSeconds: waited,
                generationSucceeded: false,
                samplePrompt: prompt,
                sampleResponse: nil,
                errorDescription: status.userActionHint ?? status.localizedDescription
            )
        }

        do {
            let session = LanguageModelSession()
            session.prewarm()
            let response = try await session.respond(to: prompt)
            let text = response.content
            print("FoundationModels smoke PASS: \(text)")
            return FoundationModelSmokeResult(
                availability: .available,
                waitedSeconds: waited,
                generationSucceeded: true,
                samplePrompt: prompt,
                sampleResponse: text,
                errorDescription: nil
            )
        } catch {
            print("FoundationModels smoke FAIL: \(error)")
            return FoundationModelSmokeResult(
                availability: .available,
                waitedSeconds: waited,
                generationSucceeded: false,
                samplePrompt: prompt,
                sampleResponse: nil,
                errorDescription: error.localizedDescription
            )
        }
    }
}
