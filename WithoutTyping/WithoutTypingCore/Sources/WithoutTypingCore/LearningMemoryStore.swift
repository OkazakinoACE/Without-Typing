import Foundation

/// One remembered edit: model output → user-preferred text.
public struct CorrectionMemory: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var from: String
    public var to: String
    public var count: Int
    public var updatedAt: Date

    public init(id: UUID = UUID(), from: String, to: String, count: Int = 1, updatedAt: Date = Date()) {
        self.id = id
        self.from = from
        self.to = to
        self.count = count
        self.updatedAt = updatedAt
    }
}

/// Preferred spelling / phrase for polish prompts.
public struct DictionaryTerm: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var phrase: String
    public var note: String?
    public var updatedAt: Date

    public init(id: UUID = UUID(), phrase: String, note: String? = nil, updatedAt: Date = Date()) {
        self.id = id
        self.phrase = phrase
        self.note = note
        self.updatedAt = updatedAt
    }
}

public struct LearningMemorySnapshot: Codable, Equatable, Sendable {
    public var corrections: [CorrectionMemory]
    public var dictionary: [DictionaryTerm]

    public init(corrections: [CorrectionMemory] = [], dictionary: [DictionaryTerm] = []) {
        self.corrections = corrections
        self.dictionary = dictionary
    }
}

/// 裝置端學習記憶（修正記憶＋自訂詞彙），JSON 存 Application Support。
/// 預設路徑：Application Support/Without Typing/learning-memory.json（2026-12-15 S4：
/// 注入式 fileURL ctor 保留給測試用）。
@MainActor
@Observable
public final class LearningMemoryStore {
    public private(set) var snapshot = LearningMemorySnapshot()

    private let fileURL: URL
    private let maxCorrections = 40
    private let maxPromptCorrections = 12
    private let maxPromptDictionary = 40

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = base
                .appendingPathComponent("Without Typing", isDirectory: true)
                .appendingPathComponent("learning-memory.json")
        }
        load()
    }

    public func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            snapshot = LearningMemorySnapshot()
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            snapshot = try JSONDecoder().decode(LearningMemorySnapshot.self, from: data)
        } catch {
            snapshot = LearningMemorySnapshot()
        }
    }

    public func save() {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            // Best-effort persistence; polish still works without disk write.
        }
    }

    /// Remember a user edit of polished output (before copy/paste or explicit accept).
    @discardableResult
    public func rememberCorrection(from baseline: String, to edited: String) -> Bool {
        let from = baseline.trimmingCharacters(in: .whitespacesAndNewlines)
        let to = edited.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !from.isEmpty, !to.isEmpty, from != to else { return false }

        if let idx = snapshot.corrections.firstIndex(where: { $0.from == from && $0.to == to }) {
            snapshot.corrections[idx].count += 1
            snapshot.corrections[idx].updatedAt = Date()
        } else if let idx = snapshot.corrections.firstIndex(where: { $0.from == from }) {
            snapshot.corrections[idx].to = to
            snapshot.corrections[idx].count += 1
            snapshot.corrections[idx].updatedAt = Date()
        } else {
            snapshot.corrections.insert(CorrectionMemory(from: from, to: to), at: 0)
        }

        snapshot.corrections.sort { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.updatedAt > rhs.updatedAt
        }
        if snapshot.corrections.count > maxCorrections {
            snapshot.corrections = Array(snapshot.corrections.prefix(maxCorrections))
        }
        save()
        return true
    }

    @discardableResult
    public func addDictionaryTerm(_ phrase: String, note: String? = nil) -> Bool {
        let trimmed = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if let idx = snapshot.dictionary.firstIndex(where: {
            $0.phrase.compare(trimmed, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame
        }) {
            snapshot.dictionary[idx].phrase = trimmed
            snapshot.dictionary[idx].note = note
            snapshot.dictionary[idx].updatedAt = Date()
        } else {
            snapshot.dictionary.insert(DictionaryTerm(phrase: trimmed, note: note), at: 0)
        }
        save()
        return true
    }

    public func removeDictionaryTerm(id: UUID) {
        snapshot.dictionary.removeAll { $0.id == id }
        save()
    }

    public func removeCorrection(id: UUID) {
        snapshot.corrections.removeAll { $0.id == id }
        save()
    }

    /// Soft constraints block injected into polish prompts (bounded size).
    public func promptConstraintsBlock() -> String {
        var lines: [String] = []

        let dict = Array(snapshot.dictionary.prefix(maxPromptDictionary))
        if !dict.isEmpty {
            lines.append("使用者自訂詞彙／偏好拼寫（請優先採用）：")
            for term in dict {
                if let note = term.note, !note.isEmpty {
                    lines.append("- \(term.phrase)（\(note)）")
                } else {
                    lines.append("- \(term.phrase)")
                }
            }
        }

        let corrections = Array(snapshot.corrections.prefix(maxPromptCorrections))
        if !corrections.isEmpty {
            if !lines.isEmpty { lines.append("") }
            lines.append("使用者曾做過的修正（類似情況請跟著改，但不要生造內容）：")
            for item in corrections {
                let from = truncate(item.from, limit: 120)
                let to = truncate(item.to, limit: 120)
                lines.append("- 「\(from)」→「\(to)」")
            }
        }

        return lines.joined(separator: "\n")
    }

    private func truncate(_ text: String, limit: Int) -> String {
        if text.count <= limit { return text }
        return String(text.prefix(limit)) + "…"
    }
}
