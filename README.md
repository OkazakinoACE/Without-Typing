# Without Typing

> 語言自由、記錄自由，不應該被金錢壟斷。

Without Typing 是一個完全本地執行的語音聽寫 App：iOS 鍵盤擴充＋Mac 選單列 App，
按一個快捷鍵就能在任何 App 裡說話、把語音變成正式文字。辨識與潤飾都在裝置上
完成，沒有雲端、沒有帳號、沒有訂閱。

- **iOS**：主 App＋鍵盤擴充。在主 App 下載模型一次後，鍵盤在任何 App 的輸入框
  叫出來就能聽寫（需要「允許完整取用」）。
- **macOS**：選單列 App。設定一個全域快捷鍵（支援自訂、可選單鍵／組合鍵），
  按住或按一次開始說話，放開後字會自動貼到你遊標所在的地方。

## 需求

> **本專案只給 Apple 使用者，完整功能必須在 Apple 本地模型（Apple Intelligence）可用的裝置上使用。**

- **iPhone**：要支援 Apple Intelligence 的機型，並升級到 iOS 27 以上。
- **Mac**：要 Apple Silicon（M1 以上），並升級到 macOS 26 以上。不支援 Intel Mac。
- 要在「設定 → Apple Intelligence 與 Siri」開啟 Apple Intelligence；裝置語言和 Siri 語言
  要設成同一種支援的語言，也要留足夠的儲存空間。
- 支援機型以 Apple 官方清單為準：https://support.apple.com/121115
- 不支援 Windows、Linux、Android 或較舊的 Apple 裝置。
- **沒有 Apple Intelligence 時**：AI 潤飾不能用，只剩基本辨識與簡轉繁。
- Xcode 27（免費版即可，不需要付費開發者帳號才能建置）

## 取得原始碼

```bash
git clone https://github.com/OkazakinoACE/Without-typing.git
cd Without-typing/WithoutTyping
```

`WithoutTyping/` 目錄下就是 Xcode 專案根（`WithoutTyping.xcodeproj` 已隨原始碼
附上，不需要另外安裝 XcodeGen）。

## 建置前：登入自己的 Apple ID 並改設定

1. 用 Xcode 打開專案：`open WithoutTyping.xcodeproj`。
2. Xcode → Settings → Accounts → `＋` → 選 Apple ID，登入**你自己的** Apple ID
   （免費帳號即可）。
3. 打開 `Config.xcconfig`，只改一個變數：
   - `WT_ID_PREFIX`：你的 App ID 前綴，預設 `com.withouttyping`。建議改成
     你自己的（例如 `com.yourname`），避免與他人註冊過的 App ID 相撞。
4. 其他都不用動：三個 target 的 bundle ID（`$(WT_ID_PREFIX)`／`$(WT_ID_PREFIX).keyboardextension`／
   `$(WT_ID_PREFIX).mac`）、App Group（`group.$(WT_ID_PREFIX)`）、entitlements、程式常數全部
   從這個變數派生。Team 不用填在檔案裡——每個 target 在 Xcode 的
   Signing & Capabilities 選 Team（見下面各節）。

## iOS：裝到 iPhone

1. 選中 `WithoutTyping` 與 `KeyboardExtension` 兩個 target → Signing & Capabilities →
   Team 都選你自己的帳號（鍵盤擴充必須與主 App 同一個 Team，否則簽不了）。
2. iPhone 先開「開發者模式」：設定 → 隱私與安全性 → 開發者模式 → 打開，
   依提示重新開機。
3. 接上 Mac，在 Xcode 上方選到你的 iPhone，按 Run（⌘R）。
4. 第一次安裝後 iOS 會擋下來：到 iPhone 的 設定 → 一般 → VPN與裝置管理，
   選你的 Apple ID →「信任」，再打開 App。
5. 打開 App 讓模型下載完成（首頁「模型狀態」顯示已就緒；需要網路，模型約
   數百 MB，只下載一次）。
6. 啓用鍵盤：設定 → 一般 → 鍵盤 → 鍵盤 → 新增鍵盤 → 選「Without Typing」，
   然後再進同一頁點它，打開「允許完整取用」——**不開這個的話鍵盤無法讀取
   輸入框、也無法在鍵盤內錄音**，只用得了 App 內的聽寫頁。
7. 到任何 App 的輸入框叫出鍵盤，按「● 開始錄音」說話、再按一次停止，文字會
   自動潤飾後插入。

## macOS：裝到 Mac

1. 選中 `WithoutTypingMac` target → Signing & Capabilities → Team 選你自己的
   帳號（簽章方式是 Automatic + Apple Development，免費帳號可用）。
2. 按 Run（⌘R）啟動。
3. 第一次需要三個權限（系統設定 → 隱私與安全性）：
   - **麥克風**：不給就無法錄音。
   - **輔助使用**：全域快捷鍵監聽與把文字貼到其他 App 需要。
   - **輸入監控**（macOS 26）：部分快捷鍵引擎需要。
   App 的快捷鍵頁會顯示每項權限的狀態，並有一鍵打開系統設定的按鈕。
4. 在快捷鍵設定裡錄一個你順手的鍵（支援單鍵或組合鍵；左右修飾鍵可分開設定，
   避免與系統快捷鍵相撞）。
5. 在任何 App 裡按快捷鍵開始說話，放開後辨識完成、文字自動貼在遊標處。

## 已知限制（誠實標註）

- **App ID 與 App Group 是全球唯一的**。如果 Xcode 回報某個 App ID 或 App
  Group 已被其他團隊註冊、無法使用，把 `Config.xcconfig` 的 `WT_ID_PREFIX`
  改成自己獨有的值（例如 `com.yourname.unique`）再建置即可。
- **免費帳號的簽章憑證 7 天到期**，到期後 App 會失效、需要重新用 Xcode 安裝
  一次（資料與模型不會遺失）。付費帳號（約一年）沒有這個問題。

## 本地模型與運作原理

- 辨識模型：**Cohere Transcribe 2.0 Nano**，透過 [FluidAudio](https://github.com/FluidInference/FluidAudio)
  在裝置上執行（Core ML／ANE）。模型**執行期下載**到 App 的共享目錄，不入
  repo；iOS 由主 App 下載一次，鍵盤擴充只讀取。
- 潤飾：本地規則＋大模型潤飾管線（去贅字、合併口誤自我更正、簡體轉繁體、
  標點全形化；模型不可用時自動降級到確定性規則，結果不經雲端）。
- 支援中文（含中英混講）、英文、日文，可自動偵測語言，也可在鍵盤或 App 內
  手動切換。

## 第三方套件

- [FluidAudio](https://github.com/FluidInference/FluidAudio)（語音辨識引擎，
  Apache-2.0）：本專案的 ASR 與模型下載都走它。
- Cohere Transcribe 2.0 Nano 模型（執行期由 FluidAudio 下載，授權以模型倉庫
  為準）。

## 授權

GPL-3.0，詳見 [LICENSE](LICENSE)。

由 Jimmy Yang 規劃設計，Universe Agent 開發實作。

問題回報與討論請使用 GitHub Issues。
