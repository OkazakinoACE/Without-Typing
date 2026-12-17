import Foundation
import Testing
@testable import WithoutTypingCore

@MainActor
struct TonePromptStoreTests {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("wt-tones-\(UUID().uuidString).json")
    }

    @Test func loadsSixDefaultTonesOnFirstRun() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }

        let store = TonePromptStore(fileURL: url)
        #expect(store.ordered.count == 6)
        #expect(store.ordered.first?.title == "自然口語")
        #expect(store.promptText(forTitle: "英譯")?.contains("英文") == true)
        // File was persisted on first load.
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func activeToneUsesInjectedDefaultsNotSharedIPC() throws {
        let url = tempURL()
        let suiteName = "TonePromptStoreTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            try? FileManager.default.removeItem(at: url)
            defaults.removePersistentDomain(forName: suiteName)
        }

        let store = TonePromptStore(fileURL: url, defaults: defaults)
        // Default falls back to first ordered tone.
        #expect(store.activeToneTitle == "自然口語")
        store.setActiveToneTitle("委婉")
        #expect(store.activeToneTitle == "委婉")
        #expect(defaults.string(forKey: TonePromptStore.activeToneTitleKey) == "委婉")
    }

    @Test func upsertRemoveAndPersistenceReload() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }

        let store = TonePromptStore(fileURL: url)
        let tone = TonePrompt(title: "測試語氣", prompt: "測試用提示", sortOrder: 99)
        store.upsert(tone)
        #expect(store.promptText(forTitle: "測試語氣") == "測試用提示")

        let reloaded = TonePromptStore(fileURL: url)
        #expect(reloaded.promptText(forTitle: "測試語氣") == "測試用提示")

        reloaded.remove(id: tone.id)
        #expect(reloaded.promptText(forTitle: "測試語氣") == nil)

        let reloaded2 = TonePromptStore(fileURL: url)
        #expect(reloaded2.promptText(forTitle: "測試語氣") == nil)
        // Defaults survive: removing one tone keeps the rest.
        #expect(reloaded2.ordered.count == 6)
    }

    @Test func corruptedFileFallsBackToDefaults() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not json".utf8).write(to: url)

        let store = TonePromptStore(fileURL: url)
        #expect(store.ordered.count == 6)
    }
}
