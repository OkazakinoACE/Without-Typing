// FluidAudioASRLoader.swift — Mac 版 FluidAudio 模型載入器（2026-12-15）
// 與 iOS 版（App/DictationView.swift 內的同名 enum）相同邏輯，但獨立一份給
// WithoutTypingMac target 用（App/ 是 iOS target 的 sources，不共用）。
//
// 用法：ModelHub.loadWithRecovery 確保 HF 快取完整（可 resume、可重試）後，
// 執行 load 閉包呼叫 CoherePipeline.loadModels。模型檔執行期下載（約 500MB），
// 不打包進 app。快取路徑慣例：<directory>/cohere-transcribe-2.0-nano/q8/。
import Foundation
import FluidAudio
import WithoutTypingCore

enum FluidAudioASRLoader {
    /// 下載＋載入 Cohere Transcribe 2.0 Nano。
    /// onProgress：非 main actor 的回呼（progressHandler 是 @Sendable），
    /// 呼叫端自己跳 main；nil 表示不顯示進度。
    static func loadModels(
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws -> CoherePipeline.LoadedModels {
        // 模型目錄（2026-12-15 修正）：Mac 版一律走 Application Support，
        // **完全不用 App Group / Group Containers**。實測確認 containerURL 在無
        // entitlement 的 macOS App 上仍回傳非 nil 的 Group Containers 路徑（不可寫），
        // 所以不能用「是否為 nil」判斷——直接用 macOSModelsDirectory。
        let modelDirectory = WithoutTypingAppGroup.macOSModelsDirectory
        // q8 repo 三個 dir 同指 <directory>/cohere-transcribe-2.0-nano/q8/。
        let dir = modelDirectory.appendingPathComponent("cohere-transcribe-2.0-nano/q8", isDirectory: true)
        try FileManager.default.createDirectory(
            at: modelDirectory, withIntermediateDirectories: true)

        let requiredFiles: Set<String> = [
            "cohere_encoder.mlmodelc",
            "cohere_decoder_cache_external_v3.mlmodelc",
            "vocab.json",
        ]

        return try await ModelHub.loadWithRecovery(
            Repo.cohereTranscribe2NanoCoreml,
            directory: modelDirectory,
            requiredFiles: requiredFiles,
            progressHandler: { progress in
                if let onProgress {
                    let pct = Int((progress.fractionCompleted * 100).rounded())
                    switch progress.phase {
                    case .listing:
                        onProgress("列出模型檔案… \(pct)%")
                    case let .downloading(done, total):
                        onProgress("下載中 \(done)/\(total) 檔… \(pct)%")
                    case let .compiling(name):
                        onProgress("編譯 CoreML：\(name) \(pct)%")
                    }
                }
            },
            load: {
                try await CoherePipeline.loadModels(
                    encoderDir: dir,
                    decoderDir: dir,
                    vocabDir: dir,
                    model: .transcribe2Nano)
            })
    }
}

// Mac 版需要自己的 DictationLanguage→Cohere 語言對照（App/DictationView.swift
// 的 extension 在 iOS target，不共用）。
extension DictationLanguage {
    /// nil＝讓 Cohere Transcribe 2.0 自動偵測語言。
    var cohereLanguage: CohereAsrConfig.Language? {
        switch self {
        case .auto: return nil
        case .zh: return .chinese
        case .en: return .english
        case .ja: return .japanese
        }
    }
}