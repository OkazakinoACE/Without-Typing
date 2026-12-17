// HotkeyManager.swift — 全域聽寫快捷鍵引擎
// Carbon RegisterEventHotKey＋NSEvent monitor＋CGEvent tap 三引擎；含 dirty-tap
// 過濾（快捷鍵誤觸）、保留鍵黑名單、衝突偵測、健康度字串。
import AppKit
import ApplicationServices
import Carbon.HIToolbox
import WithoutTypingCore
import Observation

/// How the dictation hotkey drives the session state machine.
enum HotkeyTriggerMode: String, CaseIterable, Identifiable, Sendable {
    /// Press and hold to record; release to stop and transcribe (legacy default).
    case hold
    /// Press once to start recording; press again to stop and transcribe.
    case toggle

    var id: String { rawValue }
}

/// A persisted hotkey definition: either a single modifier key observed via
/// `NSEvent.flagsChanged`, or a Carbon chord (key code + modifier mask)
/// registered with `RegisterEventHotKey`.
struct HotkeySpec: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case modifier
        case chord
        /// Single unmodified key (no modifier held). New in 0.1.2.
        case bareKey
    }

    var kind: Kind
    /// Virtual key code (`NSEvent.keyCode` / Carbon `kVK_*`).
    var keyCode: UInt32
    /// Carbon modifier mask, chord kind only (`cmdKey`/`optionKey`/`controlKey`/`shiftKey`).
    var carbonModifiers: UInt32
    /// Edit-hotkey gate: require ⇧ to be held as well. Unused by the dictation trigger.
    var shiftGate: Bool

    init(kind: Kind, keyCode: UInt32, carbonModifiers: UInt32 = 0, shiftGate: Bool = false) {
        self.kind = kind
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.shiftGate = shiftGate
    }

    // MARK: Codable（向後相容）

    // 自寫解碼：未知 kind（例如未來版本新增、或舊檔損壞）一律降為 .modifier，
    // 舊的 persistence 檔在版本升級後不能 decode 失敗。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kindRaw = (try? container.decode(String.self, forKey: .kind)) ?? ""
        kind = Kind(rawValue: kindRaw) ?? .modifier
        keyCode = (try? container.decode(UInt32.self, forKey: .keyCode)) ?? 0
        carbonModifiers = (try? container.decode(UInt32.self, forKey: .carbonModifiers)) ?? 0
        shiftGate = (try? container.decode(Bool.self, forKey: .shiftGate)) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind.rawValue, forKey: .kind)
        try container.encode(keyCode, forKey: .keyCode)
        try container.encode(carbonModifiers, forKey: .carbonModifiers)
        try container.encode(shiftGate, forKey: .shiftGate)
    }

    private enum CodingKeys: String, CodingKey {
        case kind, keyCode, carbonModifiers, shiftGate
    }

    // MARK: Defaults

    static let defaultDictation = HotkeySpec(kind: .modifier, keyCode: UInt32(kVK_RightCommand))
    static let defaultEdit = HotkeySpec(kind: .modifier, keyCode: UInt32(kVK_RightCommand), shiftGate: true)

    /// The single-modifier keys the recorder UI offers (display names come
    /// from `modifierDisplayName`). 0.1.2：補齊左 ⌘／左 ⌃／左 ⇧（左右隔離）。
    static let builtInModifierKeyCodes: [UInt16] = [
        UInt16(kVK_Command),
        UInt16(kVK_RightCommand),
        UInt16(kVK_Option),
        UInt16(kVK_RightOption),
        UInt16(kVK_Control),
        UInt16(kVK_RightControl),
        UInt16(kVK_Shift),
        UInt16(kVK_RightShift),
        UInt16(kVK_Function),
    ]

    static func builtInModifier(for eventKeyCode: UInt16) -> HotkeySpec? {
        guard builtInModifierKeyCodes.contains(eventKeyCode) else { return nil }
        return HotkeySpec(kind: .modifier, keyCode: UInt32(eventKeyCode))
    }

    // MARK: Display

    var displayName: String {
        switch kind {
        case .modifier:
            let base = Self.modifierDisplayName(keyCode: UInt16(clamping: keyCode))
            return shiftGate ? "\(base) + Shift" : base
        case .bareKey:
            let name = Self.chordKeyNames[keyCode] ?? "Key \(keyCode)"
            return shiftGate ? "\(name) + Shift" : name
        case .chord:
            let name = Self.chordKeyNames[keyCode] ?? "Key \(keyCode)"
            var prefix = ""
            if carbonModifiers & UInt32(controlKey) != 0 { prefix += "⌃" }
            if carbonModifiers & UInt32(optionKey) != 0 { prefix += "⌥" }
            if carbonModifiers & UInt32(shiftKey) != 0 { prefix += "⇧" }
            if carbonModifiers & UInt32(cmdKey) != 0 { prefix += "⌘" }
            return "\(prefix)\(name)"
        }
    }

    private static func modifierDisplayName(keyCode: UInt16) -> String {
        switch keyCode {
        case UInt16(kVK_RightCommand): return "Right ⌘"
        case UInt16(kVK_Command): return "Left ⌘"
        case UInt16(kVK_Option): return "Left ⌥"
        case UInt16(kVK_RightOption): return "Right ⌥"
        case UInt16(kVK_Control): return "Left ⌃"
        case UInt16(kVK_RightControl): return "Right ⌃"
        case UInt16(kVK_Shift): return "Left ⇧"
        case UInt16(kVK_RightShift): return "Right ⇧"
        case UInt16(kVK_Function): return "Fn"
        default: return "Key \(keyCode)"
        }
    }

    // MARK: Reserved keys

    /// macOS-reserved combos the recorder must refuse (plan list).
    var isReserved: Bool {
        if kind == .bareKey {
            return Self.bareReservedKeyCodes.contains(keyCode)
        }
        guard kind == .chord else { return false }
        let commandOnly = UInt32(cmdKey)
        let commandShift = UInt32(cmdKey | shiftKey)
        if carbonModifiers == commandOnly, Self.reservedCommandKeyCodes.contains(keyCode) { return true }
        if carbonModifiers == commandShift, Self.reservedScreenshotKeyCodes.contains(keyCode) { return true }
        return false
    }

    /// 單一無修飾鍵的保留清單：系統鍵（空白／Tab／Return／Escape／Delete／方向鍵等）
    /// 不能當 bareKey——會佔用正常輸入或與系統行為衝突。字母／數字／標點可選。
    private static let bareReservedKeyCodes: Set<UInt32> = [
        UInt32(kVK_Space), UInt32(kVK_Tab), UInt32(kVK_Return),
        UInt32(kVK_Escape), UInt32(kVK_Delete), UInt32(kVK_ForwardDelete),
        UInt32(kVK_LeftArrow), UInt32(kVK_RightArrow),
        UInt32(kVK_UpArrow), UInt32(kVK_DownArrow),
        UInt32(kVK_Home), UInt32(kVK_End),
        UInt32(kVK_PageUp), UInt32(kVK_PageDown),
        UInt32(kVK_Help),
        UInt32(kVK_ANSI_KeypadClear), UInt32(kVK_ANSI_KeypadEnter),
    ]

    // ⌘Space ⌘Tab ⌘Q ⌘W ⌘C ⌘V ⌘X ⌘Z
    private static let reservedCommandKeyCodes: Set<UInt32> = [
        UInt32(kVK_Space), UInt32(kVK_Tab),
        UInt32(kVK_ANSI_Q), UInt32(kVK_ANSI_W), UInt32(kVK_ANSI_C),
        UInt32(kVK_ANSI_V), UInt32(kVK_ANSI_X), UInt32(kVK_ANSI_Z),
    ]

    // ⌘⇧3 ⌘⇧4 ⌘⇧5 (screenshots / screen recording)
    private static let reservedScreenshotKeyCodes: Set<UInt32> = [
        UInt32(kVK_ANSI_3), UInt32(kVK_ANSI_4), UInt32(kVK_ANSI_5),
    ]

    // MARK: Construction from captured events

    /// Carbon mask for an event's modifier flags (device-independent subset).
    static func carbonMask(from flags: NSEvent.ModifierFlags) -> UInt32 {
        let flags = flags.intersection(.deviceIndependentFlagsMask)
        var mask: UInt32 = 0
        if flags.contains(.control) { mask |= UInt32(controlKey) }
        if flags.contains(.option) { mask |= UInt32(optionKey) }
        if flags.contains(.shift) { mask |= UInt32(shiftKey) }
        if flags.contains(.command) { mask |= UInt32(cmdKey) }
        return mask
    }

    /// Build a chord spec from a captured keyDown. Returns nil when the key has
    /// no display name or no modifier is held (bare keys would eat normal typing).
    static func chord(from event: NSEvent) -> HotkeySpec? {
        let mask = carbonMask(from: event.modifierFlags)
        guard mask != 0 else { return nil }
        let keyCode = UInt32(event.keyCode)
        guard chordKeyNames[keyCode] != nil else { return nil }
        return HotkeySpec(kind: .chord, keyCode: keyCode, carbonModifiers: mask)
    }

    /// Build a bareKey spec from a captured keyDown with NO modifier held.
    /// 0.1.2：無修飾鍵的單一一般鍵；保留鍵檢查交給 `isReserved`（apply 時攔下）。
    static func bareKey(from event: NSEvent) -> HotkeySpec? {
        let mask = carbonMask(from: event.modifierFlags)
        guard mask == 0 else { return nil }
        let keyCode = UInt32(event.keyCode)
        guard chordKeyNames[keyCode] != nil else { return nil }
        return HotkeySpec(kind: .bareKey, keyCode: keyCode)
    }

    /// Named keys usable in chords (ANSI layout key codes).
    static let chordKeyNames: [UInt32: String] = [
        UInt32(kVK_ANSI_A): "A", UInt32(kVK_ANSI_S): "S", UInt32(kVK_ANSI_D): "D",
        UInt32(kVK_ANSI_F): "F", UInt32(kVK_ANSI_H): "H", UInt32(kVK_ANSI_G): "G",
        UInt32(kVK_ANSI_Z): "Z", UInt32(kVK_ANSI_X): "X", UInt32(kVK_ANSI_C): "C",
        UInt32(kVK_ANSI_V): "V", UInt32(kVK_ANSI_B): "B", UInt32(kVK_ANSI_Q): "Q",
        UInt32(kVK_ANSI_W): "W", UInt32(kVK_ANSI_E): "E", UInt32(kVK_ANSI_R): "R",
        UInt32(kVK_ANSI_Y): "Y", UInt32(kVK_ANSI_T): "T", UInt32(kVK_ANSI_1): "1",
        UInt32(kVK_ANSI_2): "2", UInt32(kVK_ANSI_3): "3", UInt32(kVK_ANSI_4): "4",
        UInt32(kVK_ANSI_6): "6", UInt32(kVK_ANSI_5): "5", UInt32(kVK_ANSI_Equal): "=",
        UInt32(kVK_ANSI_9): "9", UInt32(kVK_ANSI_7): "7", UInt32(kVK_ANSI_Minus): "-",
        UInt32(kVK_ANSI_8): "8", UInt32(kVK_ANSI_0): "0", UInt32(kVK_ANSI_RightBracket): "]",
        UInt32(kVK_ANSI_O): "O", UInt32(kVK_ANSI_U): "U", UInt32(kVK_ANSI_LeftBracket): "[",
        UInt32(kVK_ANSI_I): "I", UInt32(kVK_ANSI_P): "P", UInt32(kVK_Return): "Return",
        UInt32(kVK_ANSI_L): "L", UInt32(kVK_ANSI_J): "J", UInt32(kVK_ANSI_Quote): "'",
        UInt32(kVK_ANSI_K): "K", UInt32(kVK_ANSI_Semicolon): ";", UInt32(kVK_ANSI_Backslash): "\\",
        UInt32(kVK_ANSI_Comma): ",", UInt32(kVK_ANSI_Slash): "/", UInt32(kVK_ANSI_N): "N",
        UInt32(kVK_ANSI_M): "M", UInt32(kVK_ANSI_Period): ".", UInt32(kVK_Tab): "Tab",
        UInt32(kVK_Space): "Space", UInt32(kVK_ANSI_Grave): "`", UInt32(kVK_Delete): "Delete",
        UInt32(kVK_Escape): "Escape", UInt32(kVK_ANSI_KeypadEnter): "Enter",
        UInt32(kVK_F1): "F1", UInt32(kVK_F2): "F2", UInt32(kVK_F3): "F3",
        UInt32(kVK_F4): "F4", UInt32(kVK_F5): "F5", UInt32(kVK_F6): "F6",
        UInt32(kVK_F7): "F7", UInt32(kVK_F8): "F8", UInt32(kVK_F9): "F9",
        UInt32(kVK_F10): "F10", UInt32(kVK_F11): "F11", UInt32(kVK_F12): "F12",
        UInt32(kVK_LeftArrow): "←", UInt32(kVK_RightArrow): "→",
        UInt32(kVK_DownArrow): "↓", UInt32(kVK_UpArrow): "↑",
    ]
}

/// Owns the dictation hotkey: persisted settings, dual-engine listening
/// (NSEvent monitors for modifier keys, Carbon RegisterEventHotKey for chords),
/// hold/toggle semantics, and the dynamic hint strings shown across the UI.
///
/// Replaces the old PushToTalkHotkey. Default spec (modifier + hold) keeps the
/// previous behaviour byte-for-byte: press the right-hand Command key to start,
/// release to finish.
@MainActor
@Observable
final class HotkeyManager {
    static let shared = HotkeyManager()

    // MARK: Persisted settings

    var triggerMode: HotkeyTriggerMode {
        didSet {
            guard triggerMode != oldValue else { return }
            UserDefaults.standard.set(triggerMode.rawValue, forKey: Self.triggerModeKey)
        }
    }

    var dictationHotkey: HotkeySpec {
        didSet {
            guard dictationHotkey != oldValue else { return }
            Self.persist(dictationHotkey, key: Self.dictationHotkeyKey)
            reRegisterEngines()
        }
    }

    /// Second-slot hotkey driving the stage-4 voice-edit flow. Listened to
    /// whenever `editListeningEnabled` (default: right ⌘ + ⇧); changing the
    /// spec re-registers both engines.
    var editHotkey: HotkeySpec {
        didSet {
            guard editHotkey != oldValue else { return }
            Self.persist(editHotkey, key: Self.editHotkeyKey)
            reRegisterEngines()
        }
    }

    /// Master switch for the voice-edit hotkey (Settings toggle). Persisted.
    var editListeningEnabled: Bool {
        didSet {
            guard editListeningEnabled != oldValue else { return }
            UserDefaults.standard.set(editListeningEnabled, forKey: Self.editListeningEnabledKey)
            reRegisterEngines()
        }
    }

    // MARK: Triggers (always invoked on the main thread)

    var onHoldBegan: (() -> Void)?
    var onHoldEnded: (() -> Void)?
    /// A hold tap was invalidated by a chord key (e.g. ⌘ + C) — discard the session.
    var onHoldCancelled: (() -> Void)?
    var onToggle: (() -> Void)?
    /// Voice-edit hotkey press edge (plan §4). The controller decides whether
    /// the press arms an edit session or stops an in-flight one.
    var onEditHotkeyBegan: (() -> Void)?
    /// Voice-edit hotkey release edge (hold-to-stop; suppressed for taps, in
    /// which case the next press delivers the stop via `onEditHotkeyBegan`).
    var onEditHotkeyEnded: (() -> Void)?

    // MARK: State

    private(set) var isEnabled = false
    private(set) var isPaused = false
    /// Set when applying a hotkey failed (reserved key / chord already taken).
    var lastApplyError: String?

    /// User-visible engine health (never fail silently).
    private(set) var localMonitorInstalled = false
    private(set) var globalMonitorInstalled = false
    private(set) var eventTapInstalled = false
    private(set) var carbonHotkeyInstalled = false
    /// Last time a matching dictation-hotkey event was observed (even if ignored).
    private(set) var lastSignalAt: Date?
    /// Last time the hotkey actually fired begin/toggle.
    private(set) var lastTriggerAt: Date?
    /// Running apps that commonly steal modifier / dictation shortcuts.
    private(set) var competingAppNames: [String] = []
    /// Compact status line for Settings / banner.
    private(set) var healthSummary: String = "熱鍵未啟用"

    // MARK: Dynamic hint strings

    var displayName: String { dictationHotkey.displayName }

    /// True when global delivery is expected to work (AX + global path).
    var isGlobalDeliveryReady: Bool {
        AXIsProcessTrusted()
            && (eventTapInstalled || globalMonitorInstalled || carbonHotkeyInstalled)
    }

    // Chinese hints used by the new hotkey settings UI.
    var listeningHintText: String {
        triggerMode == .hold ? "放開 \(displayName) 結束" : "再按一次 \(displayName) 結束"
    }
    var idleHintText: String {
        triggerMode == .hold ? "按住 \(displayName) 開始說話" : "按一下 \(displayName) 開始說話"
    }

    // English strings kept in sync with the existing English chrome.
    var englishListeningStatusText: String {
        triggerMode == .hold
            ? "Listening — release \(displayName) to insert into the focused app."
            : "Listening — press \(displayName) again to insert into the focused app."
    }
    var englishResumeHintText: String {
        triggerMode == .hold
            ? "Hold \(displayName) to dictate again."
            : "Press \(displayName) to dictate again."
    }
    var englishHudListeningText: String {
        triggerMode == .hold
            ? "Release \(displayName) to insert"
            : "Press \(displayName) again to insert"
    }
    var englishIdlePlaceholderText: String {
        triggerMode == .hold
            ? "Hold \(displayName) in any app and speak — release to type. Or tap Dictate."
            : "Press \(displayName) in any app to speak, press again to type. Or tap Dictate."
    }
    var englishHeaderHintText: String {
        triggerMode == .hold
            ? "Hold \(displayName) anywhere → speak → release inserts text."
            : "Press \(displayName) anywhere → speak → press again inserts text."
    }
    var englishPrefToggleLabel: String {
        triggerMode == .hold
            ? "Push-to-talk with \(displayName)"
            : "Toggle dictation with \(displayName)"
    }
    var englishGlobalFeatureLabel: String {
        triggerMode == .hold
            ? "System-wide \(displayName) push-to-talk"
            : "System-wide \(displayName) dictation toggle"
    }
    var englishAccessibilityHintText: String {
        let feature = triggerMode == .hold ? "push-to-talk" : "dictation toggle"
        return "Enable Accessibility for global \(displayName) \(feature) (works in-app without it)."
    }

    // MARK: Tuning

    /// Toggle triggers closer than this are ignored (key bounce). Plan floor: 100 ms.
    private let toggleDebounceWindow = 0.1
    /// Carbon re-fires the hotkey on key auto-repeat; presses closer than this
    /// are treated as repeats.
    private let chordAutoRepeatWindow = 0.6
    /// A dirty hold shorter than this is a shortcut tap (e.g. ⌘ + C), not dictation.
    /// 0.1.2：0.35 → 0.2（錄製快捷鍵計畫：縮短誤判窗）。
    private let shortcutTapWindow = 0.2
    /// Edit-hotkey triggers closer than this belong to one gesture (the press
    /// can fire several engine edges while ⌘/⇧ are being released).
    private let editHotkeyDebounceWindow = 0.3
    /// A voice-edit hold shorter than this cannot be speech: its release edge
    /// is ignored and the session runs in press-press mode instead.
    private let editMinGestureHold = 0.25

    // MARK: Internals

    private static let triggerModeKey = "triggerModeRaw"
    private static let dictationHotkeyKey = "dictationHotkeyData"
    private static let editHotkeyKey = "editHotkeyData"
    private static let hotkeySignature = OSType(0x4350_544B) // 'CPTK'
    /// Carbon hotkey id for the edit chord (the dictation chord owns id 1).
    static let editChordID: UInt32 = 2
    private static let editListeningEnabledKey = "editListeningEnabled"

    private var flagsLocalMonitor: Any?
    private var flagsGlobalMonitor: Any?
    private var keyLocalMonitor: Any?
    private var keyGlobalMonitor: Any?
    /// Session-level flagsChanged tap (AX). More reliable than global NSEvent
    /// monitors when another dictation app is also listening.
    private var flagsEventTap: CFMachPort?
    private var flagsEventTapSource: CFRunLoopSource?

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRef: EventHotKeyRef?

    private var modifierActive = false
    private var modifierDirty = false
    /// The whole press gesture was suppressed (it belongs to the edit engine).
    private var modifierIgnored = false
    private var modifierDownDate = Date.distantPast

    private var chordBegan = false
    private var chordSawRelease = true
    private var lastChordPressDate = Date.distantPast

    private var lastToggleDate = Date.distantPast

    private var editFlagsLocalMonitor: Any?
    private var editFlagsGlobalMonitor: Any?
    // The Carbon event handler is shared with the dictation chord (see
    // `installCarbonHandlerIfNeeded`); only the hotkey ref is per-engine.
    private var editHotKeyRef: EventHotKeyRef?

    private var editGestureActive = false
    private var editChordDown = false
    private var editChordSawRelease = true
    private var editHotkeyDownDate = Date.distantPast
    private var lastEditHotkeyDate = Date.distantPast

    init() {
        let defaults = UserDefaults.standard
        // 0.1.3 任務 4：未設定時預設＝toggle（按一下開始／再按一下停止）；
        // 解析走 Core 純函式（DictationTogglePolicyTests 覆蓋）。
        triggerMode = HotkeyTriggerModePolicy.parse(
            raw: defaults.string(forKey: Self.triggerModeKey)
        ).flatMap { HotkeyTriggerMode(rawValue: $0.rawValue) } ?? .toggle
        dictationHotkey = Self.load(key: Self.dictationHotkeyKey) ?? HotkeySpec.defaultDictation
        editHotkey = Self.load(key: Self.editHotkeyKey) ?? HotkeySpec.defaultEdit
        // Voice-edit listening ships enabled (plan §4). Property observers do
        // not fire during init, so no engine churn happens here.
        editListeningEnabled = UserDefaults.standard.object(forKey: Self.editListeningEnabledKey) as? Bool ?? true
    }

    // MARK: Public control

    /// Enable/disable hotkey-driven dictation (driven by DictationController).
    func setEnabled(_ enabled: Bool) {
        let changed = isEnabled != enabled
        isEnabled = enabled
        // Always re-register when enabling: global monitors installed before
        // Accessibility was granted stay nil forever if we early-return.
        if changed || enabled {
            reRegisterEngines()
        } else {
            teardownEngines()
            refreshHealthSummary()
        }
    }

    /// Pause listening while the settings UI captures a new hotkey, so pressing
    /// the old hotkey to record it does not start a dictation.
    func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        if paused {
            teardownEngines()
            refreshHealthSummary()
        } else {
            reRegisterEngines()
        }
    }

    /// Force tear-down + reinstall (call after Accessibility TCC flips).
    func refreshRegistration() {
        reRegisterEngines()
    }

    /// Validate and commit a new dictation hotkey. Returns false (and fills
    /// `lastApplyError`) for reserved keys or chords already taken system-wide.
    @discardableResult
    func applyDictationHotkey(_ spec: HotkeySpec) -> Bool {
        lastApplyError = nil
        guard spec != dictationHotkey else { return true }
        if spec.isReserved {
            lastApplyError = "「\(spec.displayName)」是系統保留鍵，請改用其他按鍵。"
            return false
        }
        if clashesWithEditHotkey(spec) {
            lastApplyError = "錄音熱鍵不可與語音編輯熱鍵相同，請改用其他按鍵。"
            return false
        }
        if spec.kind == .chord, testChordRegistration(spec) != noErr {
            lastApplyError = "組合鍵「\(spec.displayName)」已被其他 App 佔用，請改用其他按鍵。"
            return false
        }
        dictationHotkey = spec
        return true
    }

    /// Validate and commit a new voice-edit hotkey. Chord kind can only be
    /// learned from a chord press and modifier kind from a bare modifier, so
    /// switching kinds auto-disables listening until the user re-enables it
    /// deliberately (mirrors the dictation guard).
    @discardableResult
    func applyEditHotkey(_ spec: HotkeySpec) -> Bool {
        lastApplyError = nil
        guard spec != editHotkey else { return true }
        if spec.isReserved {
            lastApplyError = "「\(spec.displayName)」是系統保留鍵，請改用其他按鍵。"
            return false
        }
        if clashesWithEditHotkey(spec) || sameAsDictation(spec) {
            lastApplyError = "語音編輯熱鍵不可與錄音熱鍵相同，請改用其他按鍵。"
            return false
        }
        if spec.kind == .chord, testChordRegistration(spec) != noErr {
            lastApplyError = "組合鍵「\(spec.displayName)」已被其他 App 佔用，請改用其他按鍵。"
            return false
        }
        // 0.1.2：kind 變更（含 bareKey 與 chord/modifier 互換）一律先關閉監聽，
        // 由使用者重新開啟——沿用既有守門語意。
        let kindChanged = spec.kind != editHotkey.kind
        if kindChanged {
            editListeningEnabled = false
        }
        editHotkey = spec
        return true
    }

    /// Chord↔chord or unshifted-modifier↔modifier identity: the two engines
    /// would fight over the same physical gesture. (A shift-gated edit spec
    /// deliberately coexists with the plain dictation modifier.)
    /// 0.1.2：bareKey↔bareKey 同 keyCode 也屬衝撞。
    private func clashesWithEditHotkey(_ spec: HotkeySpec) -> Bool {
        let edit = editHotkey
        if spec.kind == .chord, edit.kind == .chord {
            return spec.keyCode == edit.keyCode && spec.carbonModifiers == edit.carbonModifiers
        }
        if spec.kind == .modifier, edit.kind == .modifier, !edit.shiftGate {
            return spec.keyCode == edit.keyCode
        }
        if spec.kind == .bareKey, edit.kind == .bareKey {
            return spec.keyCode == edit.keyCode
        }
        return false
    }

    /// Cross-kind exact identity (same key with identical modifiers in both
    /// encodings can only happen chord-vs-chord, covered above; this guards
    /// the modifier spec matching a chord's base key with no shift gate).
    /// 0.1.2：bareKey 與無 shiftGate 的 modifier 同 keyCode 也攔下。
    private func sameAsDictation(_ spec: HotkeySpec) -> Bool {
        if spec.kind == .modifier, editHotkey.kind == .modifier, !spec.shiftGate {
            return spec.keyCode == dictationHotkey.keyCode
        }
        if spec.kind == .bareKey, dictationHotkey.kind == .bareKey {
            return spec.keyCode == dictationHotkey.keyCode
        }
        return false
    }

    /// True while the given physical modifier key is logically down.
    ///
    /// `CGEventSource.keyState` for right-hand modifiers is unreliable on some
    /// macOS builds (always false → total silent no-op). Fall back to the
    /// flagsChanged flag bit, using `wasActive` to disambiguate “broken HID on
    /// press” vs “this key released while the other-side modifier stays down”.
    static func isModifierKeyDown(spec: HotkeySpec, event: NSEvent, wasActive: Bool) -> Bool {
        let hidDown = CGEventSource.keyState(
            .hidSystemState,
            key: CGKeyCode(truncatingIfNeeded: spec.keyCode)
        )
        if hidDown { return true }

        guard let flag = modifierFlag(forKeyCode: spec.keyCode) else { return false }
        let flagOn = event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(flag)
        if !flagOn { return false }
        // HID up + flag on: either HID lied on press, or sibling modifier held.
        return !wasActive
    }

    /// 0.1.2：keyDown 收錄時需要判斷「按下修飾鍵的瞬間」——給 recorder 用。
    static func modifierFlag(forKeyCode keyCode: UInt32) -> NSEvent.ModifierFlags? {
        switch Int(keyCode) {
        case kVK_RightCommand, kVK_Command: return .command
        case kVK_RightOption, kVK_Option: return .option
        case kVK_RightControl, kVK_Control: return .control
        case kVK_RightShift, kVK_Shift: return .shift
        case kVK_Function: return .function
        default: return nil
        }
    }

    // MARK: Engine lifecycle

    private func reRegisterEngines() {
        teardownEngines()
        competingAppNames = Self.detectCompetingApps()
        guard !isPaused else {
            refreshHealthSummary()
            return
        }

        carbonHotkeyInstalled = false
        if isEnabled, dictationHotkey.kind == .chord {
            let status = registerChord(dictationHotkey, id: 1, ref: &hotKeyRef)
            if status != noErr {
                lastApplyError = "組合鍵「\(dictationHotkey.displayName)」已被其他 App 佔用（RegisterEventHotKey 失敗，代碼 \(status)）。請改用其他按鍵。"
                carbonHotkeyInstalled = false
            } else {
                carbonHotkeyInstalled = true
                lastApplyError = nil
            }
            chordBegan = false
            chordSawRelease = true
        }
        // 0.1.2 bareKey 不走 Carbon（RegisterEventHotKey 需修飾鍵遮罩），
        // 由 keyDown/keyUp monitor 驅動（handleKeyEdge 的 .bareKey 路徑）。
        if isEnabled, dictationHotkey.kind == .bareKey {
            chordBegan = false
            chordSawRelease = true
        }

        if editListeningEnabled, editHotkey.kind == .chord {
            let status = registerChord(editHotkey, id: Self.editChordID, ref: &editHotKeyRef)
            if status != noErr {
                lastApplyError = "語音編輯組合鍵「\(editHotkey.displayName)」已被其他 App 佔用（代碼 \(status)）。"
            }
            editChordDown = false
            editChordSawRelease = true
        }

        // One shared pair of flagsChanged monitors serves whichever engine
        // listens to a modifier spec; handlers self-guard on kind + enablement.
        let needsFlags = (isEnabled && dictationHotkey.kind == .modifier)
            || (editListeningEnabled && editHotkey.kind == .modifier)
        if needsFlags {
            installFlagsMonitors()
        }
        // keyDown feeds the dirty flag (modifier kind) and drives bareKey
        // (0.1.2); keyUp ends chord/bareKey holds for both the dictation and
        // the voice-edit chord.
        if isEnabled || editListeningEnabled {
            installKeyEdgeMonitors()
        }

        refreshHealthSummary()
    }

    private func teardownEngines() {
        if let flagsLocalMonitor {
            NSEvent.removeMonitor(flagsLocalMonitor)
            self.flagsLocalMonitor = nil
        }
        if let flagsGlobalMonitor {
            NSEvent.removeMonitor(flagsGlobalMonitor)
            self.flagsGlobalMonitor = nil
        }
        if let keyLocalMonitor {
            NSEvent.removeMonitor(keyLocalMonitor)
            self.keyLocalMonitor = nil
        }
        if let keyGlobalMonitor {
            NSEvent.removeMonitor(keyGlobalMonitor)
            self.keyGlobalMonitor = nil
        }
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let editHotKeyRef {
            UnregisterEventHotKey(editHotKeyRef)
            self.editHotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
        localMonitorInstalled = false
        globalMonitorInstalled = false
        eventTapInstalled = false
        carbonHotkeyInstalled = false
        removeFlagsEventTap()
        modifierActive = false
        modifierDirty = false
        modifierIgnored = false
        chordBegan = false
        editGestureActive = false
        editChordDown = false
    }

    private func installFlagsMonitors() {
        flagsLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            // NSEvent monitors run on the main thread; hop explicitly for Swift 6.
            MainActor.assumeIsolated {
                self?.handleFlagsChanged(event)
            }
            return event
        }
        localMonitorInstalled = flagsLocalMonitor != nil

        // Prefer CGEvent tap for global delivery (Typeless-style). Fall back to
        // NSEvent global monitor when the tap cannot be created.
        if installFlagsEventTap() {
            globalMonitorInstalled = true
        } else {
            flagsGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.handleFlagsChanged(event)
                }
            }
            globalMonitorInstalled = flagsGlobalMonitor != nil
        }

        if isEnabled, dictationHotkey.kind == .modifier, !eventTapInstalled, !globalMonitorInstalled {
            let ax = AXIsProcessTrusted()
            lastApplyError = ax
                ? "全域熱鍵監聽安裝失敗（可能被其他 App 的事件攔截佔用）。請改用 Right ⌥／Fn，或關閉其他聽寫 App 的快捷鍵後按「重新掛載熱鍵」。"
                : "系統未授權輔助使用：全域 \(displayName) 無法監聽，也就無法「講完直接出字」。請到系統設定開啟 Without Typing 輔助使用。"
        } else if isEnabled, dictationHotkey.kind == .modifier, !AXIsProcessTrusted() {
            lastApplyError = "未開輔助使用：\(displayName) 只在 Without Typing 視窗內有效，無法在其他 App 聽寫並插入文字。"
        } else if eventTapInstalled || globalMonitorInstalled {
            // Clear stale install errors once a global path is live.
            if lastApplyError?.contains("全域熱鍵") == true
                || lastApplyError?.contains("未開輔助使用") == true
                || lastApplyError?.contains("未授權輔助使用") == true {
                lastApplyError = nil
            }
        }
    }

    @discardableResult
    private func installFlagsEventTap() -> Bool {
        removeFlagsEventTap()
        guard AXIsProcessTrusted() else { return false }

        let mask = CGEventMask(1 << CGEventType.flagsChanged.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: hotkeyFlagsEventTapCallback,
            userInfo: refcon
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        flagsEventTap = tap
        flagsEventTapSource = source
        eventTapInstalled = true
        return true
    }

    private func removeFlagsEventTap() {
        if let tap = flagsEventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = flagsEventTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        flagsEventTapSource = nil
        flagsEventTap = nil
        eventTapInstalled = false
    }

    /// Re-enable after macOS disables the tap on timeout.
    fileprivate func reenableFlagsEventTapIfNeeded() {
        guard let tap = flagsEventTap else { return }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    fileprivate func handleFlagsChangedFromEventTap(_ event: NSEvent) {
        handleFlagsChanged(event)
    }

    private func installKeyEdgeMonitors() {
        keyLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleKeyEdge(event)
            }
            return event
        }
        keyGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleKeyEdge(event)
            }
        }
        if keyLocalMonitor != nil { localMonitorInstalled = true }
        if keyGlobalMonitor != nil { globalMonitorInstalled = true }
    }

    private func refreshHealthSummary() {
        competingAppNames = Self.detectCompetingApps()
        guard isEnabled else {
            healthSummary = "熱鍵已關閉（設定裡的 Push-to-talk / Toggle 未勾選）"
            return
        }
        if isPaused {
            healthSummary = "熱鍵暫停中（正在錄製新快捷鍵）"
            return
        }

        var parts: [String] = []
        let ax = AXIsProcessTrusted()
        switch dictationHotkey.kind {
        case .modifier:
            parts.append(localMonitorInstalled ? "App 內監聽✓" : "App 內監聽✗")
            if eventTapInstalled {
                parts.append("全域 EventTap✓")
            } else if globalMonitorInstalled {
                parts.append("全域監聽✓")
            } else if ax {
                parts.append("全域監聽✗（已授權輔助使用但仍失敗）")
            } else {
                parts.append("全域監聽✗（未開輔助使用）")
            }
            parts.append("手勢：\(triggerMode == .hold ? "按住→放開插入" : "按一下開始／再按插入")")
        case .chord:
            parts.append(carbonHotkeyInstalled ? "Carbon 熱鍵✓" : "Carbon 熱鍵✗（可能被佔用）")
        case .bareKey:
            // 0.1.2：bareKey 靠 keyDown/keyUp monitor；全域送達仍需輔助使用。
            parts.append(localMonitorInstalled ? "App 內監聽✓" : "App 內監聽✗")
            if ax {
                parts.append("全域可達✓（輔助使用已授權）")
            } else {
                parts.append("全域監聽✗（未開輔助使用）")
            }
            parts.append("手勢：\(triggerMode == .hold ? "按住→放開插入" : "按一下開始／再按插入")")
        }

        if let lastSignalAt {
            let ago = Int(Date().timeIntervalSince(lastSignalAt))
            parts.append(ago < 2 ? "剛收到按鍵" : "上次按鍵訊號 \(ago)s 前")
        } else {
            parts.append("尚未收到 \(displayName) 訊號 — 請在目標 App 按住該鍵測試")
        }

        if !competingAppNames.isEmpty {
            parts.append("可能衝突：\(competingAppNames.joined(separator: "、"))（會搶 \(displayName)）")
        }

        healthSummary = parts.joined(separator: " · ")
    }

    /// 已知會搶走修飾鍵／聽寫快捷鍵的 App（偵測衝突用）。
    private static let competitorBundleIDs: [(id: String, name: String)] = [
        ("now.typeless.desktop", "Typeless"),
        ("com.superwhisper.app", "Superwhisper"),
        ("com.superwhisper.superwhisper", "Superwhisper"),
        ("com.wispr.flow", "Wispr Flow"),
        ("com.goodsnooze.macwhisper", "MacWhisper"),
        ("com.openai.chat", "ChatGPT"),
    ]

    static func detectCompetingApps() -> [String] {
        let running = Set(
            NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        )
        return competitorBundleIDs.compactMap { entry in
            running.contains(entry.id) ? entry.name : nil
        }
    }

    // MARK: Carbon chord registration

    private func registerChord(_ spec: HotkeySpec, id: UInt32, ref: inout EventHotKeyRef?) -> OSStatus {
        guard installCarbonHandlerIfNeeded() else { return OSStatus(paramErr) }
        let hotKeyID = EventHotKeyID(signature: Self.hotkeySignature, id: id)
        return RegisterEventHotKey(spec.keyCode, spec.carbonModifiers, hotKeyID, GetEventDispatcherTarget(), 0, &ref)
    }

    /// Probe registration on a throwaway id so the UI can warn before switching.
    private func testChordRegistration(_ spec: HotkeySpec) -> OSStatus {
        var probeRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            spec.keyCode,
            spec.carbonModifiers,
            EventHotKeyID(signature: Self.hotkeySignature, id: 3),
            GetEventDispatcherTarget(),
            0,
            &probeRef
        )
        if let probeRef {
            UnregisterEventHotKey(probeRef)
        }
        return status
    }

    private func installCarbonHandlerIfNeeded() -> Bool {
        if eventHandlerRef != nil { return true }
        var eventSpec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let userData = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetEventDispatcherTarget(),
            hotKeyPressedEventHandler,
            1,
            &eventSpec,
            userData,
            &eventHandlerRef
        )
        return status == noErr
    }

    // MARK: Event handling

    private func handleFlagsChanged(_ event: NSEvent) {
        handleEditFlagsChanged(event)
        handleDictationFlagsChanged(event)
    }

    private func handleDictationFlagsChanged(_ event: NSEvent) {
        let spec = dictationHotkey
        // 0.1.3 任務 4：keyCode 精確比對（左右隔離，走 Core 純函式
        // DictationTogglePolicy.matches——右⌘ spec 只認 54、左⌘ 55 不觸發）。
        guard isEnabled, spec.kind == .modifier,
              DictationTogglePolicy.matches(
                eventKeyCode: UInt32(event.keyCode), specKeyCode: spec.keyCode)
        else { return }

        lastSignalAt = Date()
        let down = Self.isModifierKeyDown(spec: spec, event: event, wasActive: modifierActive)
        if down, !modifierActive {
            // Shift gate: when the dictation trigger and a shift-gated edit
            // trigger share the same key (the shipped default Right ⌘ vs
            // Right ⌘ + ⇧) and ⇧ went down first, the gesture belongs to the
            // edit engine. Ignore press AND release for dictation.
            if editGateSharesDictationKey, Self.shiftPhysicallyDown {
                modifierActive = true
                modifierIgnored = true
                refreshHealthSummary()
                return
            }
            modifierActive = true
            modifierDirty = false
            modifierDownDate = Date()
            lastTriggerAt = Date()
            if triggerMode == .hold {
                onHoldBegan?()
            }
            refreshHealthSummary()
        } else if !down, modifierActive {
            modifierActive = false
            let wasIgnored = modifierIgnored
            let wasDirty = modifierDirty
            modifierDirty = false
            modifierIgnored = false
            if wasIgnored {
                refreshHealthSummary()
                return
            }
            let heldFor = Date().timeIntervalSince(modifierDownDate)
            switch triggerMode {
            case .hold:
                if wasDirty, heldFor < shortcutTapWindow {
                    // The gesture was really a shortcut tap (e.g. ⌘ + C): undo the
                    // accidental start instead of finishing a phantom dictation.
                    onHoldCancelled?()
                } else {
                    onHoldEnded?()
                }
            case .toggle:
                // 0.1.3 任務 4：dirty tap 與 debounce 判定改走 Core 純函式
                // DictationTogglePolicy.evaluateRelease（測試覆蓋見
                // DictationTogglePolicyTests）；語意不變：骯髒手勢不觸發、
                // debounce 擋鍵彈跳雙觸發。
                let now = Date()
                guard DictationTogglePolicy.evaluateRelease(
                    dirty: wasDirty, now: now,
                    lastToggleDate: lastToggleDate, debounce: toggleDebounceWindow) == .fire
                else {
                    refreshHealthSummary()
                    return
                }
                lastToggleDate = now
                lastTriggerAt = now
                onToggle?()
            }
            refreshHealthSummary()
        } else {
            refreshHealthSummary()
        }
    }

    private func handleKeyEdge(_ event: NSEvent) {
        handleEditChordKeyEdge(event)

        let spec = dictationHotkey
        if spec.kind == .modifier {
            // Chord filter: any non-modifier key typed while the hotkey modifier
            // is held disqualifies this gesture (e.g. ⌘ + C must not dictate).
            if event.type == .keyDown, modifierActive {
                modifierDirty = true
            }
            return
        }

        // 0.1.2 bareKey：與 chord 同路徑——keyDown 起始（Carbon 不走，見 apply 註解），
        // keyUp 結束；沿用 chordBegan/chordSawRelease 語意。
        if spec.kind == .bareKey {
            guard event.keyCode == UInt16(clamping: spec.keyCode) else { return }
            if event.type == .keyDown {
                // 系統自動Repeat：自上次 trigger 不足 debounce 窗視為重複。
                let now = Date()
                guard now.timeIntervalSince(lastChordPressDate) >= toggleDebounceWindow else { return }
                lastChordPressDate = now
                lastSignalAt = now
                guard !chordBegan else { return }
                chordBegan = true
                lastTriggerAt = now
                if triggerMode == .hold {
                    onHoldBegan?()
                } else {
                    guard now.timeIntervalSince(lastToggleDate) >= toggleDebounceWindow else {
                        refreshHealthSummary()
                        return
                    }
                    lastToggleDate = now
                    onToggle?()
                }
                refreshHealthSummary()
            } else if event.type == .keyUp {
                chordSawRelease = true
                guard chordBegan, triggerMode == .hold else { return }
                chordBegan = false
                onHoldEnded?()
            }
            return
        }

        // Chord kind: watch for the physical keyUp of the chord's key so hold
        // mode can finish on release and press de-duplication knows cycle edges.
        guard event.keyCode == UInt16(clamping: spec.keyCode) else { return }
        if event.type == .keyUp {
            chordSawRelease = true
            guard chordBegan, triggerMode == .hold else { return }
            chordBegan = false
            onHoldEnded?()
        }
    }

    /// Carbon fired the chord hotkey (press edge). Called on the main thread by
    /// `hotKeyPressedEventHandler`.
    fileprivate func handleChordPressed() {
        let now = Date()
        lastSignalAt = now
        let sinceLastPress = now.timeIntervalSince(lastChordPressDate)
        lastChordPressDate = now

        // macOS re-fires the hotkey on key auto-repeat. If no keyUp was observed
        // since the last press (global keyUp monitors need Accessibility), treat
        // rapid re-presses as repeats.
        if !chordSawRelease, sinceLastPress < chordAutoRepeatWindow {
            refreshHealthSummary()
            return
        }
        chordSawRelease = false

        switch triggerMode {
        case .hold:
            if !chordBegan {
                chordBegan = true
                lastTriggerAt = now
                onHoldBegan?()
            } else {
                // Press-press fallback: without a visible keyUp (no Accessibility)
                // a second press ends the hold.
                chordBegan = false
                chordSawRelease = true
                onHoldEnded?()
            }
        case .toggle:
            guard now.timeIntervalSince(lastToggleDate) >= toggleDebounceWindow else {
                refreshHealthSummary()
                return
            }
            lastToggleDate = now
            lastTriggerAt = now
            onToggle?()
        }
        refreshHealthSummary()
    }

    /// Voice-edit chord release edge, tracked independently of the dictation
    /// spec. ⌘Z undo of a pasted edit stays native to the target app.
    private func handleEditChordKeyEdge(_ event: NSEvent) {
        guard editListeningEnabled, editHotkey.kind == .chord,
              event.type == .keyUp, event.keyCode == UInt16(clamping: editHotkey.keyCode)
        else { return }
        editChordSawRelease = true
        guard editChordDown, editGestureActive else { return }
        editChordDown = false
        editGestureActive = false
        guard Date().timeIntervalSince(editHotkeyDownDate) >= editMinGestureHold else { return }
        onEditHotkeyEnded?()
    }

    /// Carbon fired the voice-edit chord (press edge). Hold-to-stop ends on
    /// keyUp when Accessibility exposes it; otherwise a second press ends the
    /// session (press-press fallback, same policy as the dictation chord).
    fileprivate func handleEditChordPressed() {
        let now = Date()
        let sinceLastPress = now.timeIntervalSince(lastEditHotkeyDate)
        lastEditHotkeyDate = now

        if !editChordSawRelease, sinceLastPress < chordAutoRepeatWindow {
            return
        }
        editChordSawRelease = false

        if editGestureActive {
            editGestureActive = false
            editChordDown = false
            editChordSawRelease = true
            onEditHotkeyEnded?()
        } else {
            editGestureActive = true
            editChordDown = true
            editHotkeyDownDate = now
            onEditHotkeyBegan?()
        }
    }

    // MARK: Voice-edit modifier gesture

    private func handleEditFlagsChanged(_ event: NSEvent) {
        let spec = editHotkey
        guard editListeningEnabled, spec.kind == .modifier else { return }

        let keyCode = event.keyCode
        let isGateKey = keyCode == UInt16(clamping: spec.keyCode)
        let isShiftKey = keyCode == UInt16(kVK_Shift) || keyCode == UInt16(kVK_RightShift)
        guard isGateKey || (spec.shiftGate && isShiftKey) else { return }

        if editGestureBothKeysDown(event: event) {
            if editGestureActive {
                // Press-press stop: the first press was a tap whose release
                // edge was suppressed (< editMinGestureHold), so a new press
                // ends the session.
                editGestureActive = false
                onEditHotkeyEnded?()
            } else {
                let now = Date()
                guard now.timeIntervalSince(lastEditHotkeyDate) >= editHotkeyDebounceWindow else { return }
                lastEditHotkeyDate = now
                editGestureActive = true
                editHotkeyDownDate = now
                onEditHotkeyBegan?()
            }
        } else if editGestureActive {
            editGestureActive = false
            let heldFor = Date().timeIntervalSince(editHotkeyDownDate)
            // A tap shorter than editMinGestureHold cannot be speech: keep
            // the session alive and let the next press stop it (press-press).
            guard heldFor >= editMinGestureHold else { return }
            onEditHotkeyEnded?()
        }
    }

    /// Current physical state of every key the edit modifier spec needs.
    private func editGestureBothKeysDown(event: NSEvent) -> Bool {
        let spec = editHotkey
        let gateDown = Self.isModifierKeyDown(
            spec: HotkeySpec(kind: .modifier, keyCode: spec.keyCode, shiftGate: false),
            event: event,
            wasActive: editGestureActive
        )
        guard gateDown else { return false }
        if !spec.shiftGate { return true }
        return Self.shiftPhysicallyDown
            || event.modifierFlags.contains(.shift)
    }

    /// True when the dictation trigger and a shift-gated edit trigger share
    /// the same modifier key (the shipped default: Right ⌘ vs Right ⌘ + ⇧).
    private var editGateSharesDictationKey: Bool {
        editListeningEnabled
            && editHotkey.kind == .modifier && editHotkey.shiftGate
            && dictationHotkey.kind == .modifier
            && editHotkey.keyCode == dictationHotkey.keyCode
    }

    private static var shiftPhysicallyDown: Bool {
        CGEventSource.keyState(.hidSystemState, key: CGKeyCode(kVK_Shift))
            || CGEventSource.keyState(.hidSystemState, key: CGKeyCode(kVK_RightShift))
    }

    // MARK: Persistence

    private static func persist(_ spec: HotkeySpec, key: String) {
        guard let data = try? JSONEncoder().encode(spec) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    private static func load(key: String) -> HotkeySpec? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(HotkeySpec.self, from: data)
    }
}

/// Carbon hotkey callback. Runs on the main event loop of the app target, so
/// assuming MainActor isolation is safe. `userData` is the owning manager.
nonisolated private func hotKeyPressedEventHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let userData else { return noErr }
    let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
    // The one Carbon handler is shared by both chords; dispatch on hotkey id.
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr else { return noErr }
    MainActor.assumeIsolated {
        if hotKeyID.id == HotkeyManager.editChordID {
            manager.handleEditChordPressed()
        } else {
            manager.handleChordPressed()
        }
    }
    return noErr
}

/// CGEvent tap for flagsChanged. `listenOnly` so we never swallow the key for
/// other apps; dispatch onto the main queue for HotkeyManager.
nonisolated private func hotkeyFlagsEventTapCallback(
    _ proxy: CGEventTapProxy,
    _ type: CGEventType,
    _ event: CGEvent,
    _ refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }

    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        DispatchQueue.main.async {
            let manager = Unmanaged<HotkeyManager>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated {
                manager.reenableFlagsEventTapIfNeeded()
            }
        }
        return Unmanaged.passUnretained(event)
    }

    guard type == .flagsChanged, let nsEvent = NSEvent(cgEvent: event) else {
        return Unmanaged.passUnretained(event)
    }

    DispatchQueue.main.async {
        let manager = Unmanaged<HotkeyManager>.fromOpaque(refcon).takeUnretainedValue()
        MainActor.assumeIsolated {
            manager.handleFlagsChangedFromEventTap(nsEvent)
        }
    }
    return Unmanaged.passUnretained(event)
}
