import DottDesign
import DottModel
import SwiftUI

// User-placed decorations on a note: washi tape, stickers and ink marks. They
// sit on top of the note card at their stored x/y (0…1) and rotation, can be
// dragged to a new spot, tilted or removed from the context menu.

enum DecorationCatalog {
    /// More than this and a note stops feeling clean.
    static let limit = 6

    static let stickers: [(style: String, name: String)] = [
        ("airplane", "Airplane"), ("heart", "Heart"), ("star", "Star"),
        ("sun", "Sun"), ("🦃", "Turkey"), ("done", "Done!"),
    ]

    static let inks: [(style: String, name: String)] = [
        ("arrow", "Arrow"), ("circle", "Circle"), ("underline", "Underline"),
        ("star", "Star"), ("heart", "Heart"), ("check", "Check"),
        ("note:here!", "“here!”"), ("note:yes!", "“yes!”"),
    ]

    /// A spot that doesn't cover the text: tape on the card's top edge, stickers
    /// and ink down the right margin, skipping spots already taken.
    static func placement(for kind: Decoration.Kind, existing: [Decoration]) -> (x: Double, y: Double, rotation: Double) {
        let candidates: [(Double, Double)] = switch kind {
        case .washi: [(0.86, 0.012), (0.14, 0.012), (0.62, 0.012), (0.86, 0.5)]
        case .sticker: [(0.93, 0.2), (0.93, 0.38), (0.93, 0.56), (0.93, 0.74), (0.82, 0.1)]
        case .ink: [(0.88, 0.3), (0.88, 0.48), (0.88, 0.66), (0.88, 0.84)]
        }
        let free = candidates.first { c in
            !existing.contains { abs($0.x - c.0) < 0.08 && abs($0.y - c.1) < 0.07 }
        } ?? candidates[existing.count % candidates.count]
        let rotation: Double = switch kind {
        case .washi: Double.random(in: -7...7)
        case .sticker: Double.random(in: -12...10)
        case .ink: Double.random(in: -5...5)
        }
        return (free.0, free.1, rotation)
    }
}

/// One decoration, drawn at its natural size (rotation is applied by the layer).
struct DecorationView: View {
    var decoration: Decoration

    var body: some View {
        let color = Dott.color(named: decoration.colorName)
        switch decoration.kind {
        case .washi:
            WashiTape(color, pattern: WashiPattern(rawValue: decoration.style) ?? .stripes, width: 96, height: 22)
        case .sticker:
            Sticker(Self.stickerContent(decoration.style, color: color), size: 40, angle: 0)
        case .ink:
            InkMark(style: decoration.style, color: color)
        }
    }

    static func stickerContent(_ style: String, color: Color) -> Sticker.Content {
        switch style {
        case "airplane": .symbol("airplane", Dott.cobalt)
        case "heart": .symbol("heart.fill", Dott.red)
        case "star": .symbol("star.fill", Dott.amber)
        case "sun": .symbol("sun.max.fill", Color(hex: "#FF9F0A"))
        case "done": .text("done!", Dott.green)
        default:
            // An emoji, or any SF Symbol name an agent chose.
            style.unicodeScalars.first?.properties.isEmojiPresentation == true || style.count == 1
                ? .emoji(style) : .symbol(style, color)
        }
    }
}

/// A hand-drawn ink mark: arrow, loop, underline, star, heart, check or a few scribbled words.
struct InkMark: View {
    var style: String
    var color: Color

    var body: some View {
        let stroke = StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
        Group {
            if style.hasPrefix("note:") {
                Scribble(String(style.dropFirst(5)), color: color, size: 22, angle: 0)
                    .fixedSize()
            } else {
                switch style {
                case "arrow": InkArrow().stroke(color, style: stroke).frame(width: 58, height: 30)
                case "circle": InkCircle(seed: 2).stroke(color, style: stroke).frame(width: 92, height: 38)
                case "underline": InkUnderline(seed: 2).stroke(color, style: stroke).frame(width: 96, height: 10)
                case "heart": InkHeart().stroke(color, style: stroke).frame(width: 28, height: 26)
                case "check": InkCheck().stroke(color, style: stroke).frame(width: 30, height: 26)
                default: InkStar().stroke(color, style: stroke).frame(width: 30, height: 30)
                }
            }
        }
        .padding(4)
        .contentShape(Rectangle())
        .accessibilityHidden(true)
    }
}

/// A five-point star drawn in one stroke, a little uneven.
struct InkStar: Shape {
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        var p = Path()
        let wobble: [CGFloat] = [1, 0.94, 1.03, 0.97, 1.02, 1.04]
        for i in 0...5 {
            let a = -CGFloat.pi / 2 + CGFloat(i) * 4 * .pi / 5
            let pt = CGPoint(x: c.x + r * wobble[i] * cos(a), y: c.y + r * wobble[i] * sin(a))
            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        return p
    }
}

/// A heart drawn in one loop, not quite closed.
struct InkHeart: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: rect.midX + 1, y: rect.minY + h * 0.3))
        p.addCurve(to: CGPoint(x: rect.midX, y: rect.maxY),
                   control1: CGPoint(x: rect.minX + w * 0.68, y: rect.minY - h * 0.15),
                   control2: CGPoint(x: rect.maxX + w * 0.25, y: rect.minY + h * 0.5))
        p.addCurve(to: CGPoint(x: rect.midX - 2, y: rect.minY + h * 0.26),
                   control1: CGPoint(x: rect.minX - w * 0.25, y: rect.minY + h * 0.5),
                   control2: CGPoint(x: rect.minX + w * 0.3, y: rect.minY - h * 0.12))
        return p
    }
}

/// A quick check mark with a long tail.
struct InkCheck: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.55))
        p.addQuadCurve(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY),
                       control: CGPoint(x: rect.minX + rect.width * 0.2, y: rect.minY + rect.height * 0.75))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                       control: CGPoint(x: rect.minX + rect.width * 0.55, y: rect.minY + rect.height * 0.3))
        return p
    }
}

// MARK: Layer

/// Draws a note's decorations over its card and lets the user move them.
struct DecorationLayer: View {
    var decorations: [Decoration]
    var onChange: ([Decoration]) -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                ForEach(decorations) { decoration in
                    PlacedDecoration(decoration: decoration, canvas: geo.size) { updated in
                        replace(updated)
                    } onRemove: {
                        onChange(decorations.filter { $0.id != decoration.id })
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .coordinateSpace(.named(DecorationLayer.space))
    }

    static let space = "note-decorations"

    private func replace(_ updated: Decoration) {
        var all = decorations
        if let i = all.firstIndex(where: { $0.id == updated.id }) {
            all[i] = updated
            // The one just touched goes on top.
            all.append(all.remove(at: i))
        }
        onChange(all)
    }
}

private struct PlacedDecoration: View {
    var decoration: Decoration
    var canvas: CGSize
    var onUpdate: (Decoration) -> Void
    var onRemove: () -> Void

    @GestureState private var drag: CGSize = .zero
    @State private var hovering = false

    var body: some View {
        DecorationView(decoration: decoration)
            .rotationEffect(.degrees(decoration.rotation))
            .scaleEffect(drag == .zero ? (hovering ? 1.04 : 1) : 1.08)
            .shadow(color: .black.opacity(drag == .zero ? 0 : 0.18), radius: 8, y: 5)
            .animation(.spring(duration: 0.25, bounce: 0.3), value: drag == .zero)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named(DecorationLayer.space))
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        guard canvas.width > 0, canvas.height > 0 else { return }
                        var moved = decoration
                        moved.x = min(1, max(0, decoration.x + value.translation.width / canvas.width))
                        moved.y = min(1, max(0, decoration.y + value.translation.height / canvas.height))
                        onUpdate(moved)
                    }
            )
            .contextMenu {
                Button("Tilt Left", systemImage: "rotate.left") { tilt(-8) }
                Button("Tilt Right", systemImage: "rotate.right") { tilt(8) }
                Divider()
                Button("Remove", systemImage: "trash", role: .destructive, action: onRemove)
            }
            #if os(macOS)
            .help("Drag to move · right-click to tilt or remove")
            #endif
            .offset(drag)
            .position(x: decoration.x * canvas.width, y: decoration.y * canvas.height)
    }

    private func tilt(_ degrees: Double) {
        var d = decoration
        d.rotation += degrees
        onUpdate(d)
    }
}

// MARK: Picker

/// The Decorate popover: washi tape (pattern + colour), stickers, ink marks.
struct DecoratePicker: View {
    var count: Int
    var add: (Decoration.Kind, String, String) -> Void

    @State private var colorName = "cobalt"

    private var full: Bool { count >= DecorationCatalog.limit }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Decorate").font(DottFont.display(22))
                Spacer()
                Text("\(count) of \(DecorationCatalog.limit)")
                    .font(DottFont.mono(10))
                    .foregroundStyle(Dott.inkSoft)
            }

            HStack(spacing: 10) {
                ForEach(Dott.paletteNames, id: \.self) { name in
                    Button { colorName = name } label: {
                        Circle()
                            .fill(Dott.color(named: name))
                            .frame(width: 20, height: 20)
                            .padding(3)
                            .overlay(Circle().strokeBorder(name == colorName ? Dott.ink.opacity(0.6) : .clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name.capitalized)
                    .accessibilityAddTraits(name == colorName ? .isSelected : [])
                }
            }

            section("Washi tape") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 12) {
                    ForEach(WashiPattern.allCases, id: \.self) { pattern in
                        tile(pattern.rawValue.capitalized) { add(.washi, pattern.rawValue, colorName) } content: {
                            WashiTape(Dott.color(named: colorName), pattern: pattern, width: 76, height: 18)
                                .rotationEffect(.degrees(-3))
                        }
                    }
                }
            }

            section("Stickers") {
                HStack(spacing: 6) {
                    ForEach(DecorationCatalog.stickers, id: \.style) { item in
                        tile(item.name) { add(.sticker, item.style, colorName) } content: {
                            Sticker(DecorationView.stickerContent(item.style, color: Dott.color(named: colorName)), size: 32, angle: -6)
                                .fixedSize()
                        }
                    }
                }
            }

            section("Ink") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 8) {
                    ForEach(DecorationCatalog.inks, id: \.style) { item in
                        tile(item.name) { add(.ink, item.style, colorName) } content: {
                            InkMark(style: item.style, color: Dott.color(named: colorName))
                                .scaleEffect(0.62)
                                .frame(width: 60, height: 34)
                        }
                    }
                }
            }

            Text(full ? "That's plenty — remove one to add another." : hint)
                .font(.caption)
                .foregroundStyle(Dott.inkSoft)
        }
        .padding(18)
        .frame(width: 320)
    }

    private var hint: String {
        #if os(macOS)
        "Drag to move. Right-click to tilt or remove."
        #else
        "Drag to move. Touch and hold to tilt or remove."
        #endif
    }

    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(DottFont.label(9))
                .tracking(0.8)
                .foregroundStyle(Dott.inkSoft)
            content()
        }
    }

    private func tile<C: View>(_ name: String, action: @escaping () -> Void, @ViewBuilder content: () -> C) -> some View {
        Button(action: action) {
            content()
                .frame(maxWidth: .infinity, minHeight: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(DecorTileStyle())
        .disabled(full)
        .opacity(full ? 0.35 : 1)
        .accessibilityLabel(name)
        .help(name)
    }
}

private struct DecorTileStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(duration: 0.2, bounce: 0.4), value: configuration.isPressed)
    }
}
