// RecordingService.swift — 錄音服務（AVAudioRecorder，16kHz 單聲道 PCM）
// 錄出來的 wav 直接符合 Cohere 模型輸入（16kHz mono），不用再轉格式。
// 2026-12-15（Mac 版開工）：新增 macOS 錄音分支——AVAudioRecorder 在 macOS 可用，
// 只是沒有 AVAudioSession；權限改走 AVCaptureDevice.requestAccess（
// TranscriptionSession L1119-1138 的 macOS 分支做法）。iOS 行為完全不變。
import Foundation
#if canImport(AVFAudio) && !os(watchOS) && !os(tvOS)
import AVFoundation
#endif

public final class RecordingService: NSObject {
    public enum RecordingError: LocalizedError {
        case permissionDenied
        case alreadyRecording
        case notRecording
        case unsupportedPlatform
        case startFailed(Error)

        public var errorDescription: String? {
            switch self {
            case .permissionDenied: return "未取得麥克風權限"
            case .alreadyRecording: return "已在錄音中"
            case .notRecording: return "目前沒有在錄音"
            case .unsupportedPlatform: return "此平台不支援錄音"
            case .startFailed(let e): return "開始錄音失敗：\(e.localizedDescription)"
            }
        }
    }

    #if canImport(AVFAudio) && !os(watchOS) && !os(tvOS)
    private var recorder: AVAudioRecorder?
    private var currentURL: URL?
    #endif
    public private(set) var isRecording = false

    public override init() { super.init() }

    #if canImport(AVFAudio) && !os(watchOS) && !os(tvOS)
    /// 麥克風權限。iOS 走 AVAudioApplication；macOS 走 AVCaptureDevice
    /// （hardened runtime 下 TCC 缺授權時 AUHAL 會靜默收零緩衝，不是錯誤——
    ///  所以務必在碰录音设备前先_request。。
    public func requestPermission() async -> Bool {
        #if os(macOS)
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        default:
            return false
        }
        #else
        return await withCheckedContinuation { cont in
            AVAudioApplication.requestRecordPermission { granted in cont.resume(returning: granted) }
        }
        #endif
    }

    // 開始錄音：回傳將寫入的 wav 路徑
    public func startRecording() throws -> URL {
        guard !isRecording else { throw RecordingError.alreadyRecording }
        #if !os(macOS)
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
        } catch {
            throw RecordingError.startFailed(error)
        }
        #endif
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("dictation-\(Int(Date().timeIntervalSince1970)).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: false,
        ]
        do {
            recorder = try AVAudioRecorder(url: url, settings: settings)
        } catch {
            throw RecordingError.startFailed(error)
        }
        guard let recorder, recorder.record() else {
            throw RecordingError.startFailed(NSError(domain: "RecordingService", code: -1, userInfo: [NSLocalizedDescriptionKey: "recorder.record() 回傳 false"]))
        }
        currentURL = url
        isRecording = true
        return url
    }

    // 停止錄音：回傳錄好的 wav 路徑與秒數
    public func stopRecording() throws -> (url: URL, duration: TimeInterval) {
        guard isRecording, let recorder, let url = currentURL else { throw RecordingError.notRecording }
        let duration = recorder.currentTime
        recorder.stop()
        self.recorder = nil
        currentURL = nil
        isRecording = false
        #if !os(macOS)
        try? AVAudioSession.sharedInstance().setActive(false)
        #endif
        return (url, duration)
    }
    #else
    // 其他平台（watchOS/tvOS 等）：無 AVFoundation 錄音，維持不可用。
    public func startRecording() throws -> URL {
        throw RecordingError.unsupportedPlatform
    }
    public func stopRecording() throws -> (url: URL, duration: TimeInterval) {
        throw RecordingError.unsupportedPlatform
    }
    #endif
}