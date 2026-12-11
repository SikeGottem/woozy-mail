// Settings' Appearance parts: each theme as a small live preview tile with its name, worn at once on a click, a line when the theme's own font isn't on this Mac, the accent colour control with the system colour wheel, Home on or off, and Home's picture and wallpaper controls.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ThemePicker: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            // A grid, so any number of themes wraps to more rows at one tile size.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 150), spacing: Space.m, alignment: .top)], alignment: .leading, spacing: Space.m) {
                ForEach(Theme.all) { theme in
                    ThemeTile(theme: theme, on: theme.id == model.themeID) { model.setTheme(theme.id) }
                }
            }
            if !model.theme.hasItsFont(), let font = model.theme.font {
                Text(font.howToGet).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One accent colour for every theme: the Mac's colour wheel, worn live as it moves, and a way back to the theme's own. The
/// control only: Settings' row gives it its label.
struct AccentRow: View {
    static let id = "accent-row"
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        HStack(spacing: Space.m) {
            if isSnapshot {
                // Pictures can't draw the AppKit well: the colour in a small round swatch.
                Circle().fill(shown).frame(width: 22, height: 22)
                    .overlay(Circle().strokeBorder(ink.rule, lineWidth: ink.hairline))
            } else {
                ColorPicker("Accent colour", selection: picked, supportsOpacity: false)
                    .labelsHidden()
                    .help("Pick any colour. It is adjusted only as far as it needs to be to stay readable.")
            }
            if model.accentHex != nil {
                TextButton(title: "Use the theme's colour", tone: .quiet, help: "Back to \(model.theme.name)'s own accent") {
                    model.setAccent(nil)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: Height.compact)
    }

    /// The colour as picked (not as adjusted), or the theme's own.
    private var shown: Color { AccentColour.parse(model.accentHex)?.color ?? ink.accent }

    private var picked: Binding<Color> {
        Binding(get: { shown }, set: { model.setAccent(AccentColour.hex(Contrast.RGBA($0))) })
    }
}

/// The colours of your own on the theme worn: a well for each of background, panels, text and accent, kept for this theme
/// in the appearance on show, each with a way back to the theme's own.
struct ThemeColourRow: View {
    @Bindable var model: AppModel
    var role: ThemeColours.Role
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        let hex = model.colours(dark: ink.askedDark)[role]
        HStack(spacing: Space.m) {
            if isSnapshot {
                // Pictures can't draw the AppKit well: the colour in a small round swatch.
                Circle().fill(shown).frame(width: 22, height: 22)
                    .overlay(Circle().strokeBorder(ink.rule, lineWidth: ink.hairline))
            } else {
                ColorPicker(role.title, selection: picked, supportsOpacity: false)
                    .labelsHidden()
                    .help("Pick any colour for \(model.theme.name)'s \(role.title.lowercased()).")
            }
            if hex != nil {
                TextButton(title: "Use the theme's", tone: .quiet, help: "Back to \(model.theme.name)'s own \(role.title.lowercased())") {
                    model.setThemeColour(role, nil, dark: ink.askedDark)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: Height.compact)
    }

    /// The colour as picked (not as adjusted), or what the theme draws there now.
    private var shown: Color {
        if let picked = AccentColour.parse(model.colours(dark: ink.askedDark)[role]) { return picked.color }
        switch role {
        case .background: return ink.style.flood?.block ?? ink.ground.base
        case .panels: return ink.paper
        case .text: return ink.primary
        case .accent: return ink.accent
        }
    }

    private var picked: Binding<Color> {
        Binding(get: { shown }, set: { model.setThemeColour(role, AccentColour.hex(Contrast.RGBA($0)), dark: ink.askedDark) })
    }
}

/// Every colour picked for the theme worn, in the appearance on show, back to the theme's own.
struct ThemeColoursReset: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink

    var body: some View {
        if !model.colours(dark: ink.askedDark).isEmpty {
            TextButton(title: "Use \(model.theme.name)'s own colours", tone: .quiet, help: "Every colour picked for \(model.theme.name) back to the theme's") {
                model.resetThemeColours(dark: ink.askedDark)
            }
        }
    }
}

/// One theme: a little window drawn in that theme (its ground, a sheet with two lines of words and an accent mark), then its name.
private struct ThemeTile: View {
    var theme: Theme
    var on: Bool
    var pick: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: Space.xs) {
                // Inked reads the theme from outside it, so the tile's own theme goes on after.
                // The tile's box is fixed here, so every theme's picture is the same size whatever it draws.
                Color.clear
                    .frame(maxWidth: .infinity).frame(height: 72)
                    .overlay { ThemePreview().inked().environment(\.theme, theme.id) }
                    .clipShape(RoundedRectangle(cornerRadius: ink.radius.card, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: ink.radius.card, style: .continuous)
                            .strokeBorder(on ? ink.choiceMark : (hovering ? ink.secondary : ink.rule), lineWidth: on ? Stroke.ring : ink.hairline)
                    }
                Text(theme.name).type(.note, on ? .semibold : .regular).foregroundStyle(ink.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(theme.summary)
        .accessibilityLabel("\(theme.name) theme")
        .accessibilityHint(theme.summary)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// The picture inside a tile, in whatever theme the environment wears.
private struct ThemePreview: View {
    @Environment(\.ink) private var ink

    var body: some View {
        if ink.style.cards == .ruled { ruled } else { filled }
    }

    /// A ruled style's own preview: thin capital lines on its ground, a hairline, and its one accent dot.
    private var ruled: some View {
        ZStack(alignment: .topLeading) {
            GroundFill()
            VStack(alignment: .leading, spacing: 3) {
                Rectangle().fill(ink.primary).frame(width: 46, height: 1.5)
                Rectangle().fill(ink.primary).frame(width: 30, height: 1.5).padding(.leading, 14)
                Rectangle().fill(ink.primary).frame(width: 38, height: 1.5).padding(.leading, 6)
                Rectangle().fill(ink.rule).frame(height: 0.5).padding(.top, 6)
                Rectangle().fill(ink.secondary).frame(width: 24, height: 1)
                Rectangle().fill(ink.rule).frame(height: 0.5)
            }
            .padding(.top, 12)
            .padding(.horizontal, 8)
            Circle().fill(ink.accent).frame(width: 14, height: 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(8)
        }
        .accessibilityHidden(true)
    }

    private var filled: some View {
        ZStack(alignment: .topLeading) {
            GroundFill()
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 4) {
                    Capsule().fill(ink.primary).frame(width: 22, height: 3)
                    Capsule().fill(ink.secondary.opacity(0.7)).frame(width: 16, height: 3)
                    Capsule().fill(ink.secondary.opacity(0.7)).frame(width: 19, height: 3)
                }
                .padding(.top, 10)
                .padding(.leading, 8)
                .frame(maxHeight: .infinity, alignment: .top)
                .floodPane()
                let shape = RoundedRectangle(cornerRadius: ink.radius.sheet / 2.5, style: .continuous)
                VStack(alignment: .leading, spacing: 4) {
                    Capsule().fill(ink.primary).frame(width: 40, height: 4)
                    Capsule().fill(ink.secondary.opacity(0.7)).frame(width: 52, height: 3)
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(ink.card).frame(height: 12)
                    Capsule().fill(ink.accent).frame(width: 22, height: 7)
                }
                .padding(7)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(shape.fill(ink.paper).overlay(shape.strokeBorder(ink.sheet.edge, lineWidth: ink.sheet.edgeWidth)))
                .padding([.top, .trailing, .bottom], 6)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Home on or off: off, the switcher has no Home and nothing opens on it. The control only.
struct HomeShownRow: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: Space.m) {
            SwitchToggle(title: "Show the Home screen", on: model.showsHome,
                         help: "Home is a screen of the day's top things, first in the places at the left") {
                model.setShowsHome(!model.showsHome)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: Height.compact)
    }
}

/// Home's own picture: pick an image (copied into the app's folder, shown softly blurred under the veil), or go back to the
/// theme's colours. The control only.
struct HomePictureRow: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: Space.m) {
            TextButton(title: model.homePicture == nil ? "Home picture…" : "Change picture…", tone: .accent,
                       help: "Lay Home on a picture of your own. It is copied into Woozy Mail's folder.") { pick() }
            if model.homePicture != nil {
                TextButton(title: "Remove picture", tone: .quiet, help: "Back to the theme's colours") { model.removeHomePicture() }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: Height.compact)
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Use picture"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await model.setHomePictureAsync(from: url) }
    }
}
