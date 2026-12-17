// HomeView.swift — 主 App 首頁（辨識語言／個人詞庫／模型狀態／快速開始／功能總覽／語音聽寫）
//
// 首次啟動自動蓋 onboarding；完成後不再出現（可從本頁「重看使用教學」再看）。

import SwiftUI
import WithoutTypingCore

struct HomeView: View {
    @State private var dictationLanguage = DictationLanguage.current
    @State private var showDictionary = false

    // MARK: - 首次啟動標記與 onboarding

    /// 首次啟動標記：沒跑過 onboarding 就自動蓋上去；完成後寫入不再出現。
    @AppStorage("withouttyping.onboarding-done") private var onboardingDone = false
    @State private var showOnboarding = false
    @State private var modelFilesReady = false

    var body: some View {
        NavigationStack {
            Form {
                languageSection
                dictionarySection
                modelStatusSection
                quickStartSection
                featureSection
            }
            .navigationTitle("Without Typing")
            .sheet(isPresented: $showOnboarding) {
                OnboardingView(isShown: $showOnboarding)
            }
            .sheet(isPresented: $showDictionary) {
                NavigationStack { DictionaryView() }
            }
            .onAppear {
                // 首次啟動：沒完成過 onboarding 就自動蓋上去（完成後不再出現）。
                if !onboardingDone { showOnboarding = true }
            }
        }
    }

    // MARK: - 模型下載狀態（首頁顯示；鍵盤依賴同一份模型）

    private var modelStatusSection: some View {
        Section("模型狀態") {
            if modelFilesReady {
                Label("辨識模型已就緒，鍵盤可直接使用", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Label("首次使用前請保持網路暢通：模型會下載到 App 內，之後鍵盤離線可用",
                      systemImage: "arrow.down.circle.fill")
                    .foregroundStyle(.orange)
            }
            Text("模型由本 App 下載（一次、約需網路），Keyboard Extension 只讀取、不下載。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .onAppear { refreshModelStatus() }
    }

    // MARK: - 快速開始（大錄音鍵＋狀態）

    private var quickStartSection: some View {
        Section("快速開始") {
            NavigationLink {
                DictationView(model: DictationViewModel())
            } label: {
                Label("語音聽寫：錄音 → 辨識 → 潤飾", systemImage: "mic.badge.plus")
                    .font(.headline)
                    .padding(.vertical, 8)
            }
            Text(modelFilesReady
                 ? "模型已就緒。在任何 App 叫出 Without Typing 鍵盤即可聽寫；下方也可先在 App 內試用。"
                 : "模型尚未下載：先在本頁按「開啟語音聽寫」或打開主 App 讓模型下載完成，鍵盤才能離線辨識。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 功能總覽（純 SF Symbols）

    private var featureSection: some View {
        Section("功能總覽") {
            Label("鍵盤內直接聽寫：在任何 App 叫出 Without Typing 鍵盤，按「開始錄音」說話即可插字", systemImage: "keyboard")
            Label("中／英／日聽寫：支援自動偵測，鍵盤左下角語言鍵或下方設定可切換", systemImage: "globe.asia.australia.fill")
            Label("自動潤飾：口誤自我更正合併、去贅字、簡體轉繁體、標點全形化", systemImage: "sparkles")
            Label("個人詞庫：常被聽錯的字記一筆，之後辨識完自動改正（見上方「個人詞庫」）", systemImage: "character.book.closed.fill")
            Label("翻譯模式：按鍵盤「譯」鍵，把聽寫內容翻成目標語言", systemImage: "text.badge.translate")
            Label("語氣句尾：按「嗎？」鍵，一鍵把遊標前句子收尾成「。嗎？」", systemImage: "text.bubble.fill")
            Label("原稿／潤飾切換：聽寫完按「↺ 原稿」可還原成未潤飾的版本", systemImage: "arrow.uturn.backward")
        }
        .font(.footnote)
    }

    // MARK: - 模型狀態檢查與首次啟動

    /// 模型三檔是否都已在 App Group（鍵盤依賴同一份；主 App 下載一次即可）。
    private func refreshModelStatus() {
        guard let dir = WithoutTypingAppGroup.sharedModelsDirectory?
            .appendingPathComponent("cohere-transcribe-2.0-nano/q8", isDirectory: true) else {
            modelFilesReady = false
            return
        }
        let fm = FileManager.default
        modelFilesReady = ["cohere_encoder.mlmodelc",
                           "cohere_decoder_cache_external_v3.mlmodelc",
                           "vocab.json"]
            .allSatisfy { fm.fileExists(atPath: dir.appendingPathComponent($0).path) }
    }

    // MARK: - 個人詞庫

    private var dictionarySection: some View {
        Section("個人詞庫") {
            Button("開啟個人詞庫") { showDictionary = true }
            Text("把常被聽錯的字記下來，之後辨識完會自動改成正確寫法。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 辨識語言

    private var languageSection: some View {
        Section("辨識語言") {
            Picker("主要語言", selection: $dictationLanguage) {
                ForEach(DictationLanguage.allCases, id: \.self) { lang in
                    Text(lang.label).tag(lang)
                }
            }
            .onChange(of: dictationLanguage) { _, newValue in
                DictationLanguage.current = newValue
            }
            Text("自動：整句英文或日文會自己判斷。中文夾英文單字時，選「中文」通常比較準。鍵盤左下角的語言鍵也能切換。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}
