// WithoutTypingApp.swift — 主 App 進入點（接鍵盤錄音的 URL scheme）
import SwiftUI

@main
struct WithoutTypingApp: App {
    @State private var showDictation = false
    @State private var showDictionaryFromURL = false
    @StateObject private var dictationModel = DictationViewModel()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .sheet(isPresented: $showDictation) {
                    NavigationStack { DictationView(model: dictationModel) }
                }
                .sheet(isPresented: $showDictionaryFromURL) {
                    NavigationStack { DictionaryView() }
                }
                .onOpenURL { url in
                    if url.scheme == "withouttyping", url.host == "dictionary" {
                        showDictionaryFromURL = true
                        return
                    }
                    guard url.scheme == "withouttyping",
                          url.host == "record",
                          let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
                          let idStr = comps.queryItems?.first(where: { $0.name == "requestId" })?.value,
                          let id = UUID(uuidString: idStr) else { return }
                    showDictation = true
                    Task { await dictationModel.startFromKeyboard(requestId: id) }
                }
                .task {
                    // 讓鍵盤能用：模型下載到 App Group。失敗不擋 App，鍵盤會顯示「請先開主 App」。
                    _ = try? await FluidAudioASRLoader.loadModels()
                }
        }
    }
}
