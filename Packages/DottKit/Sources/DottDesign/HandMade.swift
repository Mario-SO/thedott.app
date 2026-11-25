import SwiftUI

// The hand-made detail layer: decorations on top of a clean app. Use 3–5 per
// screen at most; they're user-placed or celebratory and never cover content.

// MARK: Washi tape

public enum WashiPattern: String, CaseIterable, Sendable {
    case solid, stripes, dots, grid, gingham, zigzag
}

/// A strip of washi tape with torn ends, slightly translucent.
public struct WashiTape: View {
    var color: Color
    var pattern: WashiPattern
    var width: CGFloat
    var height: CGFloat

    public init(_ color: Color = Dott.accent, pattern: WashiPattern = .stripes, width: CGFloat = 72, height: CGFloat = 18) {
        self.color = color
        self.pattern = pattern
        self.width = width
        self.height = height
    }

    public var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            ctx.fill(Path(rect), with: .color(color.opacity(0.78)))
            let ink = GraphicsContext.Shading.color(.white.opacity(0.55))
            switch pattern {
            case .solid:
                break
            case .stripes:
                var x: CGFloat = -size.height
                while x < size.width {
                    var p = Path()
                    p.move(to: CGPoint(x: x, y: size.height))
                    p.addLine(to: CGPoint(x: x + size.height, y: 0))
                    p.addLine(to: CGPoint(x: x + size.height + 4, y: 0))
                    p.addLine(to: CGPoint(x: x + 4, y: size.height))
                    ctx.fill(p, with: ink)
                    x += 9
                }
            case .dots:
                var y: CGFloat = 3
                var row = 0
                while y < size.height {
                    var x: CGFloat = row.isMultiple(of: 2) ? 3 : 7
                    while x < size.width {
                        ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 2.6, height: 2.6)), with: ink)
                        x += 8
                    }
                    y += 5; row += 1
                }
            case .grid:
                var p = Path()
                stride(from: 0, through: size.width, by: 5).forEach { p.move(to: CGPoint(x: $0, y: 0)); p.addLine(to: CGPoint(x: $0, y: size.height)) }
                stride(from: 0, through: size.height, by: 5).forEach { p.move(to: CGPoint(x: 0, y: $0)); p.addLine(to: CGPoint(x: size.width, y: $0)) }
                ctx.stroke(p, with: ink, lineWidth: 0.8)
            case .gingham:
                for x in stride(from: 0, through: size.width, by: 8) {
                    ctx.fill(Path(CGRect(x: x, y: 0, width: 4, height: size.height)), with: .color(.white.opacity(0.28)))
                }
                for y in stride(from: 0, through: size.height, by: 8) {
                    ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 4)), with: .color(.white.opacity(0.28)))
                }
            case .zigzag:
                var p = Path()
                p.move(to: CGPoint(x: 0, y: size.height * 0.65))
                var x: CGFloat = 0
                var up = true
                while x < size.width {
                    x += 5
                    p.addLine(to: CGPoint(x: x, y: size.height * (up ? 0.35 : 0.65)))
                    up.toggle()
                }
                ctx.stroke(p, with: ink, lineWidth: 1.6)
            }
            _ = rect
        }
        .frame(width: width, height: height)
        .mask(TornStrip())
        .shadow(color: .black.opacity(0.10), radius: 1, y: 0.5)
        .accessibilityHidden(true)
    }
}

/// A rectangle whose short ends are torn (zig-zag), like hand-torn tape.
struct TornStrip: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let teeth = max(3, Int(rect.height / 3))
        let step = rect.height / CGFloat(teeth)
        p.move(to: CGPoint(x: 2, y: 0))
        p.addLine(to: CGPoint(x: rect.width - 2, y: 0))
        for i in 0..<teeth {
            let y = CGFloat(i) * step
            p.addLine(to: CGPoint(x: rect.width - (i.isMultiple(of: 2) ? 0 : 3), y: y + step / 2))
            p.addLine(to: CGPoint(x: rect.width - 2, y: y + step))
        }
        p.addLine(to: CGPoint(x: 2, y: rect.height))
        for i in (0..<teeth).reversed() {
            let y = CGFloat(i) * step
            p.addLine(to: CGPoint(x: i.isMultiple(of: 2) ? 0 : 3, y: y + step / 2))
            p.addLine(to: CGPoint(x: 2, y: y))
        }
        p.closeSubpath()
        return p
    }
}

// MARK: Ink

/// A hand-drawn loop around content: slightly off-round, overshooting where it closes.
public struct InkCircle: Shape {
    var seed: Double
    public init(seed: Double = 1) { self.seed = seed }

    public func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let rx = rect.width / 2, ry = rect.height / 2
        let steps = 64
        let start = -2.4 + seed * 0.3
        for i in 0...steps + 8 {
            let t = start + Double(i) / Double(steps) * 2 * .pi
            let wobble = 1 + 0.035 * sin(t * 3 + seed) + 0.02 * sin(t * 7 + seed * 2)
            let drift = Double(i) / Double(steps) * 0.06 // the stroke spirals out a little
            let x = c.x + rx * (wobble + drift) * cos(t)
            let y = c.y + ry * (wobble + drift) * sin(t)
            i == 0 ? p.move(to: CGPoint(x: x, y: y)) : p.addLine(to: CGPoint(x: x, y: y))
        }
        return p
    }
}

/// A hand-drawn underline: a single slightly wavy stroke that tapers.
public struct InkUnderline: Shape {
    var seed: Double
    public init(seed: Double = 1) { self.seed = seed }

    public func path(in rect: CGRect) -> Path {
        var p = Path()
        let y = rect.midY
        p.move(to: CGPoint(x: rect.minX, y: y + 1))
        p.addCurve(
            to: CGPoint(x: rect.maxX, y: y - 1.5),
            control1: CGPoint(x: rect.minX + rect.width * 0.3, y: y - 2.5 + sin(seed)),
            control2: CGPoint(x: rect.minX + rect.width * 0.7, y: y + 2.5)
        )
        return p
    }
}

/// A hand-drawn arrow, from leading to trailing, with a curve.
public struct InkArrow: Shape {
    public init() {}
    public func path(in rect: CGRect) -> Path {
        var p = Path()
        let a = CGPoint(x: rect.minX, y: rect.maxY)
        let b = CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.3)
        p.move(to: a)
        p.addQuadCurve(to: b, control: CGPoint(x: rect.midX, y: rect.minY - rect.height * 0.2))
        p.move(to: b)
        p.addLine(to: CGPoint(x: b.x - 8, y: b.y - 4))
        p.move(to: b)
        p.addLine(to: CGPoint(x: b.x - 6, y: b.y + 7))
        return p
    }
}

public extension View {
    /// Circles this view in ink.
    func inkCircled(_ color: Color = Dott.accent, lineWidth: CGFloat = 1.8, inset: CGFloat = -6, seed: Double = 1) -> some View {
        overlay {
            InkCircle(seed: seed)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                .padding(inset)
                .allowsHitTesting(false)
        }
    }

    /// Underlines this view in ink.
    func inkUnderlined(_ color: Color = Dott.accent, lineWidth: CGFloat = 2, seed: Double = 1) -> some View {
        overlay(alignment: .bottom) {
            InkUnderline(seed: seed)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .frame(height: 6)
                .offset(y: 5)
                .allowsHitTesting(false)
        }
    }

    /// A highlighter swipe behind text.
    func highlighted(_ color: Color = Dott.highlighter) -> some View {
        background {
            RoundedRectangle(cornerRadius: 2)
                .fill(color.opacity(0.55))
                .padding(.horizontal, -2)
                .padding(.vertical, 2)
                .rotationEffect(.degrees(-0.6))
        }
    }
}

/// A scribbled margin note in handwriting.
public struct Scribble: View {
    var text: String
    var color: Color
    var size: CGFloat
    var angle: Double

    public init(_ text: String, color: Color = Dott.accent, size: CGFloat = 18, angle: Double = -3) {
        self.text = text
        self.color = color
        self.size = size
        self.angle = angle
    }

    public var body: some View {
        Text(text)
            .font(DottFont.hand(size))
            .foregroundStyle(color)
            .rotationEffect(.degrees(angle))
    }
}

// MARK: Paper bits

/// A die-cut sticker: a symbol or emoji with a thick white border and a soft shadow.
public struct Sticker: View {
    public enum Content: Sendable { case symbol(String, Color), emoji(String), text(String, Color) }
    var content: Content
    var size: CGFloat
    var angle: Double

    public init(_ content: Content, size: CGFloat = 34, angle: Double = -8) {
        self.content = content
        self.size = size
        self.angle = angle
    }

    public var body: some View {
        Group {
            switch content {
            case .symbol(let name, let color):
                Image(systemName: name)
                    .font(.system(size: size * 0.48, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(color, in: Circle())
            case .emoji(let e):
                Text(e).font(.system(size: size * 0.62))
                    .frame(width: size, height: size)
                    .background(.white, in: Circle())
            case .text(let s, let color):
                Text(s)
                    .font(DottFont.hand(size * 0.5))
                    .foregroundStyle(.white)
                    .padding(.horizontal, size * 0.3)
                    .frame(height: size * 0.75)
                    .background(color, in: Capsule())
            }
        }
        .padding(3)
        .background(.white, in: Capsule())
        .shadow(color: .black.opacity(0.18), radius: 2.5, y: 1.5)
        .rotationEffect(.degrees(angle))
        .accessibilityHidden(true)
    }
}

/// A sticky note with a slight curl shadow at the bottom-right.
public struct StickyNote<Content: View>: View {
    var color: Color
    var angle: Double
    var content: Content

    public init(color: Color = Dott.sticky, angle: Double = 2.5, @ViewBuilder content: () -> Content) {
        self.color = color
        self.angle = angle
        self.content = content()
    }

    public var body: some View {
        content
            .padding(12)
            .frame(minWidth: 120, alignment: .topLeading)
            .background {
                ZStack(alignment: .bottomTrailing) {
                    Rectangle().fill(color)
                    LinearGradient(colors: [.clear, .black.opacity(0.10)], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
            .shadow(color: .black.opacity(0.10), radius: 1, y: 1)
            .shadow(color: .black.opacity(0.16), radius: 8, x: 3, y: 6)
            .rotationEffect(.degrees(angle))
    }
}

/// A rubber stamp label: outlined mono caps, slightly rotated and speckled.
public struct RubberStamp: View {
    var text: String
    var color: Color
    var angle: Double
    public init(_ text: String, color: Color = Dott.red, angle: Double = -6) {
        self.text = text
        self.color = color
        self.angle = angle
    }
    public var body: some View {
        Text(text.uppercased())
            .font(DottFont.mono(10, weight: .bold))
            .tracking(1.5)
            .foregroundStyle(color.opacity(0.85))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(color.opacity(0.8), lineWidth: 1.5))
            .rotationEffect(.degrees(angle))
            .accessibilityHidden(true)
    }
}

#Preview("Hand-made details") {
    VStack(spacing: 24) {
        HStack(spacing: 12) {
            ForEach(WashiPattern.allCases, id: \.self) { p in
                WashiTape(Dott.color(named: Dott.paletteNames[WashiPattern.allCases.firstIndex(of: p)! % 5]), pattern: p, width: 60)
            }
        }
        Text("25").font(DottFont.display(40)).inkCircled()
        Text("Lisbon trip ideas").font(DottFont.display(28)).inkUnderlined()
        Text("before the crowds").highlighted()
        Scribble("you got this ♡")
        HStack { Sticker(.symbol("airplane", Dott.cobalt)); Sticker(.emoji("🦃")); Sticker(.text("done!", Dott.green)) }
        StickyNote { Text("Pack adapter!").font(DottFont.hand(22)) }
        RubberStamp("Week 48")
    }
    .padding(40)
    .background(Dott.canvas)
}
