import Foundation

/// Reads only the appearance fields written by Codex desktop. No config values
/// outside the allowlist are retained, logged, or forwarded to the dashboard.
struct CodexAppearance: Equatable, Sendable {
    struct Variant: Equatable, Sendable {
        var id: String?
        var surface: String?
        var ink: String?
        var accent: String?
        var uiFonts: [String] = []
        var codeFonts: [String] = []
    }

    var mode: String?
    var light = Variant()
    var dark = Variant()
    var uiSize: Int?
    var codeSize: Int?

    static let configURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".codex/config.toml")

    static func load() -> CodexAppearance? {
        guard let text = try? String(contentsOf: configURL, encoding: .utf8) else { return nil }
        return parse(text)
    }

    // Codex emits single-line scalar assignments in explicit TOML tables.
    // Skip unrelated multiline strings, which can contain example settings.
    static func parse(_ text: String) -> CodexAppearance? {
        var result = CodexAppearance()
        var table = ""
        var multiline: String?
        for raw in text.split(whereSeparator: \.isNewline) {
            if let delimiter = multiline {
                if raw.contains(delimiter) { multiline = nil }
                continue
            }
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("[") {
                table = line.prefix { $0 != "#" }.trimmingCharacters(in: .whitespaces)
                continue
            }
            guard let equals = line.firstIndex(of: "=") else { continue }
            let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\"\"\"") || value.hasPrefix("'''") {
                let delimiter = String(value.prefix(3))
                if !value.dropFirst(3).contains(delimiter) { multiline = delimiter }
                continue
            }
            guard table.hasPrefix("[desktop") else { continue }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            if table == "[desktop]" {
                switch key {
                case "appearanceTheme":
                    if let mode = string(value), ["system", "light", "dark"].contains(mode) {
                        result.mode = mode
                    }
                case "appearanceLightCodeThemeId": result.light.id = themeID(value)
                case "appearanceDarkCodeThemeId": result.dark.id = themeID(value)
                case "sansFontSize": result.uiSize = size(value, in: 11...16)
                case "codeFontSize": result.codeSize = size(value, in: 8...24)
                default: break
                }
                continue
            }
            let target: WritableKeyPath<CodexAppearance, Variant>
            switch table {
            case "[desktop.appearanceLightChromeTheme]", "[desktop.appearanceLightChromeTheme.fonts]":
                target = \.light
            case "[desktop.appearanceDarkChromeTheme]", "[desktop.appearanceDarkChromeTheme.fonts]":
                target = \.dark
            default: continue
            }
            guard let scalar = string(value) else { continue }
            if table.hasSuffix(".fonts]") {
                if key == "ui" { result[keyPath: target].uiFonts = families(scalar) }
                if key == "code" { result[keyPath: target].codeFonts = families(scalar) }
            } else if scalar.wholeMatch(of: #/#[A-Fa-f0-9]{6}/#) != nil {
                switch key {
                case "surface": result[keyPath: target].surface = scalar
                case "ink": result[keyPath: target].ink = scalar
                case "accent": result[keyPath: target].accent = scalar
                default: break
                }
            }
        }
        return result == CodexAppearance() ? nil : result
    }

    private static func string(_ raw: String) -> String? {
        guard let token = raw.wholeMatch(of: #/('[^']*'|"(?:[^"\\]|\\.)*")[ \t]*(?:#.*)?/#)?.1
        else { return nil }
        if token.first == "'" { return String(token.dropFirst().dropLast()) }
        return try? JSONDecoder().decode(String.self, from: Data(token.utf8))
    }

    private static func themeID(_ raw: String) -> String? {
        guard let id = string(raw), id.wholeMatch(of: #/[a-z0-9_-]+/#) != nil else { return nil }
        return id
    }

    private static func size(_ raw: String, in range: ClosedRange<Int>) -> Int? {
        let number = raw.prefix { $0 != "#" }.trimmingCharacters(in: .whitespaces)
        guard let size = Int(number), range.contains(size) else { return nil }
        return size
    }

    private static func families(_ list: String) -> [String] {
        // A quoted family can contain spaces and commas. Keep fallback order.
        var names: [String] = []
        var rest = list[...]
        while let match = rest.prefixMatch(of: #/\s*("[^"]*"|'[^']*'|[^,"']*)\s*(?:,|$)/#),
              !match.0.isEmpty {
            let name = match.1.trimmingCharacters(in: CharacterSet.whitespaces.union(.init(charactersIn: "\"'")))
            if !name.isEmpty && name.rangeOfCharacter(from: .controlCharacters) == nil {
                names.append(name)
            }
            rest = rest[match.range.upperBound...]
        }
        return names
    }
}
