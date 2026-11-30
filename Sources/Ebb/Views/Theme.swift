import SwiftUI

/// Ebb's palette, taken from a shoreline: deep water for what's used, shallow water for what
/// can go, sand for free space. One blue accent; coral and kelp only for warnings and success.
enum Tide {
    static let abyss = Color(hex: 0x0B1B33)
    static let deep = Color(hex: 0x142F52)
    static let ocean = Color(hex: 0x1F6FD1)
    static let lagoon = Color(hex: 0x3D7FD0)
    static let foam = Color(hex: 0x9CC3EE)
    static let sand = Color(hex: 0xE3C995)
    static let coral = Color(hex: 0xE0614A)
    static let kelp = Color(hex: 0x3E9C6E)
    static let lavender = Color(hex: 0x6C8FC4)
    static let slate = Color(hex: 0x6B7785)

    /// The one accent: fills of primary buttons, checks and selected chips.
    static let accent = ocean
    /// The accent as text, lighter at night so it stays readable.
    static let accentText = Color(light: 0x1F6FD1, dark: 0x79AEEE)

    // The shoreline that draws the disk.
    static let deepWater = deep
    static let shallowWater = lagoon
    static let wetSand = Color(hex: 0xC9A86B)
    static let sandInk = Color(hex: 0x3B2F17)

    /// Sky to sea behind the welcome and celebration scenes.
    static let seaBackground = LinearGradient(colors: [abyss, deep, Color(hex: 0x1D4F8C)], startPoint: .top, endPoint: .bottom)

    /// One shade of the sea per junk group, shared by group cards and badges.
    static func color(forGroup id: String) -> Color {
        switch id {
        case "packages": ocean
        case "projects": lagoon
        case "editors": Color(hex: 0x5A8FCB)
        case "docker": Color(hex: 0x2C5A94)
        case "xcode": lavender
        case "caches": wetSand
        default: slate
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    /// A colour that follows the system appearance.
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(Color(hex: isDark ? dark : light))
        })
    }
}

extension Int64 {
    /// "0 bytes" rather than "Zero KB", which reads like a headline.
    var bytes: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: self)
    }
}

/// Display text: plain SF at a fixed size. (Named for the rounded face it once used.)
extension Font {
    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight)
    }
}

// MARK: - Buttons

/// The primary call to action: a solid accent button. On the sea scenes it turns to sand.
struct TideButtonStyle: ButtonStyle {
    var compact = false
    var onDark = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let fill = onDark ? Tide.sand : Tide.accent
        configuration.label
            .font(compact ? .callout.weight(.semibold) : .system(size: 15, weight: .semibold))
            .foregroundStyle(onDark ? Tide.sandInk : .white)
            .padding(.horizontal, compact ? 14 : 20)
            .padding(.vertical, compact ? 7 : 11)
            .frame(minHeight: compact ? 30 : 44)
            .background(RoundedRectangle(cornerRadius: compact ? 8 : 10, style: .continuous)
                .fill(isEnabled ? fill.opacity(configuration.isPressed ? 0.8 : 1) : Color.gray.opacity(0.4)))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Quiet secondary button: an outlined rectangle. Its default size matches a compact primary
/// button; `large` matches a full-size one, for when the two sit side by side.
struct GlassButtonStyle: ButtonStyle {
    var onDark = false
    var large = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: large ? 10 : 8, style: .continuous)
        configuration.label
            .font(large ? .system(size: 15, weight: .medium) : .callout.weight(.medium))
            .foregroundStyle(onDark ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, large ? 20 : 14)
            .padding(.vertical, large ? 11 : 7)
            .frame(minHeight: large ? 44 : 30)
            .background(shape.fill(onDark ? AnyShapeStyle(.white.opacity(configuration.isPressed ? 0.2 : 0.1))
                                          : AnyShapeStyle(.quaternary.opacity(configuration.isPressed ? 0.9 : 0.5))))
            // Drawn inside the bounds so the outline doesn't make it taller than a filled button.
            .overlay(shape.strokeBorder(onDark ? AnyShapeStyle(.white.opacity(0.25)) : AnyShapeStyle(.separator)))
    }
}

// MARK: - Surfaces

/// A soft card used across every screen.
struct Card<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.background.secondary))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.separator.opacity(0.5)))
    }
}

/// Plain window background behind the detail views.
struct TideBackdrop: View {
    var body: some View {
        Rectangle().fill(.background).ignoresSafeArea()
    }
}

/// A flat tinted tile holding an SF Symbol, used as the icon for groups and tools.
struct SymbolTile: View {
    let symbol: String
    var color: Color = Tide.accent
    var size: CGFloat = 32

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(color.opacity(0.14))
            .frame(width: size, height: size)
            .overlay(Image(systemName: symbol).font(.system(size: size * 0.46, weight: .semibold)).foregroundStyle(color))
    }
}

/// A selectable pill used for filters.
struct FilterChip: View {
    let title: String
    var symbol: String?
    var tint: Color = Tide.accent
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol) }
                Text(title)
            }
            .lineLimit(1)
            .fixedSize()
            .font(.callout.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(isOn ? .white : .primary)
            .background(Capsule().fill(isOn ? AnyShapeStyle(tint) : AnyShapeStyle(.quaternary.opacity(0.6))))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.15), value: isOn)
    }
}

/// Round checkbox that matches the tide palette better than the stock square one.
struct RoundCheck: View {
    @Binding var isOn: Bool
    var mixed = false

    var body: some View {
        Button { isOn.toggle() } label: {
            ZStack {
                Circle().strokeBorder(isOn || mixed ? Color.clear : Color.secondary.opacity(0.5), lineWidth: 1.5)
                if isOn || mixed {
                    Circle().fill(Tide.accent)
                    Image(systemName: mixed ? "minus" : "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 20, height: 20)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.2, dampingFraction: 0.7), value: isOn)
    }
}
