import Foundation
import Testing
@testable import WithoutTypingCore

struct LearningMemoryStoreTests {
    @Test @MainActor
    func remembersCorrectionAndBuildsPromptHints() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("wt-learning-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let store = LearningMemoryStore(fileURL: url)
        #expect(store.rememberCorrection(from: "明天開會", to: "明天開會。") == true)
        #expect(store.addDictionaryTerm("岡崎源") == true)
        #expect(store.snapshot.corrections.count == 1)
        #expect(store.snapshot.dictionary.count == 1)

        let block = store.promptConstraintsBlock()
        #expect(block.contains("岡崎源"))
        #expect(block.contains("明天開會"))

        let reloaded = LearningMemoryStore(fileURL: url)
        #expect(reloaded.snapshot.dictionary.first?.phrase == "岡崎源")
        #expect(reloaded.snapshot.corrections.first?.to == "明天開會。")
    }

    @Test @MainActor
    func ignoresNoOpCorrection() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("wt-learning-noop-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = LearningMemoryStore(fileURL: url)
        #expect(store.rememberCorrection(from: "同一句", to: "同一句") == false)
        #expect(store.snapshot.corrections.isEmpty)
    }
}
