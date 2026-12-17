// AudioSessionKeeper.swift — 第二步 2a：聽寫 session 期間麥克風常駐
// 為什麼：iOS 不准背景 App 重新開麥克風；RecordingService 每輪 setActive(false)，
// 第二輪在背景就開不起來。改成：引擎開了就整段不關，只用 isCapturing 決定寫不寫檔。
import AVFoundation
import WithoutTypingCore

final class AudioSessionKeeper: NSObject {
    static let shared = AudioSessionKeeper()

    /// App Group 心跳（Unix 秒）。鍵盤看「現在 - 心跳 < 3 秒」就當 session 活著。
    static let heartbeatKey = "withouttyping.session-heartbeat"
    private static let sessionStateKey = "withouttyping.session-state"   // 與鍵盤同一個 key

    enum KeeperError: LocalizedError {
        case notRunning, converterUnavailable
        var errorDescription: String? {
            switch self {
            case .notRunning: return "聽寫 session 沒有在跑"
            case .converterUnavailable: return "無法建立 16kHz 轉換器"
            }
        }
    }

    /// 閒置多久自動關（秒）
    var idleTimeout: TimeInterval = 300

    private let engine = AVAudioEngine()
    private let targetFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                             channels: 1, interleaved: true)!
    private let queue = DispatchQueue(label: "withouttyping.audio-keeper")
    private let lock = NSLock()
    // 以下四個欄位跨執行緒（tap 執行緒／心跳 queue／主執行緒），一律在 lock 內讀寫
    private var converter: AVAudioConverter?
    private var file: AVAudioFile?
    private var captureURL: URL?
    private var lastActivity = Date()
    private(set) var isCapturing = false

    private(set) var isRunning = false      // 只在主執行緒改
    private var heartbeatTimer: DispatchSourceTimer?

    private var defaults: UserDefaults? { UserDefaults(suiteName: WithoutTypingAppGroup.identifier) }

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(handleInterruption(_:)),
                                               name: AVAudioSession.interruptionNotification, object: nil)
    }

    // MARK: - session 開關（主執行緒呼叫）

    /// 開 session：只能在主 App 在前景時第一次呼叫成功（iOS 規則）。已在跑就直接返回。
    func start() throws {
        if isRunning { return }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default,
                                options: [.mixWithOthers, .defaultToSpeaker, .allowBluetooth])
        try session.setActive(true)

        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard let conv = AVAudioConverter(from: inFormat, to: targetFormat) else {
            throw KeeperError.converterUnavailable
        }
        lock.lock(); converter = conv; lastActivity = Date(); lock.unlock()

        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { [weak self] buffer, _ in
            self?.write(buffer)          // 平常 isCapturing=false，write 直接丟掉
        }
        engine.prepare()
        try engine.start()
        isRunning = true
        startHeartbeat()
    }

    /// 關 session：閒置逾時、被中斷、或使用者明確結束時呼叫。
    func stop() {
        heartbeatTimer?.cancel(); heartbeatTimer = nil
        lock.lock(); isCapturing = false; file = nil; captureURL = nil; lock.unlock()
        if isRunning {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        isRunning = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        defaults?.removeObject(forKey: Self.heartbeatKey)
        defaults?.set(SessionState.offline.rawValue, forKey: Self.sessionStateKey)
    }

    // MARK: - 單次錄音（引擎不停，只切寫檔開關）

    /// 開始寫檔，回傳 wav 路徑。session 沒在跑就丟 notRunning（呼叫端要先 start）。
    func beginCapture() throws -> URL {
        guard isRunning else { throw KeeperError.notRunning }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("dictation-\(Int(Date().timeIntervalSince1970)).wav")
        let f = try AVAudioFile(forWriting: url, settings: targetFormat.settings,
                                commonFormat: .pcmFormatInt16, interleaved: true)
        lock.lock()
        converter?.reset()
        file = f; captureURL = url; isCapturing = true; lastActivity = Date()
        lock.unlock()
        return url
    }

    /// 停止寫檔，回傳 wav 路徑。**引擎照樣不停**——這就是第二輪能動的關鍵。
    func endCapture() -> URL? {
        lock.lock(); defer { lock.unlock() }
        guard isCapturing else { return nil }
        isCapturing = false
        let url = captureURL
        file = nil            // 釋放 AVAudioFile 時會把 wav 檔頭補完
        captureURL = nil
        lastActivity = Date()
        return url
    }

    // MARK: - 內部

    private func write(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard isCapturing, let file, let converter else { return }
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        if out.frameLength > 0 { try? file.write(from: out) }
    }

    private func startHeartbeat() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 1.0)
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        heartbeatTimer = t
    }

    private func tick() {
        defaults?.set(Date().timeIntervalSince1970, forKey: Self.heartbeatKey)
        lock.lock()
        let idle = !isCapturing && Date().timeIntervalSince(lastActivity) > idleTimeout
        lock.unlock()
        if idle { DispatchQueue.main.async { [weak self] in self?.stop() } }
    }

    @objc private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
        DispatchQueue.main.async { [weak self] in self?.stop() }   // 來電等：session 結束，下次重新叫主 App
    }
}