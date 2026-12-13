import SwiftUI

/// Smart AI Teams color presets — aligned with `multi-tenant-mclite/src/lib/designSystem.ts`.
enum SATColorPresetId: String, CaseIterable, Identifiable {
    case sage
    case atelier
    case aurora
    case ember

    var id: String { rawValue }

    var label: String {
        switch self {
        case .sage: "Sage"
        case .atelier: "Atelier"
        case .aurora: "Aurora"
        case .ember: "Ember"
        }
    }

    static func resolved(stored: String?) -> SATColorPresetId {
        guard let stored, let match = SATColorPresetId(rawValue: stored) else { return .atelier }
        return match
    }
}

struct SATThemePalette {
    let bg: Color
    let bgEnd: Color
    let surface: Color
    let surfaceMuted: Color
    let border: Color
    let text: Color
    let textMuted: Color
    let primary: Color
    let primaryStrong: Color
    let primarySoft: Color
    /// Foreground on primary-filled controls (FAB glyph, CTA label on primary buttons).
    let primaryOn: Color
    let success: Color
    let danger: Color
    let shadowSoft: Color
}

@Observable
final class SATTheme {
    // Value-only cleanup avoids the current isolated implicit-deinit runtime trap.
    deinit {}
    var colorScheme: ColorScheme {
        didSet {
            UserDefaults.standard.set(Self.storedValue(for: colorScheme), forKey: AppConfig.colorSchemeStorageKey)
        }
    }
    var preset: SATColorPresetId {
        didSet {
            UserDefaults.standard.set(preset.rawValue, forKey: AppConfig.colorPresetStorageKey)
        }
    }

    init(colorScheme: ColorScheme? = nil) {
        SATFont.registerIfNeeded()
        let storedColorScheme = UserDefaults.standard.string(forKey: AppConfig.colorSchemeStorageKey)
        self.colorScheme = colorScheme ?? Self.resolvedColorScheme(stored: storedColorScheme)
        let stored = UserDefaults.standard.string(forKey: AppConfig.colorPresetStorageKey)
        self.preset = SATColorPresetId.resolved(stored: stored)
    }

    private static func resolvedColorScheme(stored: String?) -> ColorScheme {
        switch stored {
        case "dark": .dark
        case "light": .light
        default: .light
        }
    }

    private static func storedValue(for colorScheme: ColorScheme) -> String {
        colorScheme == .dark ? "dark" : "light"
    }

    var palette: SATThemePalette {
        let dark = colorScheme == .dark
        switch preset {
        case .sage:
            return dark ? Self.sageDark : Self.sageLight
        case .atelier:
            return dark ? Self.atelierDark : Self.atelierLight
        case .aurora:
            return dark ? Self.auroraDark : Self.auroraLight
        case .ember:
            return dark ? Self.emberDark : Self.emberLight
        }
    }

    // MARK: - Sage (default)

    private static let sageLight = SATThemePalette(
        bg: Color(hex: "#e6eed6"),
        bgEnd: Color(hex: "#f1f4e8"),
        surface: Color(hex: "#f1f4e8"),
        surfaceMuted: Color(hex: "#e2e8d4"),
        border: Color(hex: "#c5cea8"),
        text: Color(hex: "#2f342a"),
        textMuted: Color(hex: "#4a5240"),
        primary: Color(hex: "#7880b5"),
        primaryStrong: Color(hex: "#5c6494"),
        primarySoft: Color(hex: "#dde2c6"),
        primaryOn: Color(hex: "#f1f4e8"),
        success: Color(hex: "#0d8a5f"),
        danger: Color(hex: "#c41e3a"),
        shadowSoft: Color(hex: "#2f342a").opacity(0.08)
    )

    private static let sageDark = SATThemePalette(
        bg: Color(hex: "#090c02"),
        bgEnd: Color(hex: "#0d1009"),
        surface: Color(hex: "#12150e"),
        surfaceMuted: Color(hex: "#0d1009"),
        border: Color(hex: "#2a3220"),
        text: Color(hex: "#cfd6bf"),
        textMuted: Color(hex: "#a8b096"),
        primary: Color(hex: "#5c6494"),
        primaryStrong: Color(hex: "#4a5278"),
        primarySoft: Color(hex: "#7880b5").opacity(0.24),
        primaryOn: Color(hex: "#e6eed6"),
        success: Color(hex: "#34d399"),
        danger: Color(hex: "#fb7185"),
        shadowSoft: Color.black.opacity(0.45)
    )

    // MARK: - Atelier

    private static let atelierLight = SATThemePalette(
        bg: Color(hex: "#f8fafc"),
        bgEnd: Color(hex: "#ffffff"),
        surface: Color(hex: "#ffffff"),
        surfaceMuted: Color(hex: "#f1f5f9"),
        border: Color(hex: "#e2e8f0"),
        text: Color(hex: "#0f172a"),
        textMuted: Color(hex: "#475569"),
        primary: Color(hex: "#4f46e5"),
        primaryStrong: Color(hex: "#4338ca"),
        primarySoft: Color(hex: "#e0e7ff"),
        primaryOn: Color(hex: "#ffffff"),
        success: Color(hex: "#059669"),
        danger: Color(hex: "#e11d48"),
        shadowSoft: Color(hex: "#0f172a").opacity(0.06)
    )

    private static let atelierDark = SATThemePalette(
        bg: Color(hex: "#0f172a"),
        bgEnd: Color(hex: "#1e293b"),
        surface: Color(hex: "#1e293b"),
        surfaceMuted: Color(hex: "#334155"),
        border: Color(hex: "#475569"),
        text: Color(hex: "#f8fafc"),
        textMuted: Color(hex: "#94a3b8"),
        primary: Color(hex: "#818cf8"),
        primaryStrong: Color(hex: "#a5b4fc"),
        primarySoft: Color(hex: "#4f46e5").opacity(0.25),
        primaryOn: Color(hex: "#f8fafc"),
        success: Color(hex: "#34d399"),
        danger: Color(hex: "#fb7185"),
        shadowSoft: Color.black.opacity(0.4)
    )

    // MARK: - Aurora

    private static let auroraLight = SATThemePalette(
        bg: Color(hex: "#ecfeff"),
        bgEnd: Color(hex: "#f0fdfa"),
        surface: Color(hex: "#ffffff"),
        surfaceMuted: Color(hex: "#ccfbf1"),
        border: Color(hex: "#99f6e4"),
        text: Color(hex: "#134e4a"),
        textMuted: Color(hex: "#0f766e"),
        primary: Color(hex: "#0d9488"),
        primaryStrong: Color(hex: "#0f766e"),
        primarySoft: Color(hex: "#ccfbf1"),
        primaryOn: Color(hex: "#ffffff"),
        success: Color(hex: "#059669"),
        danger: Color(hex: "#e11d48"),
        shadowSoft: Color(hex: "#134e4a").opacity(0.06)
    )

    private static let auroraDark = SATThemePalette(
        bg: Color(hex: "#042f2e"),
        bgEnd: Color(hex: "#064e3b"),
        surface: Color(hex: "#134e4a"),
        surfaceMuted: Color(hex: "#115e59"),
        border: Color(hex: "#0f766e"),
        text: Color(hex: "#ccfbf1"),
        textMuted: Color(hex: "#5eead4"),
        primary: Color(hex: "#2dd4bf"),
        primaryStrong: Color(hex: "#5eead4"),
        primarySoft: Color(hex: "#0d9488").opacity(0.3),
        primaryOn: Color(hex: "#ecfeff"),
        success: Color(hex: "#34d399"),
        danger: Color(hex: "#fb7185"),
        shadowSoft: Color.black.opacity(0.4)
    )

    // MARK: - Ember

    private static let emberLight = SATThemePalette(
        bg: Color(hex: "#fff1f2"),
        bgEnd: Color(hex: "#ffffff"),
        surface: Color(hex: "#ffffff"),
        surfaceMuted: Color(hex: "#ffe4e6"),
        border: Color(hex: "#fecdd3"),
        text: Color(hex: "#881337"),
        textMuted: Color(hex: "#9f1239"),
        primary: Color(hex: "#e11d48"),
        primaryStrong: Color(hex: "#be123c"),
        primarySoft: Color(hex: "#ffe4e6"),
        primaryOn: Color(hex: "#ffffff"),
        success: Color(hex: "#059669"),
        danger: Color(hex: "#be123c"),
        shadowSoft: Color(hex: "#881337").opacity(0.06)
    )

    private static let emberDark = SATThemePalette(
        bg: Color(hex: "#1c0a0e"),
        bgEnd: Color(hex: "#2a0f18"),
        surface: Color(hex: "#3f0d1a"),
        surfaceMuted: Color(hex: "#500724"),
        border: Color(hex: "#9f1239"),
        text: Color(hex: "#ffe4e6"),
        textMuted: Color(hex: "#fda4af"),
        primary: Color(hex: "#fb7185"),
        primaryStrong: Color(hex: "#fecdd3"),
        primarySoft: Color(hex: "#e11d48").opacity(0.28),
        primaryOn: Color(hex: "#fff1f2"),
        success: Color(hex: "#34d399"),
        danger: Color(hex: "#f43f5e"),
        shadowSoft: Color.black.opacity(0.45)
    )
}

private struct SATThemeKey: EnvironmentKey {
    static let defaultValue = SATTheme()
}

extension EnvironmentValues {
    var satTheme: SATTheme {
        get { self[SATThemeKey.self] }
        set { self[SATThemeKey.self] = newValue }
    }
}

extension View {
    /// Keeps SwiftUI environment in sync when preset or color scheme changes.
    func satThemePaletteSync() -> some View {
        modifier(SATThemePaletteSyncModifier())
    }

    /// Sheets do not always inherit `@Observable` / theme from the presenter — pass explicitly.
    func satModalEnvironments(session: AppSession, theme: SATTheme) -> some View {
        environment(session)
            .environment(session.subscriptionStore)
            .environment(\.satTheme, theme)
            .satThemePaletteSync()
    }
}

private struct SATThemePaletteSyncModifier: ViewModifier {
    @Environment(\.satTheme) private var theme

    func body(content: Content) -> some View {
        content
            .tint(theme.palette.primary)
            .animation(SATMotion.spring, value: theme.preset)
            .animation(SATMotion.spring, value: theme.colorScheme)
    }
}
