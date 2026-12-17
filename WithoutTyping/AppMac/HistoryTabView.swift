// HistoryTabView.swift — 歷史紀錄區（Mac 版，2026-12-15 S4，MAC_PARITY #14）
// 歷史紀錄區：收起式 DisclosureGroup 內嵌主窗口；
// 搜尋欄、清空、逐筆「再複製／載入編輯／刪除」；usedModel 顯示 sparkles 圖示。
//
// 資料來源是 WithoutTypingCore 的 DictationHistory
// （search／updatePolished／remove／clear，200 筆、最新在前）；「載入編輯」
// 載入主窗口編輯區，存回時走 updatePolished
// 的「記住修正」流程，Mac 版以歷史欄位更新為主）。
import WithoutTypingCore
import SwiftUI

struct HistoryTabView: View {
    @Bindable var controller: DictationController
    /// 主窗口傳入的「載入編輯」回呼（把該筆 final 填進編輯區）。
    var onLoadToEditor: ((DictationRecord) -> Void)?

    @State private var searchText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("歷史紀錄（\(allCount)）")
                    .font(.headline)
                Spacer()
                Button("清空") {
                    controller.clearHistory()
                    reload()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(allCount == 0)
                .help("刪除全部歷史紀錄")
            }

            HStack(spacing: 8) {
                TextField("搜尋歷史紀錄", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: searchText) { _, _ in reload() }
                if !searchText.isEmpty {
                    Button("清除搜尋") {
                        searchText = ""
                        reload()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if results.isEmpty {
                Text(placeholderText)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(results) { record in
                            HistoryEntryRow(
                                record: record,
                                onCopy: { copyRecord(record) },
                                onLoad: { onLoadToEditor?(record) },
                                onDelete: {
                                    controller.removeHistory(id: record.id)
                                    reload()
                                }
                            )
                            .padding(10)
                            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: 260)
            }
        }
        .padding(.top, 4)
        .onAppear { reload() }
    }

    // MARK: - 資料（DictationHistory：最新在前、大小寫／全半角不敏感搜尋）

    @State private var allRecords: [DictationRecord] = []
    @State private var searchResults: [DictationRecord] = []

    private var allCount: Int { allRecords.count }
    private var results: [DictationRecord] { searchText.isEmpty ? allRecords : searchResults }

    private func reload() {
        allRecords = DictationHistory.load()
        searchResults = DictationHistory.search(searchText)
    }

    private func copyRecord(_ record: DictationRecord) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(record.final, forType: .string)
        controller.statusMessage = "已複製這筆紀錄到剪貼簿。"
    }

    private var placeholderText: String {
        if allRecords.isEmpty {
            return "尚未有紀錄。每次聽寫完成後會自動存入這裡。"
        }
        return "找不到符合「\(searchText)」的紀錄。"
    }
}

private struct HistoryEntryRow: View {
    let record: DictationRecord
    let onCopy: () -> Void
    let onLoad: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(record.date, format: .dateTime.year().month().day().hour().minute())
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if record.usedModel == true {
                        Image(systemName: "sparkles")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .help("有走過模型潤飾路徑")
                    }
                }
                Text(record.final)
                    .font(.callout)
                    .lineLimit(3)
                    .textSelection(.enabled)
                if !record.raw.isEmpty, record.raw != record.final {
                    Text("原文：\(record.raw)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 4)

            VStack(spacing: 6) {
                Button("再複製") {
                    onCopy()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("複製潤飾文字到剪貼簿")

                Button("載入編輯") {
                    onLoad()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("載入到編輯區，可修改後存回（更新這筆的潤飾結果）")

                Button(role: .destructive) {
                    onDelete()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("刪除這筆紀錄")
            }
        }
    }
}