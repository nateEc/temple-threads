import Foundation

@main
struct CodexAppearanceTests {
    static func main() throws {
        try verifyThemes()
        let input = #"""
        [desktop] # settings
        appearanceTheme = "system"
        appearanceLightCodeThemeId = 'one'
        appearanceDarkCodeThemeId = "night-owl"
        sansFontSize = 15 # in pixels
        codeFontSize = 13

        [desktop.appearanceLightChromeTheme]
        surface = '#FAFCFE' # also a comment
        ink = "#345678"
        accent = "#890abc"
        [desktop.appearanceLightChromeTheme.fonts]
        ui = '"Mock, First", "Second Font", sans-serif'
        code = "\"Sample Mono\", 'Backup Mono', monospace"

        [desktop.appearanceDarkChromeTheme]
        surface = "#012345"
        [desktop.appearanceDarkChromeTheme.fonts]
        ui = '  , "Other Font" '
        code = ''
        [desktop.appearanceDarkChromeTheme.semanticColors]
        surface = "#ffffff"
        [other]
        appearanceTheme = 'light'
        """#
        let expected = CodexAppearance(
            mode: "system",
            light: .init(id: "one", surface: "#FAFCFE", ink: "#345678", accent: "#890abc",
                         uiFonts: ["Mock, First", "Second Font", "sans-serif"],
                         codeFonts: ["Sample Mono", "Backup Mono", "monospace"]),
            dark: .init(id: "night-owl", surface: "#012345", uiFonts: ["Other Font"]),
            uiSize: 15, codeSize: 13)
        precondition(CodexAppearance.parse(input) == expected)
        precondition(CodexAppearance.parse(input.replacingOccurrences(of: "\n", with: "\r\n")) == expected)

        let invalid = """
        [desktop]
        appearanceTheme = "teal"
        appearanceLightCodeThemeId = "bad value"
        sansFontSize = -1
        codeFontSize = 999
        [desktop.appearanceDarkChromeTheme]
        surface = "#123"
        ink = "broken
        accent = "#f1xbbb"
        [desktop.appearanceLightChromeTheme.fonts]
        ui = ""
        code = []
        """
        precondition(CodexAppearance.parse(invalid) == nil)
        precondition(CodexAppearance.parse("") == nil)
        let unrelated = #"""
        prompt = '''
        [desktop]
        appearanceTheme = "dark"
        '''
        [tui]
        theme = "ocean"
        """#
        precondition(CodexAppearance.parse(unrelated) == nil)
        precondition(CodexAppearance.parse("[desktop]\nappearanceTheme = 'light'") == .init(mode: "light"))
        print("Codex appearance tests passed")
    }

    static func verifyThemes() throws {
        let darks = ThemePreset.darks
        let lights = ThemePreset.lights
        let catalog = (darks + lights).filter { $0 != .original }
        precondition(catalog.count == 44 && Set(catalog.map(\.id)).count == 29)
        precondition(Set(darks.map(\.id)).count == darks.count && darks.allSatisfy(\.dark))
        precondition(Set(lights.map(\.id)).count == lights.count && lights.allSatisfy { !$0.dark })
        for item in darks + lights {
            let options = ThemePreferences(mode: .system, darkID: item.id, lightID: item.id)
            let theme = options.resolve(systemDark: item.dark, codex: nil, families: [])
            precondition(theme.preset == item && theme.values.surface == item.surface)
            let bg = RGB(item.surface)
            precondition(RGB(item.ink).legible(on: bg).contrast(bg) >= 4.5)
            precondition(RGB(item.accent).legible(on: bg, minimum: 5.2).contrast(bg) >= 5.2)
        }

        let codex = CodexAppearance(mode: "light", light: .init(id: "one", surface: "#fafafa",
            uiFonts: ["Unavailable", "example"], codeFonts: ["monospace", "Example"]), uiSize: 11)
        var prefs = ThemePreferences()
        precondition(prefs.resolve(systemDark: false, codex: codex, families: []) == .original)
        prefs = ThemePreferences(mode: .system, darkID: "matrix", lightID: "proof",
                                 codeFont: "Example", uiSize: 50, codeSize: 1)
        let manual = prefs.resolve(systemDark: true, codex: nil, families: ["Example", "Menlo"])
        precondition(manual.values.uiFont == "Menlo" && manual.values.codeFont == "Example")
        precondition(manual.values.uiSize == 16 && manual.values.codeSize == 8)
        precondition(prefs.resolve(systemDark: false, codex: nil, families: []).preset.id == "proof")
        prefs.uiFont = "system"
        prefs.followCodex = true
        let imported = prefs.resolve(systemDark: true, codex: codex, families: ["Example"])
        precondition(!imported.dark && imported.preset.id == "one" && imported.values.surface == "#fafafa")
        precondition(imported.values.uiFont == "Example" && imported.values.codeFont.isEmpty)
        precondition(imported.values.uiSize == 11 && imported.values.codeSize == 12)
        let mono = CodexAppearance(mode: "dark", dark: .init(id: "matrix", uiFonts: ["ui-monospace"]))
        precondition(prefs.resolve(systemDark: false, codex: mono, families: ["Menlo"]).values.uiFont == "Menlo")
        let fallback = prefs.resolve(systemDark: true, codex: nil, families: ["Menlo"])
        precondition(fallback.preset.id == "matrix" && fallback.values.uiFont.isEmpty)
        let data = try JSONEncoder().encode(prefs)
        let restored = try JSONDecoder().decode(ThemePreferences.self, from: data)
        precondition(restored == prefs)
    }
}
