import SwiftUI
import WithoutTypingCore

/// 單筆辨識結果詳細頁（P0-4）：從詞庫頁「最近的辨識結果」點進來。
/// 「插入的文字」可選取（UITextView 包成 UIViewRepresentable 才能拿到選取範圍），
/// 選取後一鍵把選取的字填進「錯字」框；「辨識原文」預設收合、只供參考。
struct RecordDetailView: View {
    let record: DictationRecord

    @State private var selection = ""
    @State private var wrong = ""
    @State private var right = ""
    @State private var showRaw = false
    @State private var added = false
    @State private var confirmSingleChar = false
    // P2-2：「修正這段文字」——預填插入的文字，使用者手動改後儲存→learn()
    @State private var editing = false
    @State private var editedText = ""
    @State private var learned = false
    @State private var confirmSingleCharLearner = false

    var body: some View {
        Form {
            Section("插入的文字（可選取）") {
                SelectableTextView(text: record.final, selection: $selection)
                    .frame(minHeight: 60)
            }
            // P2-2 B-1：修正這段文字（呼叫 DictionaryLearner.learn）
            Section {
                if !editing {
                    Button("修正這段文字") {
                        editedText = record.final
                        editing = true
                        learned = false
                    }
                } else {
                    TextEditor(text: $editedText)
                        .frame(minHeight: 80)
                        .font(.body)
                    Button("儲存修正（學習差異）") { learn() }
                        .disabled(editedText == record.final)
                    Button("取消") {
                        editing = false
                        editedText = ""
                    }
                    .foregroundStyle(.secondary)
                }
                if learned {
                    Label("已學習（到個人詞庫頁查看「學習到的詞」）", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.callout)
                }
            } header: {
                Text("修正這段文字（自動學習）")
            } footer: {
                Text("改完儲存後，系統會把你改動的地方學成候選詞條；不會自動改潤飾行為，由你在詞庫頁決定要不要加入。")
            }
            Section("辨識原文（參考）") {
                Button(showRaw ? "收合原文" : "展開原文") { showRaw.toggle() }
                    .font(.caption)
                if showRaw {
                    Text(record.raw)
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }
            }
            Section("加進詞庫") {
                if !selection.isEmpty {
                    Button("把選取的字設為錯字（「\(selection.trimmingCharacters(in: .whitespaces))」）") {
                        wrong = selection.trimmingCharacters(in: .whitespaces)
                    }
                }
                TextField("錯字（常被聽錯的寫法）", text: $wrong)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("正確寫法", text: $right)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("加入詞庫") { add() }
                    .disabled(trimmed(wrong).isEmpty || trimmed(right).isEmpty)
                if added {
                    Label("已加入", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.callout)
                }
            }
        }
        .navigationTitle("辨識結果")
        .alert("單一字元的替換可能誤傷其他句子，確定要加入嗎？", isPresented: $confirmSingleChar) {
            Button("確定加入") { commit() }
            Button("取消", role: .cancel) {}
        }
        .alert("學習到的差異有單一字元，可能誤傷其他句子，確定要學習嗎？", isPresented: $confirmSingleCharLearner) {
            Button("確定學習") { commitLearn() }
            Button("取消", role: .cancel) {}
        }
    }

    private func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces) }

    private func add() {
        let w = trimmed(wrong), r = trimmed(right)
        guard !w.isEmpty, !r.isEmpty else { return }
        if w.count == 1 {
            confirmSingleChar = true   // 安全檢查：單一字元先確認
        } else {
            commit()
        }
    }

    private func commit() {
        let entry = DictionaryEntry(wrong: trimmed(wrong), right: trimmed(right))
        PersonalDictionary.save(PersonalDictionary.upsert(entry, in: PersonalDictionary.load()))
        wrong = ""
        right = ""
        added = true
    }

    // P2-2 B-1：儲存修正→learn(original:edited:)
    private func learn() {
        // 單一字元差異先確認（沿用加詞庫的安全檢查）
        let pairs = DictionaryLearner.diffPairs(original: record.final, edited: editedText)
        let hasSingleChar = pairs.contains { $0.from.count == 1 || $0.to.count == 1 }
        if hasSingleChar {
            confirmSingleCharLearner = true
        } else {
            commitLearn()
        }
    }

    private func commitLearn() {
        _ = DictionaryLearner.learn(original: record.final, edited: editedText)
        editing = false
        editedText = ""
        learned = true
    }
}

/// 可選取的文字視圖：isEditable=false、isSelectable=true，
/// 用 selectionDidChangeNotification 回報目前選取範圍的文字。
struct SelectableTextView: UIViewRepresentable {
    let text: String
    @Binding var selection: String

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.text = text
        tv.isEditable = false
        tv.isSelectable = true
        tv.font = .systemFont(ofSize: 17)
        tv.autocorrectionType = .no
        // 選取範圍變化通知（UIKit 名稱字串，避免直接引用可能不存在的常數）
        let selName = NSNotification.Name("UIResponderTextViewSelectionDidChangeNotification")
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.selectionChanged(_:)),
            name: selName, object: tv)
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        if tv.text != text { tv.text = text }
    }

    static func dismantleUIView(_ tv: UITextView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    final class Coordinator: NSObject {
        @Binding var selection: String
        init(selection: Binding<String>) { _selection = selection }
        @objc func selectionChanged(_ note: Notification) {
            guard let tv = note.object as? UITextView,
                  let range = tv.selectedTextRange,
                  let text = tv.text else { return }
            // 用 selectedText 直接取選取文字（最穩、不碰 UITextPosition 換算）。
            selection = tv.text(in: range) ?? ""
        }
    }
}