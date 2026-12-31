import AppKit
import SQLite3

@main
struct CodexAppearanceTests {
    static func main() throws {
        try verifyThemes()
        try verifyTextZoom()
        try verifyPicker()
        verifyThreadGuides()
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
        print("Codex appearance and side chat picker tests passed")
    }

    @MainActor static func verifyThreadGuides() {
        let chain = (1...6).map { i in
            SideChat(id: "\(i)", title: "Chat \(i)", parent: "\(i - 1)", group: "Chat \(i - 1)")
        }
        let sibling = SideChat(id: "later", title: "Later", parent: "3", group: "Chat 3")
        let rows = ThreadTree(chain + [sibling]).rows()
        let guides = rows.map { ThreadGuides(row: $0, open: true) }
        precondition(guides.map(\.indent) == [0, 20, 40, 60, 80, 80, 80, 80])
        precondition(!guides[4].compressed && guides[5].compressed)
        precondition(guides[6].continues && !guides[7].continues)
        let last = ThreadTree(chain).rows()
        precondition(ThreadGuides(row: last[4], open: true).continues)
        precondition(!ThreadGuides(row: last[4], open: false).continues)
        precondition(!ThreadGuides(row: last[6], open: true).continues)
    }

    static func verifyPicker() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var db: OpaquePointer?
        precondition(sqlite3_open(file.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        let root = UUID().uuidString.lowercased(), branch = UUID().uuidString.lowercased()
        let leaf = UUID().uuidString.lowercased(), other = UUID().uuidString.lowercased()
        let sql = """
        CREATE TABLE threads (id TEXT, name TEXT, title TEXT, attached_thread_parent_id TEXT,
                              recency_at INTEGER, created_at INTEGER, thread_source TEXT);
        INSERT INTO threads VALUES ('\(root)', 'Shop', '', NULL, 1, 1, 'user');
        INSERT INTO threads VALUES ('\(branch)', 'Checkout', '', '\(root)', 2, 2, 'user');
        INSERT INTO threads VALUES ('\(leaf)', 'Payments', '', '\(branch)', 4, 3, 'user');
        INSERT INTO threads VALUES ('\(other)', 'Search', '', '\(root)', 3, 3, 'user');
        """
        precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        let catalog = Candidate.catalog(try CatalogEntry.read(path: file.path))
        precondition(catalog.count { $0.matches("shop") } == 3 && catalog.count { $0.matches(root) } == 3,
                     "Main thread search missed a nested chat")
        let search = PickerTree(catalog, term: "payments")
        precondition(search.items.count == 1 && search.items[leaf] != nil)
        precondition(search.tree.rows().map(\.id) == [root, branch, leaf])
        precondition(search.tree.rows(collapsed: [branch]).map(\.id) == [root, branch])
        precondition(search.tree.rows().first?.descendants == [leaf])
        let tracked = PickerTree(catalog, selected: [leaf])
        precondition(tracked.tree.rows().map(\.id) == [root, branch, leaf])
        precondition(tracked.items[branch] == nil && tracked.items.count == 1)

        // Picking a deep leaf implicitly enables New on the root, not its direct parent.
        let item = search.items[leaf]!
        var draft = PickerDraft()
        draft.select(item, checked: true, original: WatchList(), choices: catalog)
        precondition(draft.selected == [leaf] && draft.modes == [root: .new])
        draft.select(item, checked: false, original: WatchList(), choices: catalog)
        precondition(draft.selected.isEmpty && draft.modes.isEmpty)

        // All reaches hidden siblings, but leaves a closer override intact.
        draft = PickerDraft()
        draft.setMode(.manual, for: branch, choices: catalog)
        draft.setMode(.all, for: root, choices: catalog)
        precondition(draft.selected == [branch, other])
        draft.setMode(nil, for: branch, choices: catalog)
        precondition(draft.selected == [branch, leaf, other] && draft.modes == [root: .all])
        draft.setMode(.manual, for: branch, choices: catalog)
        draft.select(item, checked: false, original: WatchList(), choices: catalog)
        draft.setMode(nil, for: branch, choices: catalog)
        precondition(draft.selected == [branch, other] && draft.excluded == [leaf])
        draft.setMode(.all, for: branch, choices: catalog)
        precondition(draft.selected == [branch, leaf, other] && draft.excluded.isEmpty)

        var list = WatchList()
        try list.apply(original: list, selected: [branch], modes: [root: .new, branch: .manual],
                       choices: catalog.map(\.chat), now: 2.5)
        var restored = PickerDraft(list)
        restored.setMode(nil, for: branch, choices: catalog)
        precondition(restored.selected == [branch, leaf], "Preview existing descendants eligible for inherited New")
        restored.select(item, checked: false, original: list, choices: catalog)
        try list.apply(original: list, selected: restored.selected, modes: restored.modes, choices: catalog.map(\.chat),
                       excluding: restored.excluded, now: 5)
        list.reconcile(try CatalogEntry.read(path: file.path), now: 6)
        precondition(!list.ids.contains(leaf) && list.excludedIDs.contains(leaf))
    }

    static func verifyTextZoom() throws {
        func key(_ chars: String, _ flags: NSEvent.ModifierFlags = .command) -> TextZoomCommand? {
            TextZoomCommand(characters: chars, modifiers: flags)
        }
        precondition(key("=") == .increase && key("+") == .increase)
        precondition(key("+", [.shift, .command]) == .increase)
        precondition(key("=", [.shift, .command]) == .increase)
        precondition(key("-", [.command, .numericPad]) == .decrease)
        precondition(key("0", [.command, .capsLock]) == .reset)
        precondition(key("=", []) == nil && key("+", [.option, .command]) == nil)
        precondition(key("-", [.command, .control]) == nil && key("w") == nil && key("1") == nil)
        let custom = ThemePreferences(mode: .dark, darkID: "temple", uiFont: "Example", uiSize: 16, codeSize: 14)
        let previous = try JSONEncoder().encode(custom)
        var prefs = try JSONDecoder().decode(ThemePreferences.self, from: previous)
        func resolve(_ codex: CodexAppearance? = nil) -> ThreadTheme {
            prefs.resolve(systemDark: true, codex: codex, families: ["Example"])
        }
        precondition(resolve().textScale == 1 && resolve().values.textZoom == nil)
        prefs.adjustTextZoom(.increase)
        let larger = resolve()
        precondition(larger.textScale == 1.1 && larger.values.textZoom == 110)
        precondition(larger.values.uiSize == 16 && larger.values.codeSize == 14 && larger.values.uiFont == "Example")
        let saved = try JSONEncoder().encode(prefs)
        prefs = try JSONDecoder().decode(ThemePreferences.self, from: saved)
        precondition(resolve() == larger)
        for _ in 0..<10 { prefs.adjustTextZoom(.increase) }
        precondition(resolve().textScale == 1.3)
        for _ in 0..<10 { prefs.adjustTextZoom(.decrease) }
        precondition(resolve().textScale == 0.8)
        prefs.followCodex = true
        let linked = resolve(CodexAppearance(mode: "dark", dark: .init(id: "nord"), uiSize: 13, codeSize: 12))
        precondition(linked.preset.id == "nord" && linked.textScale == 0.8 && linked.values.uiSize == 13)
        prefs.adjustTextZoom(.reset)
        precondition(prefs.followCodex && resolve().textScale == 1)
        prefs.followCodex = false
        precondition(prefs == custom)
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
