import SwiftUI

struct AppearanceView: View {
    @ObservedObject var store: AppearanceStore
    let close: () -> Void
    @Environment(\.threadTheme) private var theme
    private var linked: Bool { store.preferences.followCodex }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                Image(systemName: "paintpalette.fill").font(.system(size: 23)).foregroundStyle(theme.accent)
                Text("Appearance").font(.system(size: 23 * theme.textScale, weight: .semibold))
                Spacer()
                textZoom
                Divider().frame(height: 18).padding(.horizontal, 4)
                Toggle("Follow Codex", isOn: $store.preferences.followCodex)
                    .toggleStyle(.switch).controlSize(.small).font(.system(size: 13, weight: .medium))
                    .help("Use the mode, colors and fonts saved by Codex desktop.")
            }
            .padding(.horizontal, 24).padding(.top, 5).padding(.bottom, 19)
            rule
            HStack(spacing: 0) {
                sidebar.frame(width: 238)
                Rectangle().fill(theme.ink.opacity(0.14)).frame(width: 1)
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(theme.preset.name).font(.system(size: 18 * theme.textScale, weight: .semibold))
                        Spacer()
                        Label(theme.dark ? "Dark" : "Light", systemImage: theme.dark ? "moon" : "sun.max")
                            .font(.system(size: 12)).foregroundStyle(theme.muted)
                    }
                    preview
                    rule
                    VStack(spacing: 12) {
                        FontControl(title: "UI font", isCode: false, installed: store.families,
                                    family: $store.preferences.uiFont, size: $store.preferences.uiSize,
                                    linked: linked)
                        FontControl(title: "Code font", isCode: true, installed: store.families,
                                    family: $store.preferences.codeFont, size: $store.preferences.codeSize,
                                    linked: linked)
                    }
                    .disabled(linked)
                    Text(linked ? "Turn off Follow Codex to edit your themes and fonts." :
                         "Code font applies to timers, activity dates and the dashboard count.")
                        .font(.system(size: 12)).foregroundStyle(theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 25).padding(.vertical, 17)
            }
            rule
            HStack(spacing: 16) {
                Button { store.preferences = ThemePreferences() } label: {
                    Label("Reset to defaults", systemImage: "arrow.counterclockwise")
                }.help("Restore Temple Threads and default fonts")
                Spacer()
                Text(store.warning ?? (linked ? "Following Codex" : "Changes save automatically"))
                    .font(.system(size: 12)).foregroundStyle(theme.muted)
                Button("Done", action: close)
                    .buttonStyle(PickerActionStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24).frame(height: 62)
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.strong).background(theme.background)
        .onExitCommand(perform: close)
    }

    private var rule: some View { Rectangle().fill(theme.ink.opacity(0.16)).frame(height: 0.5) }

    private var textZoom: some View {
        let percent = store.preferences.zoomPercent
        return HStack(spacing: 9) {
            Text("Text zoom").foregroundStyle(theme.muted)
            HStack(spacing: 0) {
                Button { store.adjustTextZoom(.decrease) } label: {
                    Image(systemName: "minus").frame(width: 30, height: 28).contentShape(Rectangle())
                }
                .disabled(percent <= ThemePreferences.zoomRange.lowerBound)
                .accessibilityLabel("Zoom out").help("Zoom out (⌘−)")
                Button { store.adjustTextZoom(.reset) } label: {
                    Text("\(percent)%").monospacedDigit().frame(width: 50, height: 28)
                        .foregroundStyle(percent == 100 ? theme.ink : theme.accent)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Reset text zoom").accessibilityValue("\(percent)%")
                .help("Restore your original font sizes (⌘0)")
                Button { store.adjustTextZoom(.increase) } label: {
                    Image(systemName: "plus").frame(width: 30, height: 28).contentShape(Rectangle())
                }
                .disabled(percent >= ThemePreferences.zoomRange.upperBound)
                .accessibilityLabel("Zoom in").help("Zoom in (⌘+)")
            }
            .background(theme.ink.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
        }
        .font(.system(size: 12, weight: .medium))
    }

    private var sidebar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(ThemeMode.allCases, id: \.self) { mode in
                    let current = linked ? (theme.dark ? ThemeMode.dark : .light) : store.preferences.mode
                    Button { store.preferences.mode = mode } label: {
                        Text(mode.rawValue.capitalized)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(current == mode ? theme.strong : theme.muted)
                            .frame(maxWidth: .infinity).frame(height: 27)
                            .background(theme.ink.opacity(current == mode ? 0.13 : 0),
                                        in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(current == mode ? .isSelected : [])
                    .help(mode == .system ? "Use the saved light and dark themes as macOS changes" : "Use \(mode.rawValue) mode")
                }
            }
            .padding(3).background(theme.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
            .padding(.horizontal, 14).padding(.top, 16)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(theme.dark ? ThemePreset.darks : ThemePreset.lights) { item in
                            let chosen = theme.preset.id == item.id
                            Button {
                                if theme.dark { store.preferences.darkID = item.id }
                                else { store.preferences.lightID = item.id }
                            } label: {
                                HStack(spacing: 11) {
                                    Swatch(preset: item)
                                    Text(item.name).font(.system(size: 13 * theme.textScale, weight: chosen ? .semibold : .regular))
                                        .lineLimit(1).minimumScaleFactor(0.75)
                                        .foregroundStyle(chosen ? theme.strong : theme.ink)
                                    Spacer(minLength: 0)
                                    if chosen {
                                        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(theme.accent)
                                    }
                                }
                                .padding(.horizontal, 10).frame(height: 37)
                                .background(theme.accent.opacity(chosen ? 0.105 : 0), in: RoundedRectangle(cornerRadius: 9))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PickerRowStyle())
                            .accessibilityLabel(item.name).accessibilityAddTraits(chosen ? .isSelected : [])
                            .id(item.id)
                        }
                    }.padding(.horizontal, 12).padding(.bottom, 8)
                }
                .onChange(of: theme.dark, initial: true) { _, _ in reader.scrollTo(theme.preset.id, anchor: .center) }
                .onChange(of: theme.preset.id) { _, id in reader.scrollTo(id) }
            }
        }
        .disabled(linked)
        .background(theme.ink.opacity(0.024))
    }

    private static let sampleRows = ThreadTree([
        SideChat(id: "cart", title: "Check the cart", parent: "root", group: "Checkout redesign"),
        SideChat(id: "promo", title: "Test discounts", parent: "cart", group: "Check the cart")
    ]).rows()

    private var preview: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Temple Threads").font(theme.ui(17, .semibold))
                Spacer()
                Text("1 running").font(theme.ui(13, .medium)).foregroundStyle(theme.accent)
            }.padding(.bottom, 10)
            ForEach(Self.sampleRows) { previewRow($0) }
        }
        .lineLimit(1).minimumScaleFactor(0.75).padding(17)
        .background(theme.background, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(theme.ink.opacity(0.2)))
        .padding(14).background(theme.ink.opacity(0.055), in: RoundedRectangle(cornerRadius: 21))
        .accessibilityElement(children: .ignore).accessibilityLabel("Sample menu preview")
    }

    private func previewRow(_ row: ThreadRow) -> some View {
        let guides = ThreadGuides(row: row, open: true, unreadMarker: !row.hasChildren)
        return HStack(spacing: 0) {
            if row.hasChildren {
                DisclosureArrow(expanded: true).frame(width: ThreadGuides.controlWidth)
            } else {
                UnreadDot().frame(width: ThreadGuides.controlWidth)
            }
            Text(row.title).font(theme.threadTitle(depth: row.depth))
                .foregroundStyle(row.isRoot ? theme.strong : theme.ink)
            Spacer(minLength: 6)
            if row.isRoot {
                Text("1 of 2 running").font(theme.ui(11.5, .medium)).foregroundStyle(theme.accent)
            } else if row.hasChildren {
                Text("1:12").font(theme.code(13)).minimumScaleFactor(0.7)
                Image(systemName: "circle.dotted").foregroundStyle(theme.accent).padding(.leading, 8)
            } else {
                Text("Completed").font(theme.ui(11.5)).foregroundStyle(theme.accent)
            }
        }
        .padding(.trailing, 10).frame(height: row.isRoot ? 40 : 34)
        .background(theme.ink.opacity(row.isRoot ? 0.095 : 0), in: RoundedRectangle(cornerRadius: 8))
        .padding(.leading, guides.indent)
        .background(guides)
    }
}

private struct Swatch: View {
    let preset: ThemePreset
    var body: some View {
        HStack(spacing: 4) {
            Text("Aa").font(.system(size: 11, weight: .bold)).foregroundStyle(RGB(preset.ink).color)
            Capsule().fill(RGB(preset.accent).color).frame(width: 6, height: 12)
        }
        .frame(width: 42, height: 24)
        .background(RGB(preset.surface).color, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.15)))
        .accessibilityHidden(true)
    }
}

private struct FontControl: View {
    @Environment(\.threadTheme) private var theme
    let title: String
    let isCode: Bool
    let installed: [String]
    @Binding var family: String
    @Binding var size: Int
    let linked: Bool
    @State private var showing = false

    private var resolved: String { isCode ? theme.values.codeFont : theme.values.uiFont }
    private var systemName: String { isCode ? "System Mono" : "System" }
    private var label: String {
        if !linked, family.isEmpty {
            return resolved.isEmpty ? "Theme default" : "Default (\(resolved))"
        }
        return resolved.isEmpty ? systemName : resolved
    }

    var body: some View {
        let points = isCode ? theme.values.codeSize : theme.values.uiSize
        let range = isCode ? 8...24 : 11...16
        HStack(spacing: 10) {
            Text(title).font(.system(size: 13, weight: .medium)).frame(width: 70, alignment: .leading)
            Button { showing = true } label: {
                HStack {
                    Text(label).lineLimit(1)
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .padding(.horizontal, 10).frame(height: 32)
                .background(theme.ink.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Choose \(title)").accessibilityValue(label)
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                FontList(isCode: isCode, installed: installed, systemName: systemName, selected: family) {
                    family = $0
                    showing = false
                }
            }
            HStack(spacing: 0) {
                Button { size -= 1 } label: { sign("minus") }
                    .disabled(points <= range.lowerBound).accessibilityLabel("Decrease \(title) size")
                Text("\(points) px").font(.system(size: 12).monospacedDigit()).frame(width: 44)
                Button { size += 1 } label: { sign("plus") }
                    .disabled(points >= range.upperBound).accessibilityLabel("Increase \(title) size")
            }
            .background(theme.ink.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
        }
        .font(.system(size: 13))
    }

    private func sign(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 11, weight: .semibold))
            .frame(width: 31, height: 32).contentShape(Rectangle())
    }
}

private struct FontList: View {
    @Environment(\.threadTheme) private var theme
    let isCode: Bool
    let installed: [String]
    let systemName: String
    let selected: String
    let pick: (String) -> Void
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        let results = query.isEmpty ? installed : installed.filter { $0.localizedCaseInsensitiveContains(query) }
        VStack(spacing: 9) {
            HStack {
                Image(systemName: "magnifyingglass")
                TextField("Search installed fonts", text: $query).textFieldStyle(.plain).focused($focused)
                    .onSubmit { if let family = results.first, !query.isEmpty { pick(family) } }
            }
            .padding(9).background(theme.ink.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
            ScrollView {
                LazyVStack(spacing: 2) {
                    if query.isEmpty {
                        option("", "Theme default")
                        option("system", systemName)
                        Divider()
                    }
                    ForEach(results, id: \.self) { option($0, $0) }
                    if results.isEmpty { Text("No matching fonts").foregroundStyle(theme.muted).padding(.top, 24) }
                }
            }.id(query)
        }
        .buttonStyle(.plain).padding(10).frame(width: 302, height: 316)
        .foregroundStyle(theme.ink).background(theme.background)
        .onAppear { focused = true }
    }

    private func option(_ id: String, _ name: String) -> some View {
        Button { pick(id) } label: {
            HStack {
                Text(name).font(.system(size: 13)).lineLimit(1)
                Spacer()
                if selected == id { Image(systemName: "checkmark").foregroundStyle(theme.accent) }
                if !id.isEmpty && id != "system" {
                    Text(isCode ? "01:23" : "Aa").font(.custom(id, fixedSize: 15)).lineLimit(1)
                        .frame(width: 54, alignment: .trailing)
                }
            }
            .padding(.horizontal, 9).frame(height: 32).contentShape(Rectangle())
        }
        .buttonStyle(PickerRowStyle()).accessibilityLabel(name)
        .accessibilityAddTraits(id == selected ? .isSelected : [])
    }
}
