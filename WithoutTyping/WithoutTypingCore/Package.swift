// swift-tools-version: 6.4
// WithoutTypingCore 共用套件：通訊協定（六種訊息）、常數、五態狀態機、
// PolishService（polish3/polish4 潤飾管線；含 FoundationModels 呼叫，
// 部署目標因此聲明 macOS 26 / iOS 27——AFM 的 SystemLanguageModel  Availability
// 與 LanguageModelSession 是 26.0+ API）。
// 本機以 Command Line Tools 的 Swift 6.4.2 驗證（swift build / swift test 全過）。
// ⚠️ CLT-only 環境（無完整 Xcode）跑 swift test 必須加：
//   swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
// 否則 @Test/@Suite 巨集找不到 TestingMacros plugin（CLT 的 swift-testing 巨集外掛
// 不在預設搜尋路徑；完整版 Xcode 則不需要這個旗標）。詳見 BUILD.md。
// 完整版 Xcode 裝好後可再加 iOS platform 聲明與 .xcodeproj 整合。
import PackageDescription

let package = Package(
    name: "WithoutTypingCore",
    platforms: [
        .macOS(.v26),
        .iOS(.v27),
    ],
    products: [
        .library(name: "WithoutTypingCore", targets: ["WithoutTypingCore"]),
    ],
    targets: [
        .target(
            name: "WithoutTypingCore",
            path: "Sources/WithoutTypingCore"
        ),
        .testTarget(
            name: "WithoutTypingCoreTests",
            dependencies: ["WithoutTypingCore"],
            path: "Tests/WithoutTypingCoreTests"
        ),
    ]
)