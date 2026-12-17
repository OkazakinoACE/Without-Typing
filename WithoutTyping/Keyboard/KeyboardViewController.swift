// KeyboardViewController.swift — 鍵盤內直接錄音＋辨識＋潤飾直接插字
// 主路線：鍵盤內 WebMicrophone 收音 → KeyboardASR（App Group 模型）→ 潤飾 → insertText。
// 鍵盤內錄音失敗或沒有完整取用 → 跳主 App 錄音（App Group＋Darwin 通知）；
// 停止：inKeyboard 模式再按一次結束收音；viaApp 模式寫 StopMessage；結果回來後 insertText。
import UIKit
import SwiftUI
import WithoutTypingCore

final class KeyboardViewController: UIInputViewController {
    private let statusLabel = UILabel()
    private let recordButton = UIButton(type: .system)
    private var currentRequestID: UUID?
    private var resultPollTimer: Timer?
    private var isRecording = false

    private let webMic = WebMicrophone()
    private enum RecMode { case none, inKeyboard, viaApp }
    private var recMode: RecMode = .none
    private var noSampleTimer: Timer?
    private var recordingCapTimer: Timer?
    private var retriedWebMic = false
    private var languageKey: UIButton?
    // ---- P1-6：翻譯模式開關鍵＋目標語言循環 ----
    private var translateKey: UIButton?

    // ---- P0-1：字母層／符號層、Shift 三態、⌫ 長按連刪 ----
    private enum ShiftState { case off, next, caps }
    private var shiftState: ShiftState = .off
    private var lastShiftTap: Date?
    private var shiftKey: UIButton?
    private var layerKey: UIButton?
    /// 地球鍵（系統輸入方式切換）：只在 needsInputModeSwitchKey == true 時顯示
    private var globeKey: UIButton?
    /// 目前字母層（false）或符號層第幾頁（1／2）；nil＝字母層
    private var symbolPage: Int? = nil
    private var letterRows: [UIStackView] = []
    private var letterKeys: [[UIButton]] = []
    private var symbolRows: [UIStackView] = []
    private var backspaceTimer: Timer?
    private var backspaceRepeat: Timer?

    private let letterLayout = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    private let symbolLayoutP1 = [
        Array("1234567890"),
        Array(",.?!'\":;()"),
        Array("，。？！、：；「」…"),
    ]
    private let symbolLayoutP2 = [
        Array("@#$%+=_/\\"),
        Array("~<>[]{}-|"),
        Array("^*`§±¶•"),
    ]

    // ---- P0-2：取消鍵、錄音計時、音量條、處理世代 token ----
    private let cancelButton = UIButton(type: .system)
    private let levelBar = UIView()
    private let levelFill = UIView()
    private var recordTimer: Timer?
    private var recordStart: Date?
    private var smoothedLevel: Float = 0
    private let gate = ProcessingGate()
    private var processingToken: UUID?
    private var levelFillConstant: NSLayoutConstraint?

    // ---- P0-3：還原成原稿（lastInsert 記憶＋↺↻鍵）----
    private struct LastInsertion {
        let current: String   // 目前文件裡的版本（剛插入的）
        let other: String     // 要換成的版本（原稿或潤飾）
        var showingRaw: Bool  // 目前文件裡的是不是「原稿」版
    }
    private var lastInsert: LastInsertion?
    private var revertKey: UIButton?

    private var sharedDefaults: UserDefaults? {
        UserDefaults(suiteName: WithoutTypingAppGroup.identifier)
    }

    // ---- P2-1（2026-12-14 修正）：語音修改三態。
    // 「該刪幾個字、要插什麼、要不要套用」全部交給 Core 的
    // PolishService.rewriteApply（RewritePlan.swift）＋RewritePlanTests 守；
    // 鍵盤端只執行計畫，不再自己算刪除範圍。----
    private enum RewriteState { case idle, listening, processing }
    private var rewriteState: RewriteState = .idle
    /// 修改目標文字（選取文字優先；沒有選取＝游標前最後一句。句子本體）
    private var rewriteTarget = ""
    /// 是否有選取（決定套用時走 replaceSelection 還是 deleteThenInsert）
    private var rewriteHasSelection = false
    /// 目標在文件中的位置快照：(游標前文字, 游標後文字)——結束時比對用
    private var rewriteContextBefore = ""
    private var rewriteContextAfter = ""
    private var rewriteKey: UIButton?

    private enum Keys {
        static let sessionState = "withouttyping.session-state"
        static let wireMessage = "withouttyping.last-wire-message"
        static let pendingRequest = "withouttyping.pending-request"
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        buildUI()
        refreshStatus()
        startResultPolling()
        webMic.onEvent = { [weak self] e in
            guard e.hasPrefix("error:") || e == "deadman" || e == "ended" else { return}
            self?.statusLabel.text = "P-A：\(e)"
        }
        // 音量條（P0-2）：onLevel 給 RMS，簡單平滑（新值大就跳上去、否則衰減）。
        // [weak self] 避免 retain cycle；不錄音時（recMode != .inKeyboard）不更新。
        webMic.onLevel = { [weak self] rms in
            guard let self, self.recMode == .inKeyboard else { return }
            self.smoothedLevel = max(rms, self.smoothedLevel * 0.8)
            DispatchQueue.main.async {
                guard let bar = self.levelBar.superview else { return }
                let w = bar.bounds.width
                guard w > 0 else { return }
                // RMS 通常 <0.1：乘 8 放大到可見範圍、上限截斷
                let frac = min(1.0, CGFloat(self.smoothedLevel * 8))
                self.levelFillConstant?.constant = w * frac
                self.view.layoutIfNeeded()
            }
        }
    }

    @objc private func languageTapped(_ sender: UIButton) {
        let next = DictationLanguage.current.next
        DictationLanguage.current = next
        sender.setTitle(next.shortLabel, for: .normal)
        statusLabel.text = "辨識語言：\(next.label)"
    }

    /// 翻譯模式鍵（P1-6）：開關存 App Group（TranslationMode.isEnabled）；
    /// 開啟時再按一下切換目標語言（繁中→English→日文→繁中循環）。
    /// 潤飾路徑（PolishService.polish）開啟時自動改走翻譯 instructions。
    @objc private func translateTapped() {
        if !TranslationMode.isEnabled {
            TranslationMode.isEnabled = true
            let t = TranslationMode.targetLanguage
            statusLabel.text = "翻譯模式：開（目標 \(t.label)）"
        } else {
            let next = TranslationMode.targetLanguage.next
            TranslationMode.targetLanguage = next
            statusLabel.text = "翻譯目標：\(next.label)（再按一次關閉）"
        }
        refreshTranslateKey()
    }

    private func refreshTranslateKey() {
        guard let key = translateKey else { return }
        let on = TranslationMode.isEnabled
        key.setTitle(on ? "譯\(TranslationMode.targetLanguage.shortLabel)" : "譯", for: .normal)
        key.backgroundColor = on ? .systemBlue : .secondarySystemBackground
        key.setTitleColor(on ? .white : nil, for: .normal)
    }

    @objc private func dictionaryTapped() {
        guard let url = URL(string: "withouttyping://dictionary") else { return }
        openContainingApp(url) { [weak self] ok in
            DispatchQueue.main.async {
                if !ok { self?.statusLabel.text = "打不開主 App，請直接開 Without Typing → 個人詞庫" }
            }
        }
    }

    /// 語氣鍵（P1-5）：把游標前的文字收尾改成「。嗎？」。
    /// 優先用游標前文字（documentContextBeforeInput 的最後一句）；
    /// 讀不到（部分 App 不支援）就插入純文字「。嗎？」讓使用者自行組合。
    @objc private func toneTapped() {
        clearLastInsert()
        let context = textDocumentProxy.documentContextBeforeInput
        guard let context, !context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            // 讀不到游標前文字：诚实降级，插入語氣句尾讓使用者自己接上前文
            textDocumentProxy.insertText(PolishService.appendToneParticle(""))
            statusLabel.text = "讀不到輸入框文字，已插入「。嗎？」"
            return
        }
        // 取最後一句（以句號／問號／驚嘆號／換行斷句，句子含分隔符本身），對它加語氣句尾
        let sentenceSeparators: Set<Character> = ["。", "？", "！", "!", "?", "\n"]
        let chars = Array(context)
        var lastSentenceStart = 0
        for i in stride(from: chars.count - 1, through: 0, by: -1) {
            if sentenceSeparators.contains(chars[i]) {
                lastSentenceStart = i      // 分隔符留在句內：Core 端去掉舊標點再補「。嗎？」
                break
            }
        }
        let lastSentence = String(chars[lastSentenceStart...])
            .trimmingCharacters(in: .whitespaces)
        guard !lastSentence.isEmpty else {
            textDocumentProxy.insertText(PolishService.appendToneParticle(""))
            statusLabel.text = "游標前沒有句子，已插入「。嗎？」"
            return
        }
        // 刪掉最後一句再插入「原句＋。嗎？」（原地改寫、不殘留舊結尾）
        for _ in 0..<lastSentence.count { textDocumentProxy.deleteBackward() }
        textDocumentProxy.insertText(PolishService.appendToneParticle(lastSentence))
        statusLabel.text = "已加語氣句尾「。嗎？」"
    }

    /// 語音修改鍵（P2-1 重做）：按一次＝鎖定目標並開始錄「修改指令」；
    /// 再按一次＝停止錄音、辨識指令、照指令改寫目標後原地替換。
    /// 拿到結果之前不刪任何字；任何失敗路徑原文保持不動。
    @objc private func rewriteTapped() {
        clearLastInsert()
        // 第二次按＝停止錄音、開始處理（見 finishRewriteRecording）
        if rewriteState == .listening {
            finishRewriteRecording()
            return
        }
        guard rewriteState == .idle else {
            statusLabel.text = "處理中…請稍候或先取消"
            return
        }
        guard hasFullAccess else {
            statusLabel.text = "請到 設定 → 一般 → 鍵盤 → Without Typing 打開「允許完整取用」"
            return
        }
        // 目標：有選取文字就用選取；否則游標前最後一句（Core 斷句，
        // 句號問號結尾的句子也收）。
        if let sel = textDocumentProxy.selectedText,
           !sel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rewriteTarget = sel
            rewriteHasSelection = true
        } else {
            guard let sentence = PolishService.lastSentence(
                before: textDocumentProxy.documentContextBeforeInput ?? "") else {
                statusLabel.text = "游標前沒有文字，無法語音修改"
                return
            }
            rewriteTarget = sentence
            rewriteHasSelection = false
        }
        // 位置快照：結果回來前文件不能變（游標前＋游標後合起來比對）
        rewriteContextBefore = textDocumentProxy.documentContextBeforeInput ?? ""
        rewriteContextAfter = textDocumentProxy.documentContextAfterInput ?? ""
        // 在拿到結果之前**不刪任何字**：先進入錄音、結束時由
        // rewriteApply 決定「刪幾個、插什麼、要不要套用」。
        rewriteState = .listening
        refreshRewriteKey()
        // 沿用既有鍵盤內錄音＋辨識流程（WebMicrophone→KeyboardASR），只呼叫不改寫
        startRewriteInstructionRecording()
    }

    /// 「改」鍵第二次按＝停止指令錄音、進辨識。
    private func finishRewriteRecording() {
        noSampleTimer?.invalidate()
        recordingCapTimer?.invalidate()
        recordTimer?.invalidate()
        recordTimer = nil
        recordStart = nil
        let pcm = webMic.stop()
        let peakRMS = webMic.maxRMS
        recMode = .none
        isRecording = false
        retriedWebMic = false
        setRecordButton(recording: false)
        levelBar.isHidden = true
        levelFillConstant?.constant = 0
        guard peakRMS >= 0.0013, pcm.count > 3200 else {
            // 4d：停止後收錄音 UI（取消鍵、音量條）＋重設「改」鍵
            endRewriteSession()
            statusLabel.text = "沒聽到指令，目標文字保持原樣"
            return
        }
        rewriteState = .processing
        refreshRewriteKey()
        statusLabel.text = "修改指令辨識中…"
        let samples = WebMicrophone.floats(from: pcm)
        let token = gate.begin()
        processingToken = token
        Task { @MainActor in
            do {
                let asr = try await KeyboardASR.shared.transcribe(samples)
                guard self.gate.isCurrent(token) else { return }
                self.processRewriteInstruction(asr.text, token: token)
            } catch {
                guard self.gate.isCurrent(token) else { return }
                // 修正 2：失敗路徑也要走 endRewriteSession（否則取消鍵
                // 留在畫面上、狀態收不乾淨）
                self.endRewriteSession()
                self.statusLabel.text = "指令辨識失敗，目標文字保持原樣：\(error.localizedDescription)"
            }
        }
    }

    /// 指令辨識完成：空指令→提示不動作；否則確認目標仍在原位→刪目標→改寫→替換。
    private func processRewriteInstruction(_ instruction: String, token: UUID) {
        // 指令是空的＝沒聽到內容：原文保持不動
        if PolishService.isDictationEmpty(instruction) {
            self.endRewriteSession()
            self.statusLabel.text = "沒聽到修改指令，目標文字保持原樣"
            return
        }
        let target = self.rewriteTarget
        let cmd = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { @MainActor in
            guard self.gate.isCurrent(token) else { return }
            self.statusLabel.text = "依指令修改中…"
            // Core：目標＋指令→改寫結果（AFM 不可用→降級 layer，
            // 計畫端會攔下、原文不動）
            let result = await PolishService().rewrite(target, instruction: cmd)
            guard self.gate.isCurrent(token) else { return }
            // 套用計畫全由 Core 算（純函式、有測試）：
            // 改寫失敗／文字已變動 → .none（原文完全不動）；
            // 有選取 → replaceSelection（零次刪除）；
            // 無選取 → deleteThenInsert（刪除範圍含尾端空白、插回時保留）。
            let plan = PolishService.rewriteApply(
                target: target,
                currentSelection: self.textDocumentProxy.selectedText,
                result: result,
                hasSelection: self.rewriteHasSelection,
                contextBefore: self.textDocumentProxy.documentContextBeforeInput ?? "",
                contextAfter: self.textDocumentProxy.documentContextAfterInput ?? "",
                snapshotBefore: self.rewriteContextBefore,
                snapshotAfter: self.rewriteContextAfter)
            switch plan {
            case .none:
                self.statusLabel.text = "未修改（改寫失敗或文字已變動），原文保持原樣"
            case .replaceSelection(let insert):
                // insertText 直接取代選取——一次 deleteBackward 都不做
                self.textDocumentProxy.insertText(insert)
                self.statusLabel.text = "已依指令修改（取代選取文字）"
            case .deleteThenInsert(let count, let insert):
                for _ in 0..<count { self.textDocumentProxy.deleteBackward() }
                self.textDocumentProxy.insertText(insert)
                self.statusLabel.text = "已依指令修改"
            }
            self.endRewriteSession()
        }
    }

    /// 結束一次語音修改 session：重置狀態、收錄音 UI（取消鍵、音量條、
    /// 錄音鍵）、清「改」鍵狀態、**停錄音計時器**。所有離開路徑
    /// （完成、失敗、取消、收音失敗）都走這裡——修正 1：舊版漏停
    /// recordTimer／recordStart，收音失敗後計時器每 0.5 秒把提示蓋回
    /// 「● 錄音中」一直跑。
    private func endRewriteSession() {
        gate.cancel()
        processingToken = nil
        rewriteState = .idle
        refreshRewriteKey()
        setRecordButton(recording: false)
        cancelButton.isHidden = true
        levelBar.isHidden = true
        levelFillConstant?.constant = 0
        recordTimer?.invalidate()
        recordTimer = nil
        recordStart = nil
        noSampleTimer?.invalidate()
        noSampleTimer = nil
        recordingCapTimer?.invalidate()
        recordingCapTimer = nil
    }

    /// 取消語音修改（取消鍵在 listening／processing 都按得）：
    /// 丟掉錄音、原文保持不動。
    private func cancelRewriteSession() {
        if recMode == .inKeyboard {
            recordTimer?.invalidate()
            recordTimer = nil
            recordStart = nil
            _ = webMic.stop()   // 丟掉 PCM
            recMode = .none
            isRecording = false
            retriedWebMic = false
        }
        endRewriteSession()
        statusLabel.text = "已取消語音修改，原文保持原樣"
    }

    private func startRewriteInstructionRecording() {
        recMode = .inKeyboard
        isRecording = true
        setRecordButton(recording: true)
        statusLabel.text = "請說出修改指令，再按「改」停止"
        cancelButton.isHidden = false
        levelBar.isHidden = false
        smoothedLevel = 0
        levelFillConstant?.constant = 0
        recordStart = Date()
        recordTimer?.invalidate()
        recordTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.updateRecordTimer()
        }
        updateRecordTimer()
        webMic.start()
        noSampleTimer?.invalidate()
        noSampleTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak self] _ in
            self?.checkRewriteSamplesOrAbort()
        }
        recordingCapTimer?.invalidate()
        recordingCapTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: false) { [weak self] _ in
            // 指令頂多一句：60 秒上限自動停止
            self?.finishRewriteRecording()
        }
    }

    /// 指令錄音 2.5 秒內沒收到樣本＝鍵盤內收音壞了：目標保持原樣、提示改用一般流程。
    private func checkRewriteSamplesOrAbort() {
        guard rewriteState == .listening, !webMic.gotRealSamples else { return }
        _ = webMic.stop()
        recMode = .none
        isRecording = false
        retriedWebMic = false
        endRewriteSession()
        statusLabel.text = "鍵盤內錄音失敗，未修改（請重試）"
    }

    private func refreshRewriteKey() {
        guard let key = rewriteKey else { return }
        switch rewriteState {
        case .idle:
            key.setTitle("改", for: .normal)
            key.backgroundColor = .secondarySystemBackground
        case .listening:
            key.setTitle("■停止", for: .normal)
            key.backgroundColor = .systemRed
        case .processing:
            key.setTitle("…", for: .normal)
            key.backgroundColor = .systemGray
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 鍵盤每次出現都換新 web view（iOS 會在鍵盤隱藏時回收 WebKit 行程）
        webMic.install(in: view)
        languageKey?.setTitle(DictationLanguage.current.shortLabel, for: .normal)
        refreshTranslateKey()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        refreshStatus()
        checkResultAndInsert()
        startResultPolling() // 回到鍵盤時重開輪詢（viewDidLoad 只跑一次，viewWillDisappear 會停掉它）
        resumePendingRecording()   // 方案 B：鍵盤收起前中斷的錄音，回來時續處理
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        resultPollTimer?.invalidate()
        resultPollTimer = nil
        noSampleTimer?.invalidate()
        recordingCapTimer?.invalidate()
        recordTimer?.invalidate()
        recordTimer = nil
        backspaceTimer?.invalidate()
        backspaceTimer = nil
        backspaceRepeat?.invalidate()
        backspaceRepeat = nil
        clearLastInsert()   // P0-3：鍵盤消失清除還原記憶
        // 方案 B（2026-12-14）：鍵盤收起时录音不丟——
        // 語音修改的指令錄音：直接取消（不存、不套用）。
        // 一般錄音：停收音、把已錄到的 PCM 寫進 App Group 待處理檔
        // （不在這裡做辨識，擴充隨時會被 iOS 暫停）；太短（<0.5 秒）直接丟。
        if rewriteState == .listening || rewriteState == .processing {
            cancelRewriteSession()
        }
        if recMode == .inKeyboard {
            let pcm = webMic.stop()
            let peakRMS = webMic.maxRMS
            recMode = .none
            isRecording = false
            retriedWebMic = false
            setRecordButton(recording: false)
            cancelButton.isHidden = true
            levelBar.isHidden = true
            levelFillConstant?.constant = 0
            if let dir = pendingRecordingDir(), peakRMS >= 0.0013 {
                if PendingRecording.save(pcm: pcm, to: dir) {
                    // 存起来了：viewDidAppear 时会续处理
                    statusLabel.text = "錄音已暫存，回到鍵盤時繼續"
                } else {
                    statusLabel.text = "錄音太短，已丟棄"
                }
            } else {
                _ = webMic.stop()
            }
            return   // 已处理完，不再走下面的通用停止
        }
        _ = webMic.stop()
    }

    // MARK: - 方案 B：鍵盤收起保全錄音

    /// App Group 容器目錄（待處理檔放這裡）。拿不到回 nil。
    private func pendingRecordingDir() -> URL? {
        PendingRecording.containerURL
    }

    /// viewDidAppear 時檢查待處理檔：有的話續做「辨識＋潤飾＋插入」
    /// （跟 finishInKeyboard 同一條流程）。過期（>30 分鐘）的檔由
    /// PendingRecording.load 自動清掉、回 nil。處理中可以按取消
    /// （cancelTapped → 已接 processingToken 路徑；另在下方清檔）。
    private func resumePendingRecording() {
        guard let dir = pendingRecordingDir() else { return }
        guard let pending = PendingRecording.load(from: dir) else { return }
        let samples = WebMicrophone.floats(from: pending.pcm)
        statusLabel.text = "處理上次的錄音…"
        let token = gate.begin()
        processingToken = token
        setProcessing(true)
        Task { @MainActor in
            do {
                let asr = try await KeyboardASR.shared.transcribe(samples)
                guard self.gate.isCurrent(token) else {
                    // 已取消：待處理檔已由 cancelTapped 清掉
                    return
                }
                self.statusLabel.text = "潤飾中…"
                if PolishService.isDictationEmpty(asr.text) {
                    PendingRecording.clear(in: dir)
                    self.gate.cancel()
                    self.processingToken = nil
                    self.setProcessing(false)
                    self.statusLabel.text = "上次的錄音沒有內容"
                    return
                }
                let polished = await PolishService().polish(asr.text)
                guard self.gate.isCurrent(token) else { return }
                let fixed = PersonalDictionary.apply(polished.text, entries: PersonalDictionary.load())
                self.textDocumentProxy.insertText(fixed.text)
                DictationHistory.append(raw: asr.text, final: fixed.text)
                PendingRecording.clear(in: dir)
                self.gate.cancel()
                self.processingToken = nil
                self.setProcessing(false)
                self.statusLabel.text = "已插入上次錄音的潤飾結果"
            } catch {
                guard self.gate.isCurrent(token) else { return }
                PendingRecording.clear(in: dir)
                self.gate.cancel()
                self.processingToken = nil
                self.setProcessing(false)
                self.statusLabel.text = "上次錄音處理失敗：\(error.localizedDescription)"
            }
        }
    }

    // MARK: - UI
    private func buildUI() {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6),
        ])

        statusLabel.textAlignment = .center
        statusLabel.font = .systemFont(ofSize: 13)
        statusLabel.textColor = .secondaryLabel
        statusLabel.text = "按下開始錄音"   // 閒置提示（不再顯示 session 原始狀態值）
        stack.addArrangedSubview(statusLabel)

        // 功能列（2026-12-14 版面簡潔化）：語言／詞庫／譯／嗎？／改／↺原稿
        // 從底列移來、放在錄音鍵上方；字小（13）、列高約 32。
        let funcRow = UIStackView()
        funcRow.axis = .horizontal
        funcRow.spacing = 4
        funcRow.distribution = .fillEqually
        funcRow.heightAnchor.constraint(equalToConstant: 32).isActive = true

        let langKey = makeKeyButton(title: DictationLanguage.current.shortLabel, fontSize: 13)
        langKey.addTarget(self, action: #selector(languageTapped(_:)), for: .touchUpInside)
        funcRow.addArrangedSubview(langKey)
        languageKey = langKey

        let dictKey = makeKeyButton(title: "詞庫", fontSize: 13)
        dictKey.addTarget(self, action: #selector(dictionaryTapped), for: .touchUpInside)
        funcRow.addArrangedSubview(dictKey)

        // 翻譯模式鍵（P1-6）：開關＋目標語言循環
        let translate = makeKeyButton(title: "譯", fontSize: 13)
        translate.addTarget(self, action: #selector(translateTapped), for: .touchUpInside)
        funcRow.addArrangedSubview(translate)
        translateKey = translate

        // 語氣鍵（P1-5）：一鍵把游標前文字收尾改成「。嗎？」。
        let toneKey = makeKeyButton(title: "嗎？", fontSize: 13)
        toneKey.addTarget(self, action: #selector(toneTapped), for: .touchUpInside)
        funcRow.addArrangedSubview(toneKey)

        // 語音修改鍵（P2-1）
        let rewriteKey = makeKeyButton(title: "改", fontSize: 13)
        rewriteKey.addTarget(self, action: #selector(rewriteTapped), for: .touchUpInside)
        funcRow.addArrangedSubview(rewriteKey)
        self.rewriteKey = rewriteKey

        // ↺ 原稿／↻ 潤飾（P0-3）：只在 lastInsert 存在且兩版不同時顯示。
        let revert = makeKeyButton(title: "↺原稿", fontSize: 13)
        revert.addTarget(self, action: #selector(revertTapped), for: .touchUpInside)
        revert.isHidden = true
        funcRow.addArrangedSubview(revert)
        revertKey = revert

        stack.addArrangedSubview(funcRow)

        recordButton.setTitle("● 開始錄音", for: .normal)
        recordButton.titleLabel?.font = .boldSystemFont(ofSize: 18)
        recordButton.backgroundColor = .systemBlue
        recordButton.setTitleColor(.white, for: .normal)
        recordButton.layer.cornerRadius = 8
        recordButton.heightAnchor.constraint(equalToConstant: 44).isActive = true
        recordButton.addTarget(self, action: #selector(recordTapped), for: .touchUpInside)

        // 錄音鍵＋取消鍵同一列（P0-2）：取消鍵只在錄音中／處理中顯示。
        // 2026-12-14 閃退修正：3 倍寬約束原本在兩顆鍵進 stack 之前就 isActive，
        // 兩個 view 沒有共同父 view → viewDidLoad 直接丟 NSException（鍵盤一開就閃退）。
        // 移到兩個 addArrangedSubview 之后；又因為 cancelButton 預設 isHidden
        // （UIStackView 把它壓成寬 0），required 的 3 倍約束会让錄音鍵寬度變 0
        // 或互相衝突 → priority 降到 .defaultHigh。
        let recRow = UIStackView()
        recRow.axis = .horizontal
        recRow.spacing = 6
        recRow.distribution = .fill
        recRow.addArrangedSubview(recordButton)
        cancelButton.setTitle("✕ 取消", for: .normal)
        cancelButton.titleLabel?.font = .boldSystemFont(ofSize: 16)
        cancelButton.backgroundColor = .systemGray
        cancelButton.setTitleColor(.white, for: .normal)
        cancelButton.layer.cornerRadius = 8
        cancelButton.isHidden = true
        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        recRow.addArrangedSubview(cancelButton)
        let recWidthRatio = recordButton.widthAnchor.constraint(
            equalTo: cancelButton.widthAnchor, multiplier: 3)
        recWidthRatio.priority = .defaultHigh
        recWidthRatio.isActive = true
        stack.addArrangedSubview(recRow)

        // 音量條（P0-2）：錄音鍵正下方、3pt 細條；不錄音時隱藏。
        levelBar.layer.cornerRadius = 1.5
        levelBar.clipsToBounds = true
        levelBar.backgroundColor = .separator
        levelBar.heightAnchor.constraint(equalToConstant: 3).isActive = true
        levelBar.isHidden = true
        levelFill.backgroundColor = .systemGreen
        levelFill.translatesAutoresizingMaskIntoConstraints = false
        levelBar.addSubview(levelFill)
        let fillW = levelFill.widthAnchor.constraint(equalToConstant: 0)
        fillW.isActive = true
        levelFillConstant = fillW
        NSLayoutConstraint.activate([
            levelFill.leadingAnchor.constraint(equalTo: levelBar.leadingAnchor),
            levelFill.topAnchor.constraint(equalTo: levelBar.topAnchor),
            levelFill.bottomAnchor.constraint(equalTo: levelBar.bottomAnchor),
        ])
        stack.addArrangedSubview(levelBar)

        // 三列：字母層（第三列：⇧ z…m ⌫）與符號層（第三列：#+= 符號… ⌫）
        // 同一時間只顯示一組，換層只切 isHidden，錄音鍵與狀態列不受影響。
        // ⌫ 從底列移來（2026-12-14 版面簡潔化）；長按連刪保留。
        for i in 0..<3 {
            let rowStack = UIStackView()
            rowStack.axis = .horizontal
            rowStack.spacing = 4
            rowStack.distribution = .fillEqually
            if i == 2 {
                let shift = makeKeyButton(title: "⇧")
                shift.addTarget(self, action: #selector(shiftTapped), for: .touchUpInside)
                rowStack.addArrangedSubview(shift)
                shiftKey = shift
            }
            var rowKeys: [UIButton] = []
            for ch in letterLayout[i] {
                let key = makeKeyButton(title: String(ch))
                key.addTarget(self, action: #selector(letterTapped(_:)), for: .touchUpInside)
                rowStack.addArrangedSubview(key)
                rowKeys.append(key)
            }
            if i == 2 {
                let backspace = makeKeyButton(title: "⌫")
                backspace.addTarget(self, action: #selector(backspaceTapped), for: .touchUpInside)
                // 長按連刪（P0-1）：按住 0.4 秒後每 0.08 秒刪一個
                backspace.addTarget(self, action: #selector(backspaceTouchDown), for: .touchDown)
                backspace.addTarget(self, action: #selector(backspaceTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
                rowStack.addArrangedSubview(backspace)
            }
            letterKeys.append(rowKeys)
            letterRows.append(rowStack)
            stack.addArrangedSubview(rowStack)
        }
        // 符號層兩頁（先建好藏起來）；第三列最右也有 ⌫
        for (pi, page) in [symbolLayoutP1, symbolLayoutP2].enumerated() {
            for (i, row) in page.enumerated() {
                let rowStack = UIStackView()
                rowStack.axis = .horizontal
                rowStack.spacing = 4
                rowStack.distribution = .fillEqually
                if i == 2 {
                    // 第三列最左：第 1 頁放「#+=」切第 2 頁；第 2 頁放「123」回第 1 頁
                    let toggle = makeKeyButton(title: pi == 0 ? "#+=" : "123")
                    toggle.addTarget(self, action: #selector(symbolPageToggle), for: .touchUpInside)
                    rowStack.addArrangedSubview(toggle)
                }
                for ch in row {
                    let key = makeKeyButton(title: String(ch))
                    key.addTarget(self, action: #selector(symbolTapped(_:)), for: .touchUpInside)
                    rowStack.addArrangedSubview(key)
                }
                if i == 2 {
                    let backspace = makeKeyButton(title: "⌫")
                    backspace.addTarget(self, action: #selector(backspaceTapped), for: .touchUpInside)
                    backspace.addTarget(self, action: #selector(backspaceTouchDown), for: .touchDown)
                    backspace.addTarget(self, action: #selector(backspaceTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
                    rowStack.addArrangedSubview(backspace)
                }
                rowStack.isHidden = true
                symbolRows.append(rowStack)
                stack.addArrangedSubview(rowStack)
            }
        }

        // 底列（2026-12-14 版面簡潔化）：只留 [123] [🌐(視情況)] [空白(佔滿剩餘)] [換行]。
        // 用 .fill＋固定寬度（123 與換行各 64、空白吃剩餘），不再用 fillEqually
        // ＋跨 view 倍數約束（今天的閃退根因）。
        let bottomRow = UIStackView()
        bottomRow.axis = .horizontal
        bottomRow.spacing = 4
        bottomRow.distribution = .fill

        // 123／ABC 切換鍵（P0-1）：固定寬
        let layer = makeKeyButton(title: "123")
        layer.addTarget(self, action: #selector(layerToggle), for: .touchUpInside)
        bottomRow.addArrangedSubview(layer)
        layerKey = layer
        layer.widthAnchor.constraint(equalToConstant: 64).isActive = true

        // 🌐 地球鍵（系統輸入方式切換）：只在 needsInputModeSwitchKey == true
        // 時顯示（viewWillLayoutSubviews 依此設 isHidden）。固定寬。
        let globe = UIButton(type: .system)
        globe.setTitle("🌐", for: .normal)
        globe.titleLabel?.font = .systemFont(ofSize: 20)
        globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .touchUpInside)
        bottomRow.addArrangedSubview(globe)
        globe.widthAnchor.constraint(equalToConstant: 48).isActive = true
        globeKey = globe

        // 空白鍵：吃滿剩餘寬度（content hugging 降到最低，fill 會把它拉到剩餘空間）
        let space = makeKeyButton(title: "空白")
        space.addTarget(self, action: #selector(spaceTapped), for: .touchUpInside)
        space.setContentHuggingPriority(.defaultLow, for: .horizontal)
        bottomRow.addArrangedSubview(space)

        // 換行鍵：固定寬
        let ret = makeKeyButton(title: "換行")
        ret.addTarget(self, action: #selector(returnTapped), for: .touchUpInside)
        bottomRow.addArrangedSubview(ret)
        stack.addArrangedSubview(bottomRow)
    }

    /// 地球鍵顯示與否：iOS 系統已在輸入框下方有地球鍵時，我們的 🌐 隱藏
    /// （needsInputModeSwitchKey == false）；系統沒給才顯示我們的。
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        globeKey?.isHidden = !needsInputModeSwitchKey
    }

    // MARK: - P0-1：層切換與 Shift

    /// 123／ABC：字母層 ⇄ 符號層（回字母層時留在第 1 頁記憶無所謂，
    /// 下次進符號層都從第 1 頁開始）。
    @objc private func layerToggle() {
        if symbolPage == nil {
            symbolPage = 1
        } else {
            symbolPage = nil
            shiftState = .off      // 回字母層重設 Shift 狀態
        }
        refreshLayer()
    }

    /// 符號層內 #+= ⇄ 123 兩頁切換。
    @objc private func symbolPageToggle() {
        symbolPage = (symbolPage == 1) ? 2 : 1
        refreshLayer()
    }

    private func refreshLayer() {
        let symbols = symbolPage != nil
        for (i, row) in letterRows.enumerated() { row.isHidden = symbols }
        // symbolRows：第 1 頁＝index 0..2，第 2 頁＝index 3..5
        for (i, row) in symbolRows.enumerated() {
            let page = i / 3 + 1
            row.isHidden = !(symbols && symbolPage == page)
        }
        layerKey?.setTitle(symbols ? "ABC" : "123", for: .normal)
        refreshShiftKey()
    }

    @objc private func shiftTapped() {
        let now = Date()
        if shiftState == .off {
            // 0.4 秒內再點一次＝大寫鎖定；否則＝下一個字母大寫
            if let last = lastShiftTap, now.timeIntervalSince(last) < 0.4 {
                shiftState = .caps
            } else {
                shiftState = .next
            }
        } else {
            shiftState = .off      // next／caps 再點一下都解除
        }
        lastShiftTap = now
        refreshShiftKey()
    }

    private func refreshShiftKey() {
        let title: String
        switch shiftState {
        case .off: title = "⇧"
        case .next: title = "⬆︎"
        case .caps: title = "⇪"
        }
        shiftKey?.setTitle(title, for: .normal)
        shiftKey?.backgroundColor = shiftState == .off ? .secondarySystemBackground : .systemBlue
        // 字母鍵標題跟隨 Shift 狀態（小寫層顯示小寫；next／caps 顯示大寫）。
        // 按鍵標題一律用 letterLayout 的原始小寫字換算，不依賴目前顯示值。
        for (r, row) in letterKeys.enumerated() {
            let chars = Array(letterLayout[r])
            for (c, key) in row.enumerated() where c < chars.count {
                let ch = chars[c]
                let shown = (shiftState == .off) ? String(ch) : String(ch).uppercased()
                key.setTitle(shown, for: .normal)
            }
        }
    }

    private func makeKeyButton(title: String, fontSize: CGFloat = 18) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: fontSize)
        b.backgroundColor = .secondarySystemBackground
        b.layer.cornerRadius = 5
        b.heightAnchor.constraint(equalToConstant: 40).isActive = true
        return b
    }

    // MARK: - 打字鍵
    @objc private func letterTapped(_ sender: UIButton) {
        guard let t = sender.title(for: .normal) else { return }
        // next 態下標題是大寫、插入也是大寫；caps 態同理。off 態標題即小寫。
        textDocumentProxy.insertText(t)
        // Shift next 態：打完一個字母回小寫（caps 態維持）
        if shiftState == .next {
            shiftState = .off
            lastShiftTap = nil
            refreshShiftKey()
        }
    }
    @objc private func symbolTapped(_ sender: UIButton) {
        guard let t = sender.title(for: .normal) else { return }
        textDocumentProxy.insertText(t)
    }
    @objc private func spaceTapped() { textDocumentProxy.insertText(" "); clearLastInsert() }
    @objc private func backspaceTapped() { textDocumentProxy.deleteBackward(); clearLastInsert() }
    @objc private func returnTapped() { textDocumentProxy.insertText("\n"); clearLastInsert() }

    // MARK: - P0-3：還原成原稿

    /// 插入成功後記下兩版（相同就不顯示還原鍵）。剛插入的是潤飾版。
    private func setLastInsert(polished: String, raw: String) {
        lastInsert = (polished == raw) ? nil
            : LastInsertion(current: polished, other: raw, showingRaw: false)
        refreshRevertKey()
    }

    /// 使用者按打字鍵／⌫／換行／空白、開始新錄音、viewWillDisappear 都清除。
    private func clearLastInsert() {
        lastInsert = nil
        refreshRevertKey()
    }

    private func refreshRevertKey() {
        guard let key = revertKey else { return }
        if lastInsert != nil {
            key.isHidden = false
            key.setTitle(keyTitle(), for: .normal)
        } else {
            key.isHidden = true
        }
    }

    /// 按鈕標題：目前文件裡是原稿→顯示「↻ 潤飾」（換回潤飾版）；
    /// 是潤飾版→顯示「↺ 原稿」。
    private func keyTitle() -> String {
        guard let li = lastInsert else { return "↺ 原稿" }
        return li.showingRaw ? "↻ 潤飾" : "↺ 原稿"
    }

    @objc private func revertTapped() {
        guard let li = lastInsert else { return }
        let context = textDocumentProxy.documentContextBeforeInput
        guard let plan = InsertionRevert.plan(context: context, inserted: li.current, replacement: li.other) else {
            statusLabel.text = "游標或文字已變動，無法還原"
            clearLastInsert()
            return
        }
        for _ in 0..<plan.deleteCount { textDocumentProxy.deleteBackward() }
        textDocumentProxy.insertText(plan.insertText)
        // 對調兩版、切換按鈕標題
        lastInsert = LastInsertion(current: li.other, other: li.current, showingRaw: !li.showingRaw)
        refreshRevertKey()
        statusLabel.text = lastInsert?.showingRaw == true ? "已換成原稿" : "已換回潤飾"
    }

    // ⌫ 長按連刪：按住 0.4 秒後每 0.08 秒刪一個（放開／移出／取消都停）
    @objc private func backspaceTouchDown() {
        backspaceTimer?.invalidate()
        backspaceTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            self?.backspaceRepeat = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { _ in
                self?.textDocumentProxy.deleteBackward()
            }
        }
    }
    @objc private func backspaceTouchUp() {
        backspaceTimer?.invalidate()
        backspaceTimer = nil
        backspaceRepeat?.invalidate()
        backspaceRepeat = nil
    }

    // MARK: - 錄音／停止
    @objc private func recordTapped() {
        // P2-1 修正（修正原因 4c）：語音修改的指令錄音中，錄音鍵
        // 不做一般聽寫（否則指令文字會打進輸入框、有選取還會蓋掉選取）；
        // 停止指令一律用「改」鍵。
        if rewriteState == .listening {
            statusLabel.text = "指令錄音中：再按「改」停止（這顆鍵在修改時不聽寫）"
            return
        }
        if rewriteState == .processing {
            statusLabel.text = "修改處理中…請稍候或按取消"
            return
        }
        // P0-2：處理中不能重複開始（只剩取消可按）
        if processingToken != nil {
            statusLabel.text = "處理中…請先取消或等待完成"
            return
        }
        switch recMode {
        case .inKeyboard:
            finishInKeyboard()
            return
        case .viaApp:
            sendStop()
            recMode = .none
            return
        case .none:
            break
        }
        guard hasFullAccess else {
            statusLabel.text = "請到 設定 → 一般 → 鍵盤 → Without Typing 打開「允許完整取用」"
            return
        }
        startInKeyboard()
    }

    private func setRecordButton(recording: Bool) {
        recordButton.setTitle(recording ? "■ 停止錄音" : "● 開始錄音", for: .normal)
        recordButton.backgroundColor = recording ? .systemRed : .systemBlue
    }

    // MARK: - P0-2：計時、取消、處理世代

    private func updateRecordTimer() {
        guard let start = recordStart else { return }
        let s = Int(Date().timeIntervalSince(start))
        statusLabel.text = String(format: "● 錄音中 %d:%02d", s / 60, s % 60)
    }

    /// 取消（P0-2）：錄音中＝丟掉 PCM 不送辨識不寫歷史；處理中＝世代記號作廢。
    @objc private func cancelTapped() {
        // P2-1 修正（修正原因 4a/4b）：語音修改 session 中（listening／
        // processing）按取消→重置整個修改 session（狀態、UI、錄音鍵），
        // 不再只清一般錄音狀態（否則「改」鍵卡死、取消鍵不收）。
        if rewriteState != .idle {
            cancelRewriteSession()
            return
        }
        if recMode == .inKeyboard {
            recordTimer?.invalidate()
            recordTimer = nil
            recordStart = nil
            noSampleTimer?.invalidate()
            recordingCapTimer?.invalidate()
            _ = webMic.stop()               // 丟掉 PCM
            recMode = .none
            isRecording = false
            retriedWebMic = false
            setRecordButton(recording: false)
            cancelButton.isHidden = true
            levelBar.isHidden = true
            levelFillConstant?.constant = 0
            statusLabel.text = "已取消"
            return
        }
        if processingToken != nil {
            // 辨識／潤飾中：世代記號作廢，工作回來時會被丟棄
            gate.cancel()
            processingToken = nil
            setProcessing(false)
            // 方案 B：取消「處理上次錄音」時也要清掉待處理檔（不插入）
            if let dir = pendingRecordingDir() {
                PendingRecording.clear(in: dir)
            }
            statusLabel.text = "已取消"
        }
    }

    /// 處理中狀態切換：錄音鍵顯示「處理中…」並 disabled，只剩取消可按。
    private func setProcessing(_ on: Bool) {
        recordButton.isEnabled = !on
        recordButton.setTitle(on ? "處理中…" : "● 開始錄音", for: .normal)
        recordButton.backgroundColor = on ? .systemGray : .systemBlue
        cancelButton.isHidden = !on
    }

    private func startInKeyboard() {
        recMode = .inKeyboard
        isRecording = true
        setRecordButton(recording: true)
        statusLabel.text = "聆聽中…說完再按一次停止"
        cancelButton.isHidden = false       // P0-2：錄音中顯示取消鍵
        levelBar.isHidden = false           // P0-2：顯示音量條
        smoothedLevel = 0
        levelFillConstant?.constant = 0
        // P0-2：錄音計時（每 0.5 秒更新「● 錄音中 m:ss」）
        recordStart = Date()
        recordTimer?.invalidate()
        recordTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.updateRecordTimer()
        }
        updateRecordTimer()
        webMic.start()
        noSampleTimer?.invalidate()
        noSampleTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak self] _ in
            self?.checkSamplesOrFallback()
        }
        recordingCapTimer?.invalidate()
        recordingCapTimer = Timer.scheduledTimer(withTimeInterval: 180, repeats: false) { [weak self] _ in
            self?.finishInKeyboard()        // 單次上限 3 分鐘
        }
    }

    /// 2.5 秒內沒收到任何非零樣本：換全新 web view 重試一次；還是不行就走跳主 App 備案。
    private func checkSamplesOrFallback() {
        guard recMode == .inKeyboard, !webMic.gotRealSamples else { return }
        _ = webMic.stop()
        if !retriedWebMic {
            retriedWebMic = true
            webMic.install(in: view)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, self.recMode == .inKeyboard else { return }
                self.webMic.start()
                self.noSampleTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak self] _ in
                    self?.checkSamplesOrFallback()
                }
            }
            return
        }
        retriedWebMic = false
        recordingCapTimer?.invalidate()
        recMode = .none
        isRecording = false
        setRecordButton(recording: false)
        statusLabel.text = "鍵盤內錄音失敗，改用主 App 錄音"
        startViaApp()
    }

    private func finishInKeyboard() {
        noSampleTimer?.invalidate()
        recordingCapTimer?.invalidate()
        recordTimer?.invalidate()           // P0-2：停計時
        recordTimer = nil
        recordStart = nil
        let pcm = webMic.stop()
        let peakRMS = webMic.maxRMS
        recMode = .none
        isRecording = false
        retriedWebMic = false
        setRecordButton(recording: false)
        levelBar.isHidden = true            // P0-2：收音量條
        levelFillConstant?.constant = 0
        // 靜音不送 ASR（否則會冒出「嗯」「好」之類的幻覺字）；少於 0.1 秒也不送
        guard peakRMS >= 0.0013, pcm.count > 3200 else {
            statusLabel.text = "沒聽到聲音，再試一次"
            return
        }
        // P0-2：處理世代記號——開始處理時設新值；取消或重新開始時舊結果被丟棄
        let token = gate.begin()
        processingToken = token
        setProcessing(true)
        clearLastInsert()   // P0-3：開始新錄音清除還原記憶
        statusLabel.text = "辨識中…"
        let samples = WebMicrophone.floats(from: pcm)
        let memBefore = footprintMB()
        Task { @MainActor in
            do {
                let asr = try await KeyboardASR.shared.transcribe(samples)
                guard self.gate.isCurrent(token) else { return }   // 已取消或換世代：丟棄
                let memAfterASR = footprintMB()
                self.statusLabel.text = "潤飾中…"
                // P1-4：辨識結果為空（trim 後空或只剩標點）＝沒聽到內容，
                // 不送潤飾、不插空字串、不寫歷史，狀態列明示。
                if PolishService.isDictationEmpty(asr.text) {
                    self.gate.cancel()
                    self.processingToken = nil
                    self.setProcessing(false)
                    self.statusLabel.text = "沒聽到內容，再試一次"
                    return
                }
                let polished = await PolishService().polish(asr.text)
                guard self.gate.isCurrent(token) else { return }   // 同上
                // 個人詞庫：潤飾後用程式替換，不經 AFM
                let fixed = PersonalDictionary.apply(polished.text, entries: PersonalDictionary.load())
                let memPeak = max(memAfterASR, footprintMB())
                self.textDocumentProxy.insertText(fixed.text)
                DictationHistory.append(raw: asr.text, final: fixed.text)
                // P0-3：原稿＝簡轉繁＋全形標點＋詞庫（不經 AFM），供「↺ 原稿」還原
                let rawText = PersonalDictionary.apply(
                    PolishService.fallbackS2TProcess(asr.text),
                    entries: PersonalDictionary.load()).text
                self.setLastInsert(polished: fixed.text, raw: rawText)
                self.gate.cancel()                            // 完成：記號作廢
                self.processingToken = nil
                self.setProcessing(false)
                // 真機驗收看這行：載入／辨識／潤飾秒數、走哪一層、記憶體（之前→高點，剩多少）
                self.statusLabel.text = String(
                    format: "✓ 載入%.1fs 辨識%.2fs 潤飾%.2fs｜%@｜%.0f→%.0fMB 剩%.0fMB",
                    asr.loadSec, asr.asrSec, polished.elapsed, polished.layer.rawValue,
                    memBefore, memPeak, availableMB())
                if fixed.count > 0 {
                    self.statusLabel.text = (self.statusLabel.text ?? "") + "｜詞庫修正\(fixed.count)處"
                }
            } catch {
                guard self.gate.isCurrent(token) else { return }   // 已取消：不顯示失敗
                self.gate.cancel()
                self.processingToken = nil
                self.setProcessing(false)
                self.statusLabel.text = "辨識失敗：\(error.localizedDescription)"
            }
        }
    }

    /// 備案路線：跳主 App 錄音（鍵盤內錄音失敗或沒有完整取用時）。
    private func startViaApp() {
        recMode = .viaApp
        guard let defaults = sharedDefaults else {
            statusLabel.text = "錯誤：開不了 App Group UserDefaults"
            return
        }
        let requestID = UUID()
        currentRequestID = requestID
        defaults.set(requestID.uuidString, forKey: Keys.pendingRequest)
        let start = StartMessage(requestID: requestID, language: "auto", inputType: .text, sentAt: Date())
        if let data = try? JSONEncoder().encode(WireMessage.wrap(start)) {
            defaults.set(data, forKey: Keys.wireMessage)
        }
        // 狀態機：目前狀態讀不到就當 offline，能轉 recording 就轉（照編譯器簡化成兩行）
        let currentRaw = defaults.string(forKey: Keys.sessionState)
        let current = currentRaw.flatMap(SessionState.init(rawValue:)) ?? .offline
        if let next = SessionStateMachine.transition(from: current, to: .recording) {
            defaults.set(next.rawValue, forKey: Keys.sessionState)
        }
        isRecording = true
        recordButton.setTitle("■ 停止錄音", for: .normal)
        recordButton.backgroundColor = .systemRed
        statusLabel.text = "已送出錄音請求，開啟主 App 錄音中…"
        // 第二輪起：主 App 的聽寫 session 還活著（心跳 3 秒內）→ 只發開始訊號，不切 App。
        // 主 App 在背景，靠 Darwin 通知叫醒去 App Group 讀開始請求。
        if DictationShare.isSessionAlive() {
            DictationShare.requestStart(start)
            statusLabel.text = "錄音中…（不用切 App，說完按停止）"
            return
        }
        // 打開主 App（URL scheme withouttyping://record?requestId=…）
        // 鍵盤擴充不能用 extensionContext.open（Apple 只開放給 Today widget，
        // 一律回 false），改走 responder chain 找到 UIApplication 開 URL。
        guard let url = URL(string: "withouttyping://record?requestId=\(requestID.uuidString)") else {
            statusLabel.text = "錯誤：錄音連結產生失敗"
            return
        }
        openContainingApp(url) { [weak self] success in
            DispatchQueue.main.async {
                guard let self else { return }
                if success {
                    self.statusLabel.text = "主 App 已開啟，開始錄音…"
                } else {
                    self.isRecording = false
                    self.recordButton.setTitle("● 開始錄音", for: .normal)
                    self.recordButton.backgroundColor = .systemBlue
                    self.statusLabel.text = "無法開啟主 App（responder chain 找不到 UIApplication）"
                }
            }
        }
    }

    // 鍵盤擴充不能用 extensionContext.open（Apple 只開放給 Today widget）。
    // 改走 responder chain 找到 UIApplication，呼叫 openURL:options:completionHandler:。
    // UIApplication.open 在 extension target 被標成 unavailable，所以用 method(for:) 取實作呼叫。
    // ⚠️ responder chain 會先經過 UIScene，UIScene 也有同名方法，但它的 options 是
    //    UISceneOpenExternalURLOptions，傳 NSDictionary 會 doesNotRecognizeSelector 閃退。
    //    所以一定要先找 UIApplication；找不到才退回 UIScene，且 options 傳 nil。
    private func openContainingApp(_ url: URL, completion: @escaping (Bool) -> Void) {
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        typealias OpenFn = @convention(c) (
            AnyObject, Selector, NSURL, AnyObject?,
            (@convention(block) (Bool) -> Void)?
        ) -> Void
        let block: @convention(block) (Bool) -> Void = { ok in completion(ok) }

        var scene: UIScene?
        var responder: UIResponder? = self
        while let r = responder {
            if let app = r as? UIApplication,
               app.responds(to: selector), let imp = app.method(for: selector) {
                // UIApplication 版：options 是 NSDictionary
                unsafeBitCast(imp, to: OpenFn.self)(app, selector, url as NSURL, NSDictionary(), block)
                return
            }
            if scene == nil, let s = r as? UIScene { scene = s }
            responder = r.next
        }
        if let s = scene, s.responds(to: selector), let imp = s.method(for: selector) {
            // UIScene 版：options 是 UISceneOpenExternalURLOptions?，傳 nil（不可傳 NSDictionary）
            unsafeBitCast(imp, to: OpenFn.self)(s, selector, url as NSURL, nil, block)
            return
        }
        completion(false)   // 整條 chain 都找不到 → 回報失敗
    }

    private func sendStop() {
        guard let requestID = currentRequestID else { return }
        DictationShare.requestStop(StopMessage(requestID: requestID))
        isRecording = false
        recordButton.setTitle("● 開始錄音", for: .normal)
        recordButton.backgroundColor = .systemBlue
        statusLabel.text = "已送出停止，處理中…"
    }

    // MARK: - 狀態與結果
    /// 狀態列（2026-12-14 改版）：不再顯示 session 原始狀態值（沒在錄音也顯示
    /// recording 會誤導）。閒置＝「按下開始錄音」；錄音／處理中由各流程自己
    /// 設定對應文字（updateRecordTimer／finishInKeyboard／語音修改流程）。
    /// 主 App 的 viaApp session 狀態只在使用者看得懂的時機顯示。
    private func refreshStatus() {
        // 閒置：顯示「按下開始錄音」。正在錄音／處理中的文字由
        // updateRecordTimer／setProcessing／各流程蓋過，這裡不碰。
        if recMode == .none && processingToken == nil && rewriteState == .idle {
            statusLabel.text = "按下開始錄音"
        }
    }

    private func startResultPolling() {
        resultPollTimer?.invalidate()
        resultPollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.checkResultAndInsert()
        }
    }

    private func checkResultAndInsert() {
        guard let result = DictationShare.peekResult() else { return }
        let expected = currentRequestID?.uuidString ?? sharedDefaults?.string(forKey: Keys.pendingRequest)
        guard let expected, result.requestID.uuidString == expected else { return }
        _ = DictationShare.takeResult()
        // P1-4：主 App 回傳空結果＝沒聽到內容，不插空字串
        if PolishService.isDictationEmpty(result.text) {
            statusLabel.text = "沒聽到內容，再試一次"
        } else {
            textDocumentProxy.insertText(result.text)
            statusLabel.text = "已插入潤飾後文字"
        }
        currentRequestID = nil
        sharedDefaults?.removeObject(forKey: Keys.pendingRequest)
    }
}