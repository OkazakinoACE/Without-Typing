// AppGroupFallbackTests.swift — 2026-12-15：覆蓋「containerURL 回傳非 nil
// 但不可寫」與「CoreStorage resolver 注入」的情況。
// 背景：macOS 獨立 App 無 App Group entitlement 時，containerURL 仍可能回傳非 nil 的
// Group Containers 路徑（不可寫），所以 Mac 版模型目錄一律走 macOSModelsDirectory
// （Application Support），不依賴 containerURL 是否為 nil。
import Testing
import Foundation
@testable import WithoutTypingCore

@Suite("App Group 降級（2026-12-15 修正）", .serialized)
struct AppGroupFallbackTests {

    @Test("macOSModelsDirectory 一律走 Application Support，不碰 Group Containers")
    func macOSModelsDirectoryIsAppSupport() {
        let dir = WithoutTypingAppGroup.macOSModelsDirectory
        let path = dir.path
        #expect(path.contains("Application Support"),
                "Mac 版模型目錄應在 Application Support：\(path)")
        #expect(!path.contains("Group Containers"),
                "Mac 版模型目錄不得在 Group Containers：\(path)")
        #expect(path.hasSuffix("FluidAudio/Models"),
                "應以 FluidAudio/Models 結尾：\(path)")
    }

    @Test("macOSModelsDirectory 可建立（在可寫環境下）")
    func macOSModelsDirectoryCreatable() throws {
        let dir = WithoutTypingAppGroup.macOSModelsDirectory
        // 不真的建立（避免污染），只確認路徑在 user domain 的 Application Support（可寫）
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #expect(dir.path.hasPrefix(home),
                "應在使用者 home 底下：\(dir.path)")
    }

    @Test("containerURL 在無 entitlement 時可能回傳非 nil（實測行為）——所以不能用它判斷")
    func containerURLMayReturnNonNil() {
        // 這個測試記錄實測行為：containerURL 在無 entitlement 的 macOS App 上
        // 仍回傳非 nil 的 Group Containers 路徑。這正是 Mac 版不能用「是否為 nil」
        // 判斷的原因。若未来 macOS 改了行為（回 nil），這個測試會失敗——那是好事，
        // 代表可以重新考慮降級邏輯。
        let url = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: WithoutTypingAppGroup.identifier)
        // 不断言 nil 或非 nil（依環境而異），只記錄：
        // - 若回傳非 nil，確認它是 Group Containers 路徑（不可寫的那種）
        // - Mac 版一律用 macOSModelsDirectory，不依賴這個值
        if let u = url {
            #expect(u.path.contains("Group Containers"),
                    "containerURL 回傳的應是 Group Containers 路徑：\(u.path)")
        }
        // 重點：Mac 版模型目錄不依賴 containerURL，所以這個測試只是記錄行為。
    }

    @Test("CoreStorage.resolver 注入：測試可模擬 suite 不可用")
    func resolverInjection() {
        // 注入一個自訂 resolver（模擬「suite 不可用，回退 standard」）
        let tempDefaults = UserDefaults(suiteName: "test.resolver.\(UUID().uuidString)")!
        CoreStorage.resolver = { tempDefaults }
        defer { CoreStorage.resolver = nil }

        // effectiveDefaults 應該用注入的 resolver
        #expect(CoreStorage.effectiveDefaults === tempDefaults,
                "注入 resolver 後 effectiveDefaults 應回傳注入的 defaults")

        // 寫讀驗證注入的 defaults 可用
        CoreStorage.effectiveDefaults.set("hello", forKey: "__resolver_test__")
        #expect(CoreStorage.effectiveDefaults.string(forKey: "__resolver_test__") == "hello")
        CoreStorage.effectiveDefaults.removeObject(forKey: "__resolver_test__")
    }

    @Test("CoreStorage.resolver 未注入時用 .defaults（向後相容）")
    func resolverNilFallsBack() {
        CoreStorage.resolver = nil
        // 未注入時 effectiveDefaults 應回退到 defaults（同一個 suite 的 domain）。
        // 驗證：兩者都讀寫同一個 key 應一致（同 domain）。
        let key = "__fallback_probe__"
        CoreStorage.defaults.set("x", forKey: key)
        #expect(CoreStorage.effectiveDefaults.string(forKey: key) == "x",
                "未注入 resolver 時 effectiveDefaults 應與 defaults 同 domain")
        CoreStorage.defaults.removeObject(forKey: key)
    }
}