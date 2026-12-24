import AppKit
import SwiftUI

/// Sideport's look: black on white, one orange for what needs doing, and the system font doing the rest.
enum Look {
    static let paper = adaptive(0xFFFFFF, 0x161615)
    static let ink = adaptive(0x111111, 0xF3F2EF)
    static let onInk = adaptive(0xFFFFFF, 0x161615)
    static let quiet = adaptive(0x5C5C5C, 0xA8A6A1)
    static let line = adaptive(0xE4E4E4, 0x333230)
    static let edge = adaptive(0xC9C9C9, 0x504E4B)
    static let soft = adaptive(0xEDEDED, 0x2B2A28)
    /// The orange as a fill, with white text on it.
    static let hot = adaptive(0xC93400, 0xC93400)
    /// The orange as text.
    static let hotInk = adaptive(0xC93400, 0xFF8255)

    static let margin: CGFloat = 44

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

extension View {
    /// A screen's headline.
    func headline(_ size: CGFloat) -> some View {
        font(.system(size: size, weight: .bold)).tracking(size * -0.014).foregroundStyle(Look.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The one button shape, filled for the main action and outlined for the rest.
struct BigButton: ButtonStyle {
    enum Kind { case hot, ink, soft, outline }
    var kind: Kind = .ink
    var height: CGFloat = 40
    var minWidth: CGFloat = 0

    func makeBody(configuration: Configuration) -> some View { Label(style: self, configuration: configuration) }

    private struct Label: View {
        let style: BigButton
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.system(size: style.height > 46 ? 16 : 14, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, style.height * 0.44)
                .frame(minWidth: style.minWidth, minHeight: style.height)
                .foregroundStyle(ink)
                .background(fill, in: shape)
                .overlay { if style.kind == .outline { shape.strokeBorder(Look.edge) } }
                .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
                .contentShape(shape)
        }

        private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: style.height * 0.24, style: .continuous) }
        private var fill: Color {
            switch style.kind {
            case .hot: return Look.hot
            case .ink: return Look.ink
            case .soft: return Look.soft
            case .outline: return .clear
            }
        }
        private var ink: Color {
            switch style.kind {
            case .hot: return .white
            case .ink: return Look.onInk
            case .soft, .outline: return Look.ink
            }
        }
    }
}

/// A button that's only words, for the header and the ends of rows.
struct TextButton: ButtonStyle {
    var color: Color = Look.ink
    func makeBody(configuration: Configuration) -> some View { Label(configuration: configuration, color: color) }

    private struct Label: View {
        let configuration: Configuration
        let color: Color
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(color)
                .underline(hovering && enabled)
                .frame(minHeight: 32)
                .opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// A bar that runs until a day, flat where it starts and round where it ends.
struct EndBar: Shape {
    var radius: CGFloat = 10

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.width, rect.height / 2)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: r)
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: r)
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// A bar with the day it ends written inside it, or just after it when it's too short.
struct DayBar: View {
    var reach: Double
    var label: String
    var hot: Bool
    var height: CGFloat = 58
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { g in
            let width = max(reach > 0 ? 6 : 0, g.size.width * reach)
            let inside = width > 92
            HStack(spacing: 10) {
                ZStack(alignment: .trailing) {
                    EndBar().fill(hot ? Look.hot : Look.ink)
                    if inside { text.foregroundStyle(hot ? Color.white : Look.onInk).padding(.trailing, 14) }
                }
                .frame(width: width)
                if !inside { text.foregroundStyle(hot ? Look.hotInk : Look.ink) }
            }
            .frame(height: height)
        }
        .frame(height: height)
        .animation(still ? nil : .spring(response: 0.75, dampingFraction: 0.86), value: reach)
        .animation(.easeOut(duration: 0.4), value: hot)
    }

    private var text: some View { Text(label).font(.system(size: 15, weight: .semibold)).lineLimit(1).fixedSize() }
}

/// An app icon with iOS's rounded-square shape.
struct AppIcon: View {
    var path: String?
    var size: CGFloat = 56
    /// Shown as a letter when the app has no icon.
    var name: String = ""

    var body: some View {
        Group {
            if let path, let image = NSImage(contentsOfFile: path) {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                ZStack {
                    Look.soft
                    Text(name.first.map { String($0).uppercased() } ?? "?")
                        .font(.system(size: size * 0.46, weight: .bold)).foregroundStyle(Look.ink)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous).strokeBorder(Look.ink.opacity(0.1)))
        .accessibilityHidden(true)
    }
}

struct SectionTitle: View {
    var title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Look.ink)
            if let subtitle {
                Text(subtitle).font(.system(size: 13)).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A one-pixel rule. `strong` ones separate sections, the others separate rows.
struct Rule: View {
    var strong = false
    var body: some View { Rectangle().fill(strong ? Look.ink : Look.line).frame(height: 1).accessibilityHidden(true) }
}

/// One thing to say, a line about it, and what to do: the shape every empty, full and undo message shares.
struct Notice<Mark: View, Actions: View>: View {
    var title: String
    var text: String
    @ViewBuilder var mark: Mark
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            mark.frame(height: 12).accessibilityHidden(true)
            Text(title).headline(30)
            Text(text).font(.system(size: 15)).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) { actions }.padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Equal blocks in a row, some of them filled: App IDs used, or the days of an empty week.
struct Blocks: View {
    var count: Int
    var filled: Int
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<count, id: \.self) { i in Rectangle().fill(i < filled ? Look.ink : Look.line) }
        }
    }
}

func byteSize(_ n: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
}

/// Picks files with the standard open panel.
@MainActor
func pickFiles(types: [String], multiple: Bool = false, directories: Bool = false, message: String? = nil) -> [URL] {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = multiple
    panel.canChooseDirectories = directories
    panel.canChooseFiles = !directories
    if !types.isEmpty { panel.allowedFileTypes = types }
    panel.message = message
    return panel.runModal() == .OK ? panel.urls : []
}

@MainActor
func copyToClipboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}
