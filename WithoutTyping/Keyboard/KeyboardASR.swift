import Foundation
import FluidAudio
import WithoutTypingCore

/// 鍵盤擴充內的 ASR。模型由主 App 下載到 App Group，鍵盤只讀、不下載。
/// 鍵盤記憶體上限約 177MB；CoreML 權重是檔案映射、ANE 記憶體不計入，但 Cohere 沒人實測過，
/// 所以每次都把記憶體數字顯示在狀態列，真機測時直接看。
final class KeyboardASR {
    static let shared = KeyboardASR()
    private var models: CoherePipeline.LoadedModels?

    enum KBError: LocalizedError {
        case noModels
        var errorDescription: String? { "模型還沒準備好：請先打開 Without Typing 主 App 一次（需要網路）" }
    }

    static var modelDir: URL? {
        WithoutTypingAppGroup.sharedModelsDirectory?
            .appendingPathComponent("cohere-transcribe-2.0-nano/q8", isDirectory: true)
    }

    var modelsReady: Bool {
        guard let dir = Self.modelDir else { return false }
        let fm = FileManager.default
        return ["cohere_encoder.mlmodelc", "cohere_decoder_cache_external_v3.mlmodelc", "vocab.json"]
            .allSatisfy { fm.fileExists(atPath: dir.appendingPathComponent($0).path) }
    }

    /// 回傳文字、載入秒數（已載入過＝0）、辨識秒數
    func transcribe(_ samples: [Float]) async throws -> (text: String, loadSec: Double, asrSec: Double) {
        var loadSec = 0.0
        if models == nil {
            guard modelsReady, let dir = Self.modelDir else { throw KBError.noModels }
            let t0 = Date()
            models = try await CoherePipeline.loadModels(
                encoderDir: dir, decoderDir: dir, vocabDir: dir, model: .transcribe2Nano)
            loadSec = Date().timeIntervalSince(t0)
        }
        guard let models else { throw KBError.noModels }
        let t1 = Date()
        // transcribeLong：35 秒內與 transcribe 完全相同；超過 35 秒自動切段（錄音上限 3 分鐘）
        let r = try await CoherePipeline().transcribeLong(
            audio: samples, models: models,
            language: DictationLanguage.current.cohereLanguage, transcriptMode: .verbatim)
        return (r.text, loadSec, Date().timeIntervalSince(t1))
    }
}

extension DictationLanguage {
    /// nil＝讓 Cohere Transcribe 2.0 自動偵測語言（<|unklang|>）
    var cohereLanguage: CohereAsrConfig.Language? {
        switch self {
        case .auto: return nil
        case .zh: return .chinese
        case .en: return .english
        case .ja: return .japanese
        }
    }
}