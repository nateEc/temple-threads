import AppKit
import SwiftUI

struct ThemePreset: Identifiable, Equatable {
    let id: String
    let name: String
    let dark: Bool
    let surface, ink, accent: String
    var ui: String = ""
    var code: String = ""

    private init(_ id: String, _ name: String, _ dark: Bool, _ background: UInt32, _ text: UInt32,
                 _ tint: UInt32, ui: String = "", code: String = "") {
        self.id = id
        self.name = name
        self.dark = dark
        surface = String(format: "#%06x", background)
        ink = String(format: "#%06x", text)
        accent = String(format: "#%06x", tint)
        self.ui = ui
        self.code = code
    }

    // Keep the original app green separate from the darker stock Temple preset.
    static let original = ThemePreset("temple-threads", "Temple Threads", true, 0x063121, 0xc7e6da, 0xe4f222)
    static let darks: [ThemePreset] = [
        original,
        .init("codex", "Codex", true, 0x181818, 0xffffff, 0x339cff),
        .init("absolutely", "Absolutely", true, 0x2d2d2b, 0xf9f9f7, 0xcc7d5e),
        .init("ayu", "Ayu", true, 0x10141c, 0xbfbdb6, 0xe6b450),
        .init("catppuccin", "Catppuccin", true, 0x1e1e2e, 0xcdd6f4, 0xcba6f7),
        .init("dracula", "Dracula", true, 0x282a36, 0xf8f8f2, 0xff79c6),
        .init("everforest", "Everforest", true, 0x2d353b, 0xd3c6aa, 0xa7c080),
        .init("github", "GitHub", true, 0x0d1117, 0xe6edf3, 0x1f6feb),
        .init("gruvbox", "Gruvbox", true, 0x282828, 0xebdbb2, 0x458588),
        .init("linear", "Linear", true, 0x0f0f11, 0xe3e4e6, 0x606acc, ui: "Inter"),
        .init("lobster", "Lobster", true, 0x111827, 0xe4e4e7, 0xff5c5c, ui: "Satoshi"),
        .init("material", "Material", true, 0x212121, 0xeeffff, 0x80cbc4),
        .init("matrix", "Matrix", true, 0x040805, 0xb8ffca, 0x1eff5a, ui: "Menlo"),
        .init("monokai", "Monokai", true, 0x272822, 0xf8f8f2, 0x99947c),
        .init("night-owl", "Night Owl", true, 0x011627, 0xd6deeb, 0x44596b),
        .init("nord", "Nord", true, 0x2e3440, 0xd8dee9, 0x88c0d0),
        .init("notion", "Notion", true, 0x191919, 0xd9d9d8, 0x3183d8),
        .init("og", "OG", true, 0x343541, 0xd1d5db, 0x10a37f, ui: "Arial"),
        .init("oscurange", "Oscurange", true, 0x0b0b0f, 0xe6e6e6, 0xf9b98c),
        .init("one", "One", true, 0x282c34, 0xabb2bf, 0x4d78cc),
        .init("raycast", "Raycast", true, 0x101010, 0xfefefe, 0xff6363, ui: "Inter", code: "JetBrains Mono"),
        .init("rose-pine", "Rose Pine", true, 0x232136, 0xe0def4, 0xea9a97),
        .init("sentry", "Sentry", true, 0x2d2935, 0xe6dff9, 0x7055f6),
        .init("solarized", "Solarized", true, 0x002b36, 0x839496, 0xd30102),
        .init("temple", "Temple", true, 0x02120c, 0xc7e6da, 0xe4f222),
        .init("tokyo-night", "Tokyo Night", true, 0x1a1b26, 0xa9b1d6, 0x3d59a1),
        .init("vercel", "Vercel", true, 0x000000, 0xededed, 0x006efe, ui: "Geist", code: "Geist Mono"),
        .init("vscode-plus", "VS Code Plus", true, 0x1e1e1e, 0xd4d4d4, 0x007acc),
        .init("xcode", "Xcode", true, 0x1f1f24, 0xffffff, 0x5482ff)
    ]

    static let lights: [ThemePreset] = [
        .init("codex", "Codex", false, 0xffffff, 0x0d0d0d, 0x0285ff),
        .init("absolutely", "Absolutely", false, 0xf9f9f7, 0x2d2d2b, 0xcc7d5e),
        .init("catppuccin", "Catppuccin", false, 0xeff1f5, 0x4c4f69, 0x8839ef),
        .init("everforest", "Everforest", false, 0xfdf6e3, 0x5c6a72, 0x93b259),
        .init("github", "GitHub", false, 0xffffff, 0x1f2328, 0x0969da),
        .init("gruvbox", "Gruvbox", false, 0xfbf1c7, 0x3c3836, 0x458588),
        .init("linear", "Linear", false, 0xfcfcfd, 0x1b1b1b, 0x5e6ad2, ui: "Inter"),
        .init("notion", "Notion", false, 0xffffff, 0x37352f, 0x3183d8),
        .init("one", "One", false, 0xfafafa, 0x383a42, 0x526fff),
        .init("proof", "Proof", false, 0xf5f3ed, 0x2f312d, 0x3d755d),
        .init("raycast", "Raycast", false, 0xffffff, 0x030303, 0xff6363, ui: "Inter", code: "JetBrains Mono"),
        .init("rose-pine", "Rose Pine", false, 0xfaf4ed, 0x575279, 0xd7827e),
        .init("solarized", "Solarized", false, 0xfdf6e3, 0x657b83, 0xb58900),
        .init("vercel", "Vercel", false, 0xffffff, 0x171717, 0x006aff, ui: "Geist", code: "Geist Mono"),
        .init("vscode-plus", "VS Code Plus", false, 0xffffff, 0x000000, 0x007acc),
        .init("xcode", "Xcode", false, 0xffffff, 0x000000, 0x0e0eff)
    ]
}

struct RGB {
    let red, green, blue: Double

    init(_ hex: String) {
        let raw = UInt32(hex.dropFirst(), radix: 16) ?? 0
        red = Double(raw >> 16 & 255) / 255
        green = Double(raw >> 8 & 255) / 255
        blue = Double(raw & 255) / 255
    }

    private init(_ r: Double, _ g: Double, _ b: Double) {
        red = r
        green = g
        blue = b
    }

    var color: Color { Color(red: red, green: green, blue: blue) }
    var luminance: Double {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    func mixed(with other: RGB, fraction t: Double) -> RGB {
        RGB(red + (other.red - red) * t, green + (other.green - green) * t, blue + (other.blue - blue) * t)
    }

    func contrast(_ other: RGB) -> Double {
        let a = luminance + 0.05, b = other.luminance + 0.05
        return max(a, b) / min(a, b)
    }

    // Keep the original swatch, but give text and controls enough contrast.
    func legible(on bg: RGB, minimum: Double = 4.5) -> RGB {
        if contrast(bg) >= minimum { return self }
        let end = bg.luminance < 0.179 ? RGB("#ffffff") : RGB("#000000")
        var low = 0.0, high = 1.0
        for _ in 0..<9 {
            let mid = (low + high) / 2
            if mixed(with: end, fraction: mid).contrast(bg) >= minimum { high = mid }
            else { low = mid }
        }
        return mixed(with: end, fraction: high)
    }
}

struct ThreadTheme: Equatable {
    struct Export: Codable, Equatable {
        var dark: Bool
        var surface, ink, accent, uiFont, codeFont: String
        var uiSize, codeSize: Int
        var textZoom: Int? = nil
    }

    let preset: ThemePreset
    let values: Export
    let background, ink, strong, muted, accent, fill, onFill: Color
    var dark: Bool { values.dark }
    var textScale: CGFloat { CGFloat(values.textZoom ?? 100) / 100 }
    var codePoints: CGFloat { max(8, CGFloat(values.codeSize) * textScale) }
    var appearance: NSAppearance? { NSAppearance(named: dark ? .darkAqua : .aqua) }

    init(_ preset: ThemePreset, _ values: Export) {
        self.preset = preset
        self.values = values
        let bg = RGB(values.surface)
        let foreground = RGB(values.ink).legible(on: bg)
        let tint = RGB(values.accent)
        let extreme = bg.luminance < 0.179 ? RGB("#ffffff") : RGB("#000000")
        background = bg.color
        ink = foreground.color
        strong = foreground.mixed(with: extreme, fraction: 0.48).color
        muted = foreground.mixed(with: bg, fraction: 0.22).legible(on: bg).color
        accent = tint.legible(on: bg, minimum: 5.2).color
        let solid = tint.legible(on: bg, minimum: 3)
        fill = solid.color
        onFill = bg.legible(on: solid).color
    }

    func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let pts = max(9, max(10, size * CGFloat(values.uiSize) / 14) * textScale)
        return values.uiFont.isEmpty ? .system(size: pts, weight: weight) :
            .custom(values.uiFont, fixedSize: pts).weight(weight)
    }

    func code(_ size: CGFloat = 12, _ weight: Font.Weight = .regular) -> Font {
        let pts = size * codePoints / 12
        return values.codeFont.isEmpty ? .system(size: pts, weight: weight, design: .monospaced) :
            .custom(values.codeFont, fixedSize: pts).weight(weight).monospacedDigit()
    }

    static let original = ThreadTheme(.original, .init(dark: true, surface: ThemePreset.original.surface,
        ink: ThemePreset.original.ink, accent: ThemePreset.original.accent, uiFont: "", codeFont: "",
        uiSize: 14, codeSize: 12))
}

extension EnvironmentValues {
    @Entry var threadTheme = ThreadTheme.original
}

struct UnreadDot: View {
    @Environment(\.threadTheme) private var theme

    var body: some View {
        Circle()
            .fill(RGB(theme.dark ? "#ff4549" : "#df1d2e").color)
            .frame(width: 8, height: 8)
            .accessibilityLabel("Unread")
    }
}

enum ThemeMode: String, CaseIterable, Codable {
    case light, dark, system
}

enum TextZoomCommand {
    case increase, decrease, reset

    init?(characters: String, modifiers: NSEvent.ModifierFlags) {
        let keys = modifiers.intersection([.command, .option, .control, .shift])
        guard keys == .command || keys == [.command, .shift] else { return nil }
        switch characters {
        case "+", "=": self = .increase
        case "-", "−": self = .decrease
        case "0": self = .reset
        default: return nil
        }
    }
}

struct ThemePreferences: Codable, Equatable {
    var followCodex = false
    var mode = ThemeMode.dark
    var darkID = ThemePreset.original.id
    var lightID = "codex"
    var uiFont = ""
    var codeFont = ""
    var uiSize = 14
    var codeSize = 12
    // Keep the base font sizes intact, even while following Codex.
    private(set) var textZoom: Int? = nil
    static let zoomRange = 80...130
    var zoomPercent: Int {
        min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, textZoom ?? 100))
    }

    mutating func adjustTextZoom(_ command: TextZoomCommand) {
        let next: Int
        switch command {
        case .increase: next = min(zoomPercent + 10, Self.zoomRange.upperBound)
        case .decrease: next = max(zoomPercent - 10, Self.zoomRange.lowerBound)
        case .reset: next = 100
        }
        textZoom = next == 100 ? nil : next
    }

    func resolve(systemDark: Bool, codex: CodexAppearance?, families: [String]) -> ThreadTheme {
        let linked = followCodex ? codex : nil
        let effectiveMode = linked.map { $0.mode.flatMap(ThemeMode.init(rawValue:)) ?? .system } ?? mode
        let dark = effectiveMode == .system ? systemDark : effectiveMode == .dark
        let imported = dark ? linked?.dark : linked?.light
        let id = imported.map { $0.id ?? "codex" } ?? (dark ? darkID : lightID)
        let presets = dark ? ThemePreset.darks : ThemePreset.lights
        let preset = presets.first { $0.id == id } ?? presets.first { $0.id == "codex" }!

        func family(_ options: [String], code: Bool = false) -> String {
            for name in options where !name.isEmpty {
                switch name.lowercased() {
                case "system", "-apple-system", "blinkmacsystemfont", "system-ui", "sans-serif": return ""
                case "ui-monospace", "monospace", "sfmono-regular", "sf mono":
                    return code ? "" : families.first { $0 == "Menlo" } ?? ""
                default:
                    if let match = families.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                        return match
                    }
                }
            }
            return ""
        }
        let ui = imported?.uiFonts ?? [uiFont]
        let code = imported?.codeFonts ?? [codeFont]
        let preferredUI = preset.ui == "Geist" ? ["Geist", "Inter"] : [preset.ui]
        let exported = ThreadTheme.Export(
            dark: dark, surface: imported?.surface ?? preset.surface, ink: imported?.ink ?? preset.ink,
            accent: imported?.accent ?? preset.accent, uiFont: family(ui + preferredUI),
            codeFont: family(code + [preset.code], code: true),
            uiSize: min(16, max(11, linked.map { $0.uiSize ?? 14 } ?? uiSize)),
            codeSize: min(24, max(8, linked.map { $0.codeSize ?? 12 } ?? codeSize)),
            textZoom: zoomPercent == 100 ? nil : zoomPercent)
        return ThreadTheme(preset, exported)
    }
}

final class AppearanceStore: ObservableObject {
    private let key = "appearance.v1"
    private let destination = SideChat.file.deletingLastPathComponent().appendingPathComponent("appearance.json")
    private var lastModified: Date?
    private var systemDark = false
    private var imported: CodexAppearance?
    private var exported: ThreadTheme.Export?
    @Published private(set) var theme = ThreadTheme.original
    @Published private(set) var warning: String?
    @Published var preferences: ThemePreferences {
        didSet {
            if let data = try? JSONEncoder().encode(preferences) {
                UserDefaults.standard.set(data, forKey: key)
            }
            refresh(force: true)
        }
    }
    @Published private(set) var families: [String] = []

    func adjustTextZoom(_ command: TextZoomCommand) {
        var updated = preferences
        updated.adjustTextZoom(command)
        if updated != preferences { preferences = updated }
    }

    func reloadFonts() {
        let current = NSFontManager.shared.availableFontFamilies
            .filter { !$0.hasPrefix(".") && $0 != "Apple Color Emoji" && $0 != "LastResort" }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        if current != families { families = current }
    }

    init() {
        preferences = UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode(ThemePreferences.self, from: $0) } ?? ThemePreferences()
        if preferences != ThemePreferences() { reloadFonts() }
    }

    // Piggyback on the existing status tick. Manual palettes need no file polling.
    func refresh(force: Bool = false) {
        let follow = preferences.followCodex
        guard force || follow || preferences.mode == .system || exported == nil else { return }
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let modified = follow ? (try? CodexAppearance.configURL.resourceValues(
            forKeys: [.contentModificationDateKey]))?.contentModificationDate : nil
        guard force || dark != systemDark || lastModified != modified || exported == nil else { return }
        systemDark = dark
        if follow && (force || lastModified != modified) { imported = CodexAppearance.load() }
        lastModified = modified
        let style = preferences.resolve(systemDark: dark, codex: imported, families: families)
        if theme != style { theme = style }
        var note = follow && imported == nil ? "No Codex appearance found. Using your saved theme." : nil
        if exported != style.values {
            do {
                try JSONEncoder().encode(style.values).write(to: destination, options: .atomic)
                exported = style.values
            } catch {
                exported = nil
                note = "Couldn’t sync with the dashboard."
            }
        }
        if warning != note { warning = note }
    }
}

struct Themed<Content: View>: View {
    @ObservedObject var store: AppearanceStore
    @ViewBuilder let content: () -> Content
    var body: some View {
        content()
            .environment(\.threadTheme, store.theme)
            .environment(\.colorScheme, store.theme.dark ? .dark : .light)
            .tint(store.theme.accent)
    }
}
