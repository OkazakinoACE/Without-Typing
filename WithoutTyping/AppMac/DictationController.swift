// DictationController.swift — Mac 版聽寫編排層（最小可用版，2026-12-15）
// 管線：快捷鍵 → 錄音（RecordingService，macOS 分支）→ FluidAudio Cohere 辨識
//       → PolishService 潤飾（learningHints＋App 語氣 extraHints）→ 個人詞庫
//       → DictationHistory → ClipboardInjector 合成 ⌘V 貼到前景 App。
//
// 結構參考既有 DictationController 的編排（hotkeyChain 串行防競態、
// dirty-tap 取消、stop-after-prepare），但底層全換 WithoutTypingCore：
//   - 狀態機：SessionStateMachine 五態（offline/warmingUp/standby/recording/processing）
//   - 防舊結果：ProcessingGate（UUID 世代記號）
//   - 模型：FluidAudioASRLoader（loadWithRecovery，下載中回報 warmingUp＋進度）
//   - 潤飾：PolishService.polish(_:learningHints:extraHints:)＋PersonalDictionary.apply
//
// S4（2026-12-15）已補：浮動錄音指示（FloatingIndicatorPanel）、選單列（MenuBarExtra）、
// 歷史 UI（HistoryTabView）、依 App 語氣接線（AppToneResolver→extraHints）。
// 仍未做：語音編輯。
import AppKit
import AVFoundation
import Carbon.HIToolbox
import FluidAudio
import WithoutTypingCore
import Observation

@MainActor
@Observable
final class DictationController {
    // MARK: 依賴

    private let recorder = RecordingService()
    private let polishService = PolishService()
    /// 學習記憶（修正記憶＋自訂詞彙，給潤飾當 hints）。
    let learning = LearningMemoryStore()
    /// 前景 App 追蹤（開始聽寫前先取目標 bundleID，貼上時才不會丟）。
    private let tracker = FrontmostAppTracker.shared
    /// 快捷鍵引擎（全 App 共用單例）。
    let hotkeys = HotkeyManager.shared

    // MARK: 狀態（SessionStateMachine 五態）

    private(set) var sessionState: SessionState = .offline
    private(set) var modelProgressText: String?
    private(set) var isTranscribing = false
    private(set) var isPolishing = false
    private(set) var isPreparingModels = false
    var statusMessage: String?
    var lastRawText = ""
    var lastFinalText = ""
    var lastPolishLayer: String?

    /// 本輪辨識／潤飾的世代記號：取消或換輪後，舊的非同步結果一律丟棄。
    private let gate = ProcessingGate()
    private var currentToken: UUID?

    // MARK: 熱鍵接線狀態

    /// 快捷鍵回呼全部丟到串行鏈：避免 start 進行中的放開（release）
    /// 插隊跑到 stop 造成卡死（hotkeyChain，串行结构）。
    private var hotkeyChain: Task<Void, Never>?
    /// dirty-tap：按住快捷鍵期間打了其他鍵（例如 ⌘C）＝快捷鍵誤觸，放開時丟棄。
    private var holdGestureCancelled = false
    /// stop 在 start 完成前就到了：等準備完成（模型載入）後自動停。
    private var stopAfterPrepare = false

    /// 本輪開始聽寫時的前景 App（App 語氣提示用）。
    private var recordedTargetBundleID: String?

    // MARK: 模型

    private var loadedModels: CoherePipeline.LoadedModels?

    /// 模型快取父目錄（2026-12-15 修正）：Mac 版一律走 Application Support，
    /// **完全不用 App Group / Group Containers**。實測確認 containerURL 在無
    /// entitlement 的 macOS App 上仍回傳非 nil 的 Group Containers 路徑（不可寫），
    /// 所以不能用「是否為 nil」判斷——直接用 macOSModelsDirectory。
    private var modelDirectory: URL {
        WithoutTypingAppGroup.macOSModelsDirectory
    }

    private static let autoLoadModelsKey = "withouttyping.mac.autoLoadModels"
    /// App 啟動時自動預載模型（首次使用要下載約 500MB）。
    var autoLoadModels: Bool {
        get { CoreStorage.defaults.bool(forKey: Self.autoLoadModelsKey) }
        set { CoreStorage.defaults.set(newValue, forKey: Self.autoLoadModelsKey) }
    }

    // MARK: 生命週期

    private var didBootstrap = false
    private var didRequestMicPermission = false

    func bootstrap() {
        guard !didBootstrap else { return }
        didBootstrap = true

        // 快捷鍵回呼：全部進串行鏈（防 start 中放開的競態）。
        hotkeys.onHoldBegan = { [weak self] in
            self?.enqueueHotkey { await self?.handleHotkeyBegan() }
        }
        hotkeys.onHoldEnded = { [weak self] in
            self?.enqueueHotkey { await self?.handleHotkeyEnded() }
        }
        hotkeys.onHoldCancelled = { [weak self] in
            Task { @MainActor in self?.handleHotkeyCancelled() }
        }
        // 0.1.3 任務 4：toggle 模式（預設）——按一次開始、再按一次停止。
        // 進串行鏈，與 hold 路徑共用同一條 hotkeyChain（防競態）。
        hotkeys.onToggle = { [weak self] in
            self?.enqueueHotkey { await self?.handleHotkeyToggle() }
        }

        tracker.start()
        // 0.1.3 任務 4：Esc 取消監聽（只攔錄音中的 Esc，其他放行）。
        installEscapeMonitors()
        // 0.1.3：啟動即做權限自檢（帶 prompt）＋每 2 秒重查，授權後自動重掛監聽。
        startPermissionWatcher()
        refreshAccessibilityStatus()
        hotkeys.setEnabled(true)
        hotkeys.refreshRegistration()
        publishHotkeyHealth()

        // 前景 App 切換時刷新輔助使用狀態（使用者可能去系統設定授權了）。
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshAccessibilityStatus()
                self?.publishHotkeyHealth()
            }
        }
    }

    // MARK: 模型下載／載入

    /// 手動（或自動）下載＋載入 Cohere 模型。下載中狀態進 warmingUp。
    func prepareModels() async {
        guard !isPreparingModels else { return }
        isPreparingModels = true
        defer { isPreparingModels = false }

        // 已載入就直接返回。
        if loadedModels != nil { return }

        modelProgressText = "模型準備中…"
        // 若目前不在錄音／處理，先進 warmingUp 顯示進度。
        if sessionState == .offline || sessionState == .standby {
            transition(to: .warmingUp)
        }

        do {
            let models = try await FluidAudioASRLoader.loadModels { [weak self] text in
                let line = text
                Task { @MainActor in self?.modelProgressText = line }
            }
            loadedModels = models
            modelProgressText = nil
            // 模型就緒：回 standby（或保持目前狀態）。
            if sessionState == .warmingUp {
                transition(to: .standby)
            }
        } catch {
            modelProgressText = nil
            // 2026-12-15：錯誤訊息顯示實際路徑與原因，不要只顯示 offline。
            let dirPath = WithoutTypingAppGroup.macOSModelsDirectory.path
            statusMessage = "模型下載／載入失敗：\(error.localizedDescription)（目錄：\(dirPath)）"
            if sessionState == .warmingUp {
                transition(to: .offline)
            }
        }
    }

    // MARK: 熱鍵處理

    private func handleHotkeyBegan() async {
        guard sessionState == .offline || sessionState == .standby else { return }
        holdGestureCancelled = false
        stopAfterPrepare = false
        await startDictation()
        // start 進行中就收到放開（或取消）：照樣停。
        if holdGestureCancelled {
            holdGestureCancelled = false
            if sessionState == .recording {
                await stopDictation()
            }
            return
        }
        if stopAfterPrepare {
            stopAfterPrepare = false
            if sessionState == .recording {
                await stopDictation()
            }
        }
    }

    private func handleHotkeyEnded() async {
        switch sessionState {
        case .recording:
            await stopDictation()
        case .warmingUp:
            // 模型還在載入：標記「準備好後自動停」。
            stopAfterPrepare = true
        default:
            break
        }
    }

    private func handleHotkeyCancelled() {
        holdGestureCancelled = true
        stopAfterPrepare = true
    }

    /// 0.1.3 任務 4：toggle 路徑（預設觸發方式）——按一下開始、再按一下停止。
    /// - recording：停止（走 stopDictation 正常辨識流程；不進 dirty-tap 分支，
    ///   toggle 的 dirty 判定已在 HotkeyManager 引擎端擋掉）。
    /// - offline／standby：開始。
    /// - warmingUp：模型載入中，等準備好再說（不動作）。
    /// - processing：辨識／潤飾進行中，不動作（避免重入）。
    private func handleHotkeyToggle() async {
        switch sessionState {
        case .recording:
            await stopDictation()
        case .offline, .standby:
            holdGestureCancelled = false
            stopAfterPrepare = false
            await startDictation()
        default:
            break
        }
    }

    // MARK: Esc 取消（0.1.3 任務 4）

    /// 全域 Esc 監聽：只在「Without Typing 正在錄音」時攔截 Esc＝取消本輪
    /// （不辨識、不貼上）；其他狀態一律放行、不干擾一般輸入。
    /// 判定核心＝Core 純函式 DictationTogglePolicy.shouldInterceptEscape
    /// （DictationTogglePolicyTests ④覆蓋）。
    ///
    /// 兩個 monitor：
    /// - global：Without Typing 不在前景時（例如其他 App 內錄音）的 Esc。
    ///   ⚠️ 全域 monitor 只能「看」不能「吃」事件，Esc 仍會傳給前景 App——
    ///   但錄音中目標 App 收到的 Esc 對聽寫流程無害（我們這端取消即可）。
    /// - local：Without Typing 自己在前景時（主視窗／HUD）的 Esc，可真正攔掉。
    private var escapeGlobalMonitor: Any?
    private var escapeLocalMonitor: Any?

    /// 安裝 Esc 監聽（bootstrap 呼叫一次；引擎重掛不需要重裝——
    /// 這監聽獨立於 HotkeyManager 的三引擎）。
    func installEscapeMonitors() {
        guard escapeGlobalMonitor == nil, escapeLocalMonitor == nil else { return }
        // local：Without Typing 自己在前景時（主視窗／HUD）——可真正吃掉 Esc。
        escapeLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleEscapeEvent(event)
            }
            // 錄音中＋Esc＝取消：回傳 nil 吃掉事件；其他一律放行。
            return self?.consumeEscapeIfRecording(event) == true ? nil : event
        }
        // global：Without Typing 非前景時（在其他 App 內錄音）——只能看、
        // 不能吞，但取消動作在我們這端照樣生效。
        escapeGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleGlobalEscapeEvent(event)
            }
        }
    }

    /// local monitor 用：要不要吃掉這個事件（只在攔截條件成立時）。
    private func consumeEscapeIfRecording(_ event: NSEvent) -> Bool {
        guard UInt32(event.keyCode) == UInt32(kVK_Escape) else { return false }
        return DictationTogglePolicy.shouldInterceptEscape(
            isFrontmostApp: NSApp.isActive, isRecording: sessionState == .recording)
    }

    /// local monitor 回呼：Without Typing 在前景，前景判定＝NSApp.isActive。
    private func handleEscapeEvent(_ event: NSEvent) {
        guard UInt32(event.keyCode) == UInt32(kVK_Escape) else { return }
        guard DictationTogglePolicy.shouldInterceptEscape(
            isFrontmostApp: NSApp.isActive, isRecording: sessionState == .recording) else { return }
        cancelRecording()
    }

    /// global monitor 回呼：送達時 Without Typing 必非前景（AppKit 語意），
    /// 但仍在其他 App 內錄音（HUD 常駐）＝要攔。
    private func handleGlobalEscapeEvent(_ event: NSEvent) {
        guard UInt32(event.keyCode) == UInt32(kVK_Escape) else { return }
        guard sessionState == .recording else { return }
        cancelRecording()
    }

    /// 取消本輪錄音（Esc 路徑）：標記 dirty 後走 stopDictation 的
    /// holdGestureCancelled 分支＝丟棄、不辨識、不貼上、回 standby。
    private func cancelRecording() {
        guard sessionState == .recording else { return }
        holdGestureCancelled = true
        Task { await stopDictation() }
    }

    // MARK: 聽寫主流程

    /// 開始聽寫：取目標 App → 權限 → （模型）→ 錄音。
    private func startDictation() async {
        statusMessage = nil
        lastRawText = ""
        lastFinalText = ""
        lastPolishLayer = nil
        gate.cancel()
        currentToken = nil

        // 先取目標 bundleID（開始前記，貼上時才不會丟；語氣提示也用它）。
        recordedTargetBundleID = tracker.targetBundleID
        recordedTargetAppName = tracker.targetAppName

        // 麥克風權限（首次才 request）。
        if !didRequestMicPermission {
            didRequestMicPermission = true
            let granted = await recorder.requestPermission()
            guard granted else {
                statusMessage = "未取得麥克風權限：請到「系統設定 → 隱私權與安全性 → 麥克風」開啟 Without Typing。"
                return
            }
        }

        // 模型：沒載過就先下載／載入（warmingUp 顯示進度）。
        if loadedModels == nil {
            await prepareModels()
            guard loadedModels != nil else { return }
        }

        // offline → recording（按鍵＝明確錄音指令，跳過 standby 暖機是設計內的）。
        guard let next = SessionStateMachine.transition(from: sessionState, to: .recording) else {
            statusMessage = "目前狀態（\(sessionState.rawValue)）無法開始錄音。"
            return
        }
        sessionState = next

        do {
            _ = try recorder.startRecording()
            currentToken = gate.begin()
            statusMessage = "聆聽中…"
        } catch {
            transition(to: .offline)
            statusMessage = "開始錄音失敗：\(error.localizedDescription)"
        }
    }

    /// 停止聽寫：停錄音 → 辨識 → 潤飾 → 詞庫 → 歷史 → 貼上。
    private func stopDictation() async {
        guard sessionState == .recording else { return }

        // recording → processing。
        guard let next = SessionStateMachine.transition(from: sessionState, to: .processing) else {
            transition(to: .offline)
            return
        }
        sessionState = next

        let token = currentToken ?? gate.begin()
        currentToken = token

        // 若是 dirty-tap 誤觸：丟棄，不辨識不貼上。
        if holdGestureCancelled {
            holdGestureCancelled = false
            do { _ = try recorder.stopRecording() } catch { }
            gate.cancel()
            currentToken = nil
            transition(to: .standby)
            statusMessage = nil
            return
        }

        let wavURL: URL
        do {
            (wavURL, _) = try recorder.stopRecording()
        } catch {
            gate.cancel()
            currentToken = nil
            transition(to: .offline)
            statusMessage = "停止錄音失敗：\(error.localizedDescription)"
            return
        }

        isTranscribing = true
        statusMessage = "辨識中…"
        defer { isTranscribing = false }

        guard let models = loadedModels else {
            gate.cancel()
            currentToken = nil
            transition(to: .offline)
            statusMessage = "模型尚未載入，請先下載模型。"
            return
        }

        // 辨識（16kHz mono wav 直接符合 Cohere 輸入；transcribeLong 自動切段）。
        let rawText: String
        do {
            let samples = try AudioConverter(sampleRate: 16000).resampleAudioFile(wavURL)
            let result = try await CoherePipeline().transcribeLong(
                audio: samples,
                models: models,
                language: DictationLanguage.current.cohereLanguage,
                transcriptMode: .verbatim)
            rawText = result.text
        } catch {
            gate.cancel()
            currentToken = nil
            transition(to: .offline)
            statusMessage = "辨識失敗：\(error.localizedDescription)"
            return
        }

        // 世代記號檢查：若已被取消（使用者又按了快捷鍵），丟棄結果。
        guard ProcessingToken.isCurrent(token, current: currentToken) else { return }

        lastRawText = rawText
        guard !PolishService.isDictationEmpty(rawText) else {
            statusMessage = "沒有聽到內容。"
            transition(to: .standby)
            return
        }

        // 潤飾。
        isPolishing = true
        statusMessage = "潤飾中…"
        let learningHints: [String] = {
            let block = learning.promptConstraintsBlock()
            return block.isEmpty ? [] : [block]
        }()
        // S4：App 語氣提示——開始錄音時記下的目標 bundleID
        // 經 AppToneResolver.promptHint 轉成一行提示，走 PolishService 的 extraHints 入口。
        let extraHints: [String] = {
            let hint = appToneHint
            return hint.isEmpty ? [] : [hint]
        }()
        let polished = await polishService.polish(
            rawText, learningHints: learningHints, extraHints: extraHints)
        isPolishing = false

        guard ProcessingToken.isCurrent(token, current: currentToken) else { return }

        // 個人詞庫（確定性替換）。
        let fixed = PersonalDictionary.apply(polished.text, entries: PersonalDictionary.load())

        // 寫歷史。
        DictationHistory.append(raw: rawText, final: fixed.text, usedModel: polished.layer == .main)

        lastFinalText = fixed.text
        lastPolishLayer = polished.layer.rawValue

        // 貼到前景 App。
        pasteToForeground(fixed.text)

        gate.cancel()
        currentToken = nil
        transition(to: .standby)
        statusMessage = "完成（\(polished.layer.rawValue)）。"
    }

    // MARK: 貼上

    private func pasteToForeground(_ text: String) {
        guard !text.isEmpty else { return }
        guard AccessibilityPermission.isTrusted else {
            // 沒輔助使用：寫到剪貼簿讓使用者手動貼。
            writeClipboard(text)
            statusMessage = "未開輔助使用，無法自動貼上。文字已複製到剪貼簿，請手動 ⌘V。"
            return
        }
        // 短暫延遲讓焦點回到目標 App。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self else { return }
            switch ClipboardInjector.shared.injectText(text) {
            case .success:
                self.statusMessage = "已貼到前景 App（剪貼簿已還原）。"
            case .accessibilityDenied:
                self.writeClipboard(text)
                self.statusMessage = "輔助使用被拒，文字已複製到剪貼簿。"
            case .eventPostFailed:
                self.writeClipboard(text)
                self.statusMessage = "無法合成 ⌘V，文字已複製到剪貼簿。"
            case .emptyText:
                break
            }
        }
    }

    private func writeClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: 狀態機 helpers

    private func transition(to target: SessionState) {
        if let next = SessionStateMachine.transition(from: sessionState, to: target) {
            sessionState = next
        }
    }

    private func enqueueHotkey(_ operation: @escaping @MainActor () async -> Void) {
        let previous = hotkeyChain
        hotkeyChain = Task { @MainActor in
            _ = await previous?.value
            await operation()
        }
    }

    // MARK: 權限／健康度

    private(set) var accessibilityTrusted = false
    /// 0.1.3：輸入監控實際狀態（CGPreflightListenEventAccess）。
    private(set) var inputMonitoringGranted = false
    /// 0.1.3：麥克風實際狀態（AVCaptureDevice.authorizationStatus）。
    private(set) var microphoneStatus: AVAuthorizationStatus = .notDetermined
    /// 0.1.3：是否有任一權限未授權（UI 顯示「移除重加」提示用）。
    private(set) var hasMissingPermission = false

    func refreshAccessibilityStatus() {
        let wasTrusted = accessibilityTrusted
        accessibilityTrusted = AccessibilityPermission.isTrusted
        inputMonitoringGranted = AccessibilityPermission.isInputMonitoringGranted
        microphoneStatus = AccessibilityPermission.microphoneAuthorizationStatus
        hasMissingPermission = !(accessibilityTrusted && inputMonitoringGranted
            && microphoneStatus == .authorized)
        if accessibilityTrusted {
            // 授權後重新掛載熱鍵（之前可能因缺 AX 裝不上全域監聽）。
            hotkeys.refreshRegistration()
        } else if wasTrusted {
            // 授權被撤銷：也重掛一次，讓引擎狀態與實際權限一致。
            hotkeys.refreshRegistration()
        }
    }

    /// 0.1.3：啟動時權限自檢＋每 2 秒重查（只在有權限未授權時跑）。
    /// 一變已授權就自動 refreshAccessibilityStatus()→重建全域監聽，
    /// 不用重開 App。「重新檢查」按鈕也走同一條路。
    func startPermissionWatcher() {
        guard permissionWatchTimer == nil else { return }
        // 首次啟動：帶 prompt 請求輔助使用信任。
        AccessibilityPermission.requestTrustPrompt()
        refreshAccessibilityStatus()
        permissionWatchTimer = Timer.scheduledTimer(
            withTimeInterval: 2.0, repeats: true
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                // 全部授權後停掉輪詢（省電；使用者重啟 App 會再啟動一次）。
                guard self.hasMissingPermission else {
                    self.permissionWatchTimer?.invalidate()
                    self.permissionWatchTimer = nil
                    return
                }
                self.refreshAccessibilityStatus()
            }
        }
    }

    private var permissionWatchTimer: Timer?

    func openAccessibilitySettings() {
        AccessibilityPermission.openSystemSettings()
    }

    private func publishHotkeyHealth() {
        if let err = hotkeys.lastApplyError, !err.isEmpty {
            statusMessage = err
        }
    }

    // MARK: 手動控制（主窗口按鈕備用）
    /// 手動控制（主窗口按鈕／選單列備用）。
    func toggleDictation() {
        switch sessionState {
        case .offline, .standby:
            Task { await startDictation() }
        case .recording:
            Task { await stopDictation() }
        default:
            break
        }
    }

    // MARK: S4 — 浮動指示／選單列／歷史／語氣

    /// 本輪聽寫開始時的前景 App 名稱（HUD／狀態顯示用）。
    private(set) var recordedTargetAppName: String?

    /// 語氣解析器（每次取 hint 時 new）。
    private var toneResolver = AppToneResolver()

    /// 目標 App 的語氣提示（空字串＝沒匹配到／未啟用）。
    var appToneHint: String {
        toneResolver.promptHint(for: recordedTargetBundleID)
    }

    /// 選單列圖示
    /// 錄音中 mic.fill、暖機／辨識中 mic.badge.xmark、潤飾中 wand.and.stars、其餘 mic）。
    var menuBarSymbolName: String {
        if sessionState == .recording { return "mic.fill" }
        if sessionState == .warmingUp || isTranscribing || isPreparingModels { return "mic.badge.xmark" }
        if isPolishing { return "wand.and.stars" }
        return "mic"
    }

    /// 把主窗口帶到前景（選單列「Open」用）。
    func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 再複製最近一次結果到剪貼簿（選單列／歷史列用）。
    func copyLastResult() {
        guard !lastFinalText.isEmpty else { return }
        writeClipboard(lastFinalText)
        statusMessage = "已複製到剪貼簿。"
    }

    /// 歷史紀錄操作（接 Core DictationHistory：search／updatePolished／remove／clear）。

    /// 搜尋歷史（空字串回全部）。
    func searchHistory(_ query: String) -> [DictationRecord] {
        DictationHistory.search(query)
    }

    /// 更新某筆的潤飾結果（「載入編輯」存回時用）。
    func updateHistoryPolished(id: UUID, final: String) {
        DictationHistory.updatePolished(id: id, final: final)
    }

    /// 刪除某筆歷史。
    func removeHistory(id: UUID) {
        DictationHistory.remove(id: id)
    }

    /// 清空歷史。
    func clearHistory() {
        DictationHistory.clear()
    }
}
