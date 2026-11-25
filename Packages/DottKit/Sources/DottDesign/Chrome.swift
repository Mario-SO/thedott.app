import SwiftUI

// Content sits on clean cards; chrome (toolbars, pills, tab bars, floating
// buttons) floats as Liquid Glass.

public extension View {
    /// Floating glass chrome: a capsule or rounded panel of Liquid Glass.
    func dottGlass(cornerRadius: CGFloat? = nil, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(GlassChrome(cornerRadius: cornerRadius, tint: tint, interactive: interactive))
    }

    /// A clean content card: white (light) or graphite (dark), a hairline and a soft shadow.
    func dottCard(cornerRadius: CGFloat = Dott.cornerRadius, padding: CGFloat = 0) -> some View {
        self
            .padding(padding)
            .background(Dott.surface, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(Dott.hairline, lineWidth: 1))
            .shadow(color: .black.opacity(0.05), radius: 1, y: 1)
            .shadow(color: .black.opacity(0.06), radius: 16, y: 8)
    }
}

struct GlassChrome: ViewModifier {
    var cornerRadius: CGFloat?
    var tint: Color?
    var interactive: Bool

    func body(content: Content) -> some View {
        let glass = Glass.regular.tint(tint).interactive(interactive)
        if let cornerRadius {
            content.glassEffect(glass, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            content.glassEffect(glass, in: Capsule())
        }
    }
}

/// An event block: white card stock with a solid colour edge and a light tint.
public struct EventCardStyle: ViewModifier {
    var color: Color
    var compact: Bool
    @Environment(\.colorScheme) private var scheme

    public init(color: Color, compact: Bool = false) {
        self.color = color
        self.compact = compact
    }

    public func body(content: Content) -> some View {
        content
            .padding(.leading, compact ? 7 : 10)
            .padding(.trailing, 6)
            .padding(.vertical, compact ? 3 : 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                RoundedRectangle(cornerRadius: Dott.cardRadius - 2, style: .continuous)
                    .fill(Dott.raised)
                    .overlay(RoundedRectangle(cornerRadius: Dott.cardRadius - 2, style: .continuous).fill(color.opacity(scheme == .dark ? 0.20 : 0.10)))
            }
            .overlay(alignment: .leading) {
                Capsule().fill(color).frame(width: 3).padding(.vertical, 4).padding(.leading, 3)
            }
            .overlay(RoundedRectangle(cornerRadius: Dott.cardRadius - 2, style: .continuous).strokeBorder(color.opacity(0.28), lineWidth: 0.75))
            .shadow(color: color.opacity(0.10), radius: 3, y: 1)
    }
}

public extension View {
    func eventCard(_ color: Color, compact: Bool = false) -> some View {
        modifier(EventCardStyle(color: color, compact: compact))
    }
}

/// The embossed round checkbox: a debossed well when open, a filled accent dot with a check when done.
public struct TodoCheckbox: View {
    @Binding var isOn: Bool
    var color: Color
    var size: CGFloat

    public init(isOn: Binding<Bool>, color: Color = Dott.accent, size: CGFloat = 20) {
        self._isOn = isOn
        self.color = color
        self.size = size
    }

    public var body: some View {
        Button {
            withAnimation(.spring(duration: 0.25, bounce: 0.35)) { isOn.toggle() }
        } label: {
            ZStack {
                Circle()
                    .fill(isOn ? AnyShapeStyle(color) : AnyShapeStyle(Dott.shade))
                    .overlay(
                        Circle().strokeBorder(isOn ? color.opacity(0.6) : Dott.hairline, lineWidth: 1)
                    )
                    // Debossed well: inner shadow at the top.
                    .overlay(
                        Circle()
                            .stroke(Color.black.opacity(isOn ? 0 : 0.10), lineWidth: 2)
                            .blur(radius: 1.2)
                            .offset(y: 1)
                            .mask(Circle())
                    )
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: size * 0.5, weight: .bold))
                        .foregroundStyle(.white)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "Done" : "Not done")
        .accessibilityAddTraits(.isToggle)
    }
}

/// A small mono uppercase tag ("WORK", "NOW").
public struct TagLabel: View {
    var text: String
    var color: Color
    public init(_ text: String, color: Color = Dott.inkSoft) {
        self.text = text
        self.color = color
    }
    public var body: some View {
        Text(text.uppercased())
            .font(DottFont.label(9))
            .tracking(0.6)
            .foregroundStyle(color)
    }
}
