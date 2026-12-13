import SwiftUI
import CoreText
import UIKit

/// Digital Atelier typography — aligned with `www.smartaiteam` / tenant `playfair` preset:
/// Playfair Display (titles) + Plus Jakarta Sans (body), Inter fallback.
enum SATFont {
    /// Serif display — matches `--sa-font-title` / `font-serif` on marketing.
    static let titleFamily = "Playfair Display"
    /// UI sans — matches `--sa-font-body` default (`Plus Jakarta Sans`, Inter fallback).
    static let bodyFamily = "Plus Jakarta Sans"
    static let bodyFallbackFamily = "Inter"

    private static let bundledFonts: [(resource: String, subdirectory: String?)] = [
        ("PlayfairDisplay-Variable", "Fonts"),
        ("PlusJakartaSans-Variable", "Fonts"),
        ("Inter-Variable", "Fonts"),
    ]

    private static var didRegister = false

    static func registerIfNeeded() {
        guard !didRegister else { return }
        didRegister = true
        for entry in bundledFonts {
            registerFontFile(named: entry.resource, subdirectory: entry.subdirectory)
        }
    }

    private static func registerFontFile(named name: String, subdirectory: String?) {
        let url =
            Bundle.main.url(forResource: name, withExtension: "ttf", subdirectory: subdirectory)
            ?? Bundle.main.url(forResource: name, withExtension: "ttf")
        guard let url else { return }
        var error: Unmanaged<CFError>?
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
    }

    private static func resolvedBodyFamily() -> String {
        UIFont(name: bodyFamily, size: 12) != nil ? bodyFamily : bodyFallbackFamily
    }

    private static func resolvedTitleFamily() -> String {
        UIFont(name: titleFamily, size: 12) != nil ? titleFamily : resolvedBodyFamily()
    }

    private static func titleFont(size: CGFloat, weight: Font.Weight) -> Font {
        .custom(resolvedTitleFamily(), size: size).weight(weight)
    }

    private static func bodyFont(size: CGFloat, weight: Font.Weight) -> Font {
        .custom(resolvedBodyFamily(), size: size).weight(weight)
    }

    // MARK: - Builders

    static func displayBold(_ size: CGFloat) -> Font { titleFont(size: size, weight: .bold) }
    static func regular(_ size: CGFloat) -> Font { bodyFont(size: size, weight: .regular) }
    static func medium(_ size: CGFloat) -> Font { bodyFont(size: size, weight: .medium) }
    static func semibold(_ size: CGFloat) -> Font { bodyFont(size: size, weight: .semibold) }
    static func bold(_ size: CGFloat) -> Font { bodyFont(size: size, weight: .bold) }

    // MARK: - Semantic scale (title = serif, body scale = Jakarta)

    static let largeTitle = titleFont(size: 34, weight: .bold)
    static let title = titleFont(size: 28, weight: .bold)
    static let title2 = titleFont(size: 22, weight: .semibold)
    static let title3 = titleFont(size: 20, weight: .semibold)
    static let headline = bodyFont(size: 17, weight: .semibold)
    static let body = bodyFont(size: 17, weight: .regular)
    static let callout = bodyFont(size: 16, weight: .regular)
    static let subheadline = bodyFont(size: 15, weight: .medium)
    static let footnote = bodyFont(size: 13, weight: .regular)
    static let caption = bodyFont(size: 12, weight: .medium)
    static let caption2 = bodyFont(size: 11, weight: .medium)

    /// Hero / sign-in display lines (marketing `font-serif` at large sizes).
    static let displayHero = displayBold(38)
}

private struct SATTypographyModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(SATFont.body)
            .environment(\.font, SATFont.body)
    }
}

extension View {
    func satTypography() -> some View {
        modifier(SATTypographyModifier())
    }
}

extension Font {
    static var satLargeTitle: Font { SATFont.largeTitle }
    static var satTitle: Font { SATFont.title }
    static var satTitle2: Font { SATFont.title2 }
    static var satTitle3: Font { SATFont.title3 }
    static var satHeadline: Font { SATFont.headline }
    static var satBody: Font { SATFont.body }
    static var satSubheadline: Font { SATFont.subheadline }
    static var satFootnote: Font { SATFont.footnote }
    static var satCaption: Font { SATFont.caption }
    static var satCaption2: Font { SATFont.caption2 }
    static var satDisplayHero: Font { SATFont.displayHero }
}

/// Brand geometry — 8pt corner radius ("ROUND_EIGHT").
enum SATRadius {
    static let card: CGFloat = 8
    static let control: CGFloat = 8
    static let sheet: CGFloat = 12
    /// Floating popover panels (rounder than cards).
    static let popup: CGFloat = 20
}
