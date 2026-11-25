import SwiftUI
#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

// Dott's look: clean white (light) or near-black (dark) surfaces, glass for
// chrome, cobalt as the one brand accent, and saturated calendar colours.
// No beige, cream, wood or brown anywhere. See docs/design.md.

public extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0x3D7BFF
        self.init(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    /// A colour that switches with the colour scheme.
    init(light: String, dark: String) {
        #if canImport(AppKit)
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(Color(hex: isDark ? dark : light))
        })
        #else
        self.init(uiColor: UIColor { traits in
            UIColor(Color(hex: traits.userInterfaceStyle == .dark ? dark : light))
        })
        #endif
    }
}

public enum Dott {
    // Surfaces
    public static let canvas = Color(light: "#FAFAFB", dark: "#0B0B0D")
    public static let surface = Color(light: "#FFFFFF", dark: "#141417")
    public static let raised = Color(light: "#FFFFFF", dark: "#1C1C21")
    public static let shade = Color(light: "#F2F3F5", dark: "#1C1C21")
    public static let hairline = Color(light: "#E6E7EB", dark: "#2A2A31")

    // Ink
    public static let ink = Color(light: "#111214", dark: "#F4F4F6")
    public static let inkSoft = Color(light: "#6B6E76", dark: "#9A9CA5")
    public static let inkFaint = Color(light: "#A3A6AD", dark: "#5E6069")

    // Brand
    public static let accent = Color(hex: "#2F6BFF")

    // Calendar & list colours
    public static let cobalt = Color(hex: "#3D7BFF")
    public static let green = Color(hex: "#22C55E")
    public static let violet = Color(hex: "#A855F7")
    public static let amber = Color(hex: "#FFB020")
    public static let red = Color(hex: "#FF4D3D")
    public static let graphite = Color(light: "#3A3C42", dark: "#C9CBD1")

    /// Sticky-note yellow (brighter than amber so ink reads on it).
    public static let sticky = Color(hex: "#FFD23F")
    public static let highlighter = Color(hex: "#FFE14D")

    public static let paletteNames = ["cobalt", "green", "violet", "amber", "red", "graphite"]

    public static func color(named name: String) -> Color {
        switch name {
        case "green": green
        case "violet": violet
        case "amber": amber
        case "red": red
        case "graphite": graphite
        default: cobalt
        }
    }

    // Metrics
    public static let cornerRadius: CGFloat = 14
    public static let cardRadius: CGFloat = 10
    public static let hourHeight: CGFloat = 56
}

// MARK: Type

public enum DottFont {
    /// Big dates and titles: the system serif (New York), light and tight.
    public static func display(_ size: CGFloat, italic: Bool = false) -> Font {
        let f = Font.system(size: size, weight: .regular, design: .serif)
        return italic ? f.italic() : f
    }

    /// Handwriting for scribbles and margin notes (Caveat, OFL — Sources/DottDesign/Resources).
    public static func hand(_ size: CGFloat) -> Font {
        FontRegistry.registerOnce()
        return Font.custom("Caveat", size: size).weight(.semibold)
    }

    public static func mono(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    /// Small uppercase labels ("WEEK 48", "DONE").
    public static func label(_ size: CGFloat = 10) -> Font {
        .system(size: size, weight: .semibold).width(.expanded)
    }
}

enum FontRegistry {
    nonisolated(unsafe) private static var done = false
    private static let lock = NSLock()

    static func registerOnce() {
        lock.lock(); defer { lock.unlock() }
        guard !done else { return }
        done = true
        if let url = Bundle.module.url(forResource: "Caveat-SemiBold", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}
