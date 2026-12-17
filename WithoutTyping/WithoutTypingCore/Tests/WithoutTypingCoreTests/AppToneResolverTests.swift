import Testing
@testable import WithoutTypingCore

struct AppToneResolverTests {
    @Test func builtinTableMapsRepresentativeBundleIDs() {
        let resolver = AppToneResolver()
        #expect(resolver.category(for: "com.apple.mail") == .formal)
        #expect(resolver.category(for: "com.microsoft.Outlook") == .formal)
        #expect(resolver.category(for: "ru.keepcoder.Telegram") == .casual)
        #expect(resolver.category(for: "com.tinyspeck.slackmacgap") == .casual)
        #expect(resolver.category(for: "com.apple.dt.Xcode") == .codePreserving)
        #expect(resolver.category(for: "com.microsoft.VSCode") == .codePreserving)
    }

    @Test func unknownAndNilBundleIDResolvesToNil() {
        let resolver = AppToneResolver()
        #expect(resolver.category(for: "com.example.unknownapp") == nil)
        #expect(resolver.category(for: nil) == nil)
        #expect(resolver.category(for: "") == nil)
        #expect(resolver.promptHint(for: nil).isEmpty)
    }

    @Test func userOverridesBeatBuiltinTable() {
        // Force Mail into casual, and teach an unknown app.
        let resolver = AppToneResolver(overrides: [
            "com.apple.mail": ToneCategory.casual.rawValue,
            "com.example.editor": ToneCategory.codePreserving.rawValue,
        ])
        #expect(resolver.category(for: "com.apple.mail") == .casual)
        #expect(resolver.category(for: "com.example.editor") == .codePreserving)
    }

    @Test func disabledMasterSwitchAlwaysReturnsNil() {
        let resolver = AppToneResolver(autoAppToneEnabled: false)
        #expect(resolver.category(for: "com.apple.mail") == nil)
        #expect(resolver.promptHint(for: "com.apple.mail").isEmpty)
    }

    @Test func invalidOverrideRawValueFallsBackToBuiltin() {
        let resolver = AppToneResolver(overrides: ["com.apple.mail": "nonsense"])
        #expect(resolver.category(for: "com.apple.mail") == .formal)
    }

    @Test func promptHintsAreDistinctPerCategory() {
        let resolver = AppToneResolver()
        let formal = resolver.promptHint(for: "com.apple.mail")
        let casual = resolver.promptHint(for: "ru.keepcoder.Telegram")
        let code = resolver.promptHint(for: "com.microsoft.VSCode")
        #expect(formal.contains("郵件") && formal.contains("正式"))
        #expect(casual.contains("即時通訊") && casual.contains("簡潔"))
        #expect(code.contains("程式碼") && code.contains("技術術語"))
        #expect(formal != casual && casual != code)
    }
}
