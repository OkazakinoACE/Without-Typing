// OnboardingView.swift — P2-4：首次啟動引導（純 SwiftUI＋SF Symbols，不加圖片資源）
//
// 三頁：怎麼啟用鍵盤、怎麼授權麥克風、怎麼設定。
// 首次啟動由 HomeView 依 @AppStorage("withouttyping.onboarding-done") 自動蓋上；
// 「開始使用」或「跳過」都寫入標記，之後不再出現（首頁「重看使用教學」可隨時重看）。
// 標記直接寫 UserDefaults.standard（與 @AppStorage 同一份、同一 key）。
import SwiftUI

struct OnboardingView: View {
    @Binding var isShown: Bool
    @State private var page = 0

    /// 三頁內容：圖示＋標題＋內文（全部 SF Symbols，不加圖片資源）
    private let pages: [(icon: String, title: String, body: String)] = [
        (
            icon: "keyboard",
            title: "啟用 Without Typing 鍵盤",
            body: "到 設定 → 一般 → 鍵盤 → 鍵盤，新增「Without Typing」。\n\n再到 設定 → 一般 → 鍵盤 → Without Typing，打開「允許完整取用」——沒有打開的話，鍵盤無法讀取輸入框、也無法錄音。"
        ),
        (
            icon: "mic.fill",
            title: "授權麥克風",
            body: "第一次按錄音鍵時，系統會跳出麥克風權限視窗，請選「允許」。\n\n若不小心拒絕過：到 設定 → 隱私權與安全性 → 麥克風，找到 Without Typing 打開。"
        ),
        (
            icon: "slider.horizontal.3",
            title: "開始使用",
            body: "在任意 App 的輸入框叫出 Without Typing 鍵盤，按「● 開始錄音」說話、再按一次停止，文字會自動潤飾後插入。\n\n左下角可按語言鍵（中／英／日）；「個人詞庫」可以把常聽錯的字記下來，之後自動改正。"
        ),
    ]

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            let current = pages[page]
            Image(systemName: current.icon)
                .font(.system(size: 64))
                .foregroundStyle(.tint)
            Text(current.title)
                .font(.title.bold())
            Text(current.body)
                .font(.body)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 32)
            Spacer()

            // 頁面指示點
            HStack(spacing: 8) {
                ForEach(0..<pages.count, id: \.self) { i in
                    Circle()
                        .fill(i == page ? Color.accentColor : Color.secondary.opacity(0.3))
                        .frame(width: 8, height: 8)
                }
            }

            if page < pages.count - 1 {
                Button {
                    withAnimation { page += 1 }
                } label: {
                    Text("下一步")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.horizontal, 32)
            } else {
                Button {
                    complete()
                } label: {
                    Text("開始使用")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.horizontal, 32)
            }

            Button("跳過") {
                complete()
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.bottom, 16)
        }
    }

    /// 寫入首次啟動標記（完成或跳過都算完成）
    private func complete() {
        UserDefaults.standard.set(true, forKey: "withouttyping.onboarding-done")
        isShown = false
    }
}

#Preview {
    OnboardingView(isShown: .constant(true))
}