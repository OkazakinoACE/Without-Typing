import Foundation
import Observation

/// Editable tone prompts + chip order (Application Support JSON).
/// Tone prompt store（Mac 版）。
/// The iOS original reads/writes the active tone via a shared suite
/// (App Group UserDefaults); on Mac we use `UserDefaults.standard` instead,
/// and we do NOT import a shared module (Core must stay self-contained).
public struct TonePrompt: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var prompt: String
    /// Lower = earlier in UI chip order.
    public var sortOrder: Int

    public init(id: UUID = UUID(), title: String, prompt: String, sortOrder: Int) {
        self.id = id
        self.title = title
        self.prompt = prompt
        self.sortOrder = sortOrder
    }
}

@MainActor
@Observable
public final class TonePromptStore {
    /// UserDefaults key for the currently active tone title .
    public static let activeToneTitleKey = "toneActiveTitle"

    public private(set) var tones: [TonePrompt] = []

    private let fileURL: URL
    private let defaults: UserDefaults

    /// Callers inject `fileURL` / `defaults`; defaults keep tests hermetic.
    public init(fileURL: URL? = nil, defaults: UserDefaults = .standard) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = base
                .appendingPathComponent("Without Typing", isDirectory: true)
                .appendingPathComponent("tone-prompts.json")
        }
        self.defaults = defaults
        load()
    }

    public var ordered: [TonePrompt] {
        tones.sorted { $0.sortOrder < $1.sortOrder }
    }

    public var activeToneTitle: String {
        defaults.string(forKey: Self.activeToneTitleKey)
            ?? ordered.first?.title
            ?? "自然口語"
    }

    public func setActiveToneTitle(_ title: String) {
        defaults.set(title, forKey: Self.activeToneTitleKey)
    }

    public func promptText(forTitle title: String) -> String? {
        ordered.first(where: { $0.title == title })?.prompt
    }

    public func upsert(_ tone: TonePrompt) {
        if let idx = tones.firstIndex(where: { $0.id == tone.id }) {
            tones[idx] = tone
        } else {
            tones.append(tone)
        }
        normalizeOrder()
        save()
    }

    public func remove(id: UUID) {
        tones.removeAll { $0.id == id }
        normalizeOrder()
        save()
    }

    public func move(fromOffsets: IndexSet, toOffset: Int) {
        var ordered = ordered
        let moving = fromOffsets.sorted().map { ordered[$0] }
        for index in fromOffsets.sorted(by: >) {
            ordered.remove(at: index)
        }
        var insertAt = toOffset
        for index in fromOffsets.sorted() where index < toOffset {
            insertAt -= 1
        }
        insertAt = max(0, min(insertAt, ordered.count))
        ordered.insert(contentsOf: moving, at: insertAt)
        for (idx, tone) in ordered.enumerated() {
            if let i = tones.firstIndex(where: { $0.id == tone.id }) {
                tones[i].sortOrder = idx
            }
        }
        save()
    }

    public func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            tones = Self.defaultTones()
            save()
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            tones = try JSONDecoder().decode([TonePrompt].self, from: data)
            if tones.isEmpty {
                tones = Self.defaultTones()
                save()
            }
        } catch {
            tones = Self.defaultTones()
        }
    }

    public func save() {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(ordered)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            // Best-effort.
        }
    }

    private func normalizeOrder() {
        let sorted = ordered
        for (idx, tone) in sorted.enumerated() {
            if let i = tones.firstIndex(where: { $0.id == tone.id }) {
                tones[i].sortOrder = idx
            }
        }
    }

    public static func defaultTones() -> [TonePrompt] {
        [
            TonePrompt(
                title: "自然口語",
                prompt: "保持自然口語、通順可貼上；刪贅詞、補標點，不要長篇改寫。",
                sortOrder: 0
            ),
            TonePrompt(
                title: "潤飾",
                prompt: "潤飾選取／逐字稿：補標點、去掉贅詞，保持原意。",
                sortOrder: 1
            ),
            TonePrompt(
                title: "委婉",
                prompt: "改成更委婉、客氣的語氣，不要改變事實。",
                sortOrder: 2
            ),
            TonePrompt(
                title: "精簡",
                prompt: "精簡文字，保留重點，刪除冗言。",
                sortOrder: 3
            ),
            TonePrompt(
                title: "英譯",
                prompt: "翻譯成自然英文，只輸出譯文。",
                sortOrder: 4
            ),
            TonePrompt(
                title: "日譯",
                prompt: "翻譯成自然日文，只輸出譯文。",
                sortOrder: 5
            )
        ]
    }
}
