// DictationShare.swift — 鍵盤 ↔ 主 App 的聽寫共享通道（App Group＋Darwin 通知）
// 沿用 WithoutTypingCore 已有的 WireMessage／ResultMessage／StopMessage 與常數；
// 讀寫一律用「取出即清除」（take），避免同一筆結果插兩次。
import Foundation
import CoreFoundation

public enum DictationShare {
    private static var defaults: UserDefaults? {
        CoreStorage.defaults
    }

    private enum Keys {
        static let result = "withouttyping.dictation-result"
        static let stop = "withouttyping.dictation-stop"
        static let start = "withouttyping.dictation-start"
        static let heartbeat = "withouttyping.session-heartbeat"   // 與 AudioSessionKeeper.heartbeatKey 同值
    }

    private static func postDarwin(_ name: String) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(name as CFString),
            nil, nil, true)
    }

    // 主 App → 鍵盤：發佈最終結果
    public static func publishResult(_ message: ResultMessage) {
        guard let defaults else { return }
        if let data = try? JSONEncoder().encode(WireMessage.wrap(message)) {
            defaults.set(data, forKey: Keys.result)
        }
        postDarwin(WithoutTypingDarwinNotification.updateFromApp)
    }

    // 鍵盤：偷看結果（只讀不刪；比對成功才呼叫 takeResult() 取出）
    public static func peekResult() -> ResultMessage? {
        guard let defaults, let data = defaults.data(forKey: Keys.result) else { return nil }
        guard let wire = try? JSONDecoder().decode(WireMessage.self, from: data),
              case .result(let message) = wire.payload else { return nil }
        return message
    }

    // 鍵盤：取出結果（取出後清除，避免重複插入）
    public static func takeResult() -> ResultMessage? {
        guard let defaults, let data = defaults.data(forKey: Keys.result) else { return nil }
        defaults.removeObject(forKey: Keys.result)
        guard let wire = try? JSONDecoder().decode(WireMessage.self, from: data),
              case .result(let message) = wire.payload else { return nil }
        return message
    }

    // 鍵盤 → 主 App：請求停止錄音
    public static func requestStop(_ message: StopMessage) {
        guard let defaults else { return }
        if let data = try? JSONEncoder().encode(WireMessage.wrap(message)) {
            defaults.set(data, forKey: Keys.stop)
        }
        postDarwin(WithoutTypingDarwinNotification.commandFromKeyboard)
    }

    // 主 App：取出停止請求（取出後清除）
    public static func takeStopRequest() -> StopMessage? {
        guard let defaults, let data = defaults.data(forKey: Keys.stop) else { return nil }
        defaults.removeObject(forKey: Keys.stop)
        guard let wire = try? JSONDecoder().decode(WireMessage.self, from: data),
              case .stop(let message) = wire.payload else { return nil }
        return message
    }

    // 鍵盤 → 主 App：請求開始錄音（主 App 在背景、session 還活著時用；寫入後發 Darwin 叫醒主 App）
    public static func requestStart(_ message: StartMessage) {
        guard let defaults else { return }
        if let data = try? JSONEncoder().encode(WireMessage.wrap(message)) {
            defaults.set(data, forKey: Keys.start)
        }
        postDarwin(WithoutTypingDarwinNotification.commandFromKeyboard)
    }

    // 主 App：取出開始請求（取出後清除，避免同一輪開兩次）
    public static func takeStartRequest() -> StartMessage? {
        guard let defaults, let data = defaults.data(forKey: Keys.start) else { return nil }
        defaults.removeObject(forKey: Keys.start)
        guard let wire = try? JSONDecoder().decode(WireMessage.self, from: data),
              case .start(let message) = wire.payload else { return nil }
        return message
    }

    // 鍵盤：主 App 的聽寫 session 還活著嗎？（心跳在 maxAge 秒內＝活著）
    public static func isSessionAlive(maxAge: TimeInterval = 3) -> Bool {
        guard let defaults else { return false }
        let beat = defaults.double(forKey: Keys.heartbeat)
        guard beat > 0 else { return false }
        return Date().timeIntervalSince1970 - beat < maxAge
    }
}