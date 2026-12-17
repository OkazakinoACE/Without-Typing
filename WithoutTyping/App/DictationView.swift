// DictationView.swift — 備案三第一塊：App 內語音聽寫試用
// 流程：錄音 → 停止 → 載入 ASR 模型 → 辨識 → PolishService 潤飾 → 顯示結果
// Realizador（照 ASRProbeView.swift 與 FluidAudio 0.18.6 原始碼）：
//   - 模型型別名稱＝CoherePipeline.LoadedModels
//   - resampleAudioFile 標籤式呼叫：AudioConverter(sampleRate: 16000).resampleAudioFile(url)
//   - loadModels() 已用 ASRProbeView.loadModels() 的實際程式碼補實（原為 fatalError 佔位）
import SwiftUI
import FluidAudio
import WithoutTypingCore

@MainActor
final class DictationViewModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case recording
        case loadingModels(String)
        case transcribing
        case polishing
        case done
        case error(String)
    }

    @Published var phase: Phase = .idle
    @Published var recordedSeconds: TimeInterval = 0
    @Published var rawText: String = ""
    @Published var polishedText: String = ""
    @Published var polishLayer: String = ""
    @Published var timingText: String = ""

    private let recorder = RecordingService()
    private let keeper = AudioSessionKeeper.shared
    private let polishService = PolishService()
    private var models: CoherePipeline.LoadedModels?
    private var recordStart = Date()
    private var currentRequestID: UUID?
    private var stopPollTimer: Timer?

    init() {
        observeKeyboardCommands()
    }

    /// 鍵盤發 Darwin「commandFromKeyboard」→ 叫醒主 App（背景也收得到，因為 keeper 讓 App 活著）。
    /// C 函式指標不能捕捉變數，所以用 observer 指標把 self 帶進去；
    /// DictationViewModel 是 App 層 @StateObject，整個 App 生命週期都在，unretained 安全。
    private func observeKeyboardCommands() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(
            center, observer,
            { _, observer, _, _, _ in
                guard let observer else { return }
                let vm = Unmanaged<DictationViewModel>.fromOpaque(observer).takeUnretainedValue()
                Task { @MainActor in await vm.handleKeyboardCommand() }
            },
            WithoutTypingDarwinNotification.commandFromKeyboard as CFString,
            nil, .deliverImmediately)
    }

    /// 被叫醒後去 App Group 看是「開始」還是「停止」。
    func handleKeyboardCommand() async {
        if let req = DictationShare.takeStartRequest() {
            switch phase {
            case .idle, .done, .error: break
            default: return            // 正在錄或處理中，忽略重複的開始
            }
            currentRequestID = req.requestID
            await start()
            return
        }
        if phase == .recording,
           let stop = DictationShare.takeStopRequest(),
           stop.requestID == currentRequestID {
            await stopAndProcess()
        }
    }

    func toggleRecord() async {
        switch phase {
        case .recording:
            await stopAndProcess()
        case .idle, .done, .error:
            await start()
        default:
            break
        }
    }

    private func start() async {
        let granted = await recorder.requestPermission()
        guard granted else { phase = .error("未取得麥克風權限：請到設定開啟"); return }
        do {
            try keeper.start()            // 已在跑就直接返回；第一次（App 在前景）才真的開麥
            _ = try keeper.beginCapture()
            recordStart = Date()
            phase = .recording
            // 鍵盤流程：每 0.5 秒輪詢 App Group 的停止請求（requestID 對得上才停）
            stopPollTimer?.invalidate()
            stopPollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.phase == .recording,
                          let stop = DictationShare.takeStopRequest(),
                          stop.requestID == self.currentRequestID else { return }
                    self.stopPollTimer?.invalidate()
                    await self.stopAndProcess()
                }
            }
        } catch {
            phase = .error(error.localizedDescription)
        }
    }

    /// 鍵盤經 URL scheme（withouttyping://record?requestId=…）觸發：記住這輪 requestID 後直接開錄。
    func startFromKeyboard(requestId: UUID) async {
        currentRequestID = requestId
        switch phase {
        case .idle, .done, .error:
            break
        default:
            return
        }
        await start()
    }

    private func stopAndProcess() async {
        stopPollTimer?.invalidate()
        stopPollTimer = nil
        do {
            // 只停寫檔，引擎不停——第二輪能在背景直接開錄的關鍵
            guard let url = keeper.endCapture() else {
                phase = .error("沒有進行中的錄音")
                return
            }
            recordedSeconds = Date().timeIntervalSince(recordStart)
            // 模型載過就重用（每輪重載約 2 秒，浪費）
            let loaded: CoherePipeline.LoadedModels
            if let cached = models {
                loaded = cached
            } else {
                phase = .loadingModels("")
                loaded = try await FluidAudioASRLoader.loadModels { [weak self] text in
                    Task { @MainActor in self?.phase = .loadingModels(text) }
                }
                models = loaded
            }
            phase = .transcribing
                        // transcribeLong：35 秒內與 transcribe 完全相同；超過 35 秒自動切段（錄音上限 3 分鐘）
            let samples = try AudioConverter(sampleRate: 16000).resampleAudioFile(url)
            let result = try await CoherePipeline().transcribeLong(
                audio: samples, models: loaded,
                language: DictationLanguage.current.cohereLanguage, transcriptMode: .verbatim)
            rawText = result.text
            timingText = String(
                format: "encoder %.2fs｜decoder %.2fs｜total %.2fs",
                result.encoderSeconds, result.decoderSeconds, result.totalSeconds)
            phase = .polishing
            let polished = await polishService.polish(result.text)
            // 個人詞庫：潤飾後用程式替換，不經 AFM
            let fixed = PersonalDictionary.apply(polished.text, entries: PersonalDictionary.load())
            DictationHistory.append(raw: result.text, final: fixed.text)
            polishedText = fixed.text
            polishLayer = polished.layer.rawValue
            phase = .done
            // 鍵盤流程：把結果寫回 App Group，鍵盤輪詢到就 insertText
            if let rid = currentRequestID {
                DictationShare.publishResult(
                    ResultMessage(requestID: rid, text: fixed.text, rawText: result.text))
            }
        } catch {
            phase = .error("處理失敗：\(error.localizedDescription)")
        }
    }
}

// 載入器：模型下載與載入邏輯集中在這裡。
enum FluidAudioASRLoader {
    /// loadWithRecovery 確保 HF 快取完整後，
    /// load 閉包呼叫 CoherePipeline.loadModels(encoderDir:decoderDir:vocabDir:
    /// model:.transcribe2Nano)。q8 repo 三個 dir 同指
    /// <directory>/cohere-transcribe-2.0-nano/q8/。
    /// onProgress：非 main actor 的回呼（progressHandler 是 @Sendable），
    /// 呼叫端自己跳 main；nil 表示不顯示進度。
    static func loadModels(
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws -> CoherePipeline.LoadedModels {
        let modelDirectory = WithoutTypingAppGroup.sharedModelsDirectory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("FluidAudio/Models", isDirectory: true)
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

struct DictationView: View {
    @ObservedObject var model: DictationViewModel

    init(model: DictationViewModel) {
        self.model = model
    }

    var body: some View {
        Form {
            Section("語音聽寫（試用）") {
                Text("按錄音、說話、再按一次停止：錄音 → 辨識 → 潤飾，一次跑完。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    Task { await model.toggleRecord() }
                } label: {
                    Label(model.phase == .recording ? "停止錄音" : "開始錄音",
                          systemImage: model.phase == .recording ? "stop.circle.fill" : "mic.circle.fill")
                }
                .disabled(model.phase == .loadingModels("")
                          || model.phase == .transcribing
                          || model.phase == .polishing)
                switch model.phase {
                case .recording:
                    Text("錄音中…").foregroundStyle(.red)
                case .loadingModels(let progress):
                    Text(progress.isEmpty ? "載入 ASR 模型中…" : progress)
                case .transcribing:
                    Text("辨識中…（錄了 \(String(format: "%.1f", model.recordedSeconds)) 秒）")
                case .polishing:
                    Text("潤飾中…")
                case .error(let msg):
                    Text(msg).foregroundStyle(.red)
                default:
                    EmptyView()
                }
            }
            if !model.rawText.isEmpty {
                Section("逐字稿（verbatim）") {
                    Text(model.rawText)
                    Text(model.timingText).font(.caption).foregroundStyle(.secondary)
                }
            }
            if !model.polishedText.isEmpty {
                Section("潤飾後（\(model.polishLayer)）") {
                    Text(model.polishedText)
                }
            }
        }
        .navigationTitle("語音聽寫")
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