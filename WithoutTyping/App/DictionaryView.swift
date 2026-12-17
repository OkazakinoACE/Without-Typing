import SwiftUI
import WithoutTypingCore

/// 個人詞庫：新增／刪除「常被聽錯的寫法 → 正確寫法」，並列出最近的辨識結果方便找錯字。
struct DictionaryView: View {
    @State private var entries: [DictionaryEntry] = PersonalDictionary.load()
    @State private var history: [DictationRecord] = DictationHistory.load()
    @State private var wrong = ""
    @State private var right = ""
    // P2-2 B-2：學習到的詞（候選、未核准的不影響潤飾）
    @State private var learned: [LearnedCandidate] = []
    @State private var confirmSingleCharLearned: LearnedCandidate? = nil

    var body: some View {
        List {
            Section("新增修正") {
                TextField("常被聽錯的寫法（例如 still be）", text: $wrong)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("正確寫法（例如 stupid）", text: $right)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("加入詞庫") { add() }
                    .disabled(trimmed(wrong).isEmpty || trimmed(right).isEmpty)
            }
            Section("我的詞庫（\(entries.count)）") {
                if entries.isEmpty {
                    Text("還沒有詞條").foregroundStyle(.secondary)
                }
                ForEach(entries) { e in
                    HStack {
                        Text(e.wrong).foregroundStyle(.secondary)
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        Text(e.right)
                    }
                }
                .onDelete { idx in
                    entries.remove(atOffsets: idx)
                    PersonalDictionary.save(entries)
                }
            }
            // P2-2 B-2：學習到的詞——錯→對、次數、加入詞庫、可移除。
            // from 或 to 為空的候選不列出（B-3）；已核准（applied）的不再列出。
            Section("學習到的詞（尚未影響潤飾）") {
                let visible = learned.filter { c in
                    !c.applied
                        && !c.from.trimmingCharacters(in: .whitespaces).isEmpty
                        && !c.to.trimmingCharacters(in: .whitespaces).isEmpty
                }
                if visible.isEmpty {
                    Text("還沒有學習到的詞（在辨識結果頁按「修正這段文字」學習）")
                        .foregroundStyle(.secondary)
                }
                ForEach(visible) { c in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(c.from).foregroundStyle(.secondary)
                                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                                Text(c.to)
                            }
                            Text("×\(c.count)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("加入詞庫") { addToDictionary(c) }
                            .font(.callout)
                        Button(role: .destructive) {
                            DictionaryLearner.remove(candidate: c)
                            reloadLearned()
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            Section("最近的辨識結果（點進detail一鍵加詞庫）") {
                if history.isEmpty {
                    Text("還沒有紀錄").foregroundStyle(.secondary)
                }
                ForEach(Array(history.reversed())) { r in
                    NavigationLink {
                        RecordDetailView(record: r)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(r.final).textSelection(.enabled)
                            Text(r.date, style: .relative)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("個人詞庫")
        .onAppear {
            entries = PersonalDictionary.load()
            history = DictationHistory.load()
            reloadLearned()
        }
        .alert(item: $confirmSingleCharLearned) { c in
            Alert(
                title: Text("單一字元的學習詞可能誤傷其他句子"),
                message: Text("「\(c.from)」→「\(c.to)」加入詞庫後會比對到所有出現的位置。確定加入嗎？"),
                primaryButton: .destructive(Text("確定加入")) {
                    commitAddToDictionary(c)
                },
                secondaryButton: .cancel()
            )
        }
    }

    private func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces) }

    private func reloadLearned() {
        learned = DictionaryLearner.load()
    }

    // B-2：加入詞庫（單一字元先確認；加入後 markApplied、不再列出）
    private func addToDictionary(_ c: LearnedCandidate) {
        if c.from.count == 1 || c.to.count == 1 {
            confirmSingleCharLearned = c
        } else {
            commitAddToDictionary(c)
        }
    }

    private func commitAddToDictionary(_ c: LearnedCandidate) {
        let entry = DictionaryEntry(wrong: c.from, right: c.to)
        PersonalDictionary.save(PersonalDictionary.upsert(entry, in: PersonalDictionary.load()))
        DictionaryLearner.markApplied(c)
        entries = PersonalDictionary.load()
        reloadLearned()
    }

    private func add() {
        let w = trimmed(wrong), r = trimmed(right)
        entries.removeAll { $0.wrong.caseInsensitiveCompare(w) == .orderedSame }
        entries.append(DictionaryEntry(wrong: w, right: r))
        PersonalDictionary.save(entries)
        wrong = ""
        right = ""
    }
}