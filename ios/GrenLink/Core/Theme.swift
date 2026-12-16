import SwiftUI
import UIKit

/// Les couleurs de GrenLink : le vert de l'icône, en clair et en sombre.
enum GL {
    private static func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }

    static let primary = dyn(0x16946A, 0x34C788)
    static let primarySoft = dyn(0xDDF3EA, 0x123A2C)
    static let blue = dyn(0x0B6E8C, 0x4FB3D3)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let muted = Color(uiColor: .secondaryLabel)
    static let danger = dyn(0xC8463F, 0xE8675F)
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    init(hex: UInt32) { self.init(uiColor: UIColor(hex: hex)) }
}

/// Le fond : un dégradé vert et bleu qui bouge à peine, pour que le verre ressorte.
struct GLBackground: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if #available(iOS 18.0, *) {
                TimelineView(.animation(minimumInterval: 1 / 20, paused: reduceMotion)) { ctx in
                    let t = reduceMotion ? 0 : ctx.date.timeIntervalSinceReferenceDate
                    let a = Float(sin(t / 3.3)) * 0.12
                    let b = Float(cos(t / 2.9)) * 0.12
                    MeshGradient(
                        width: 3, height: 3,
                        points: [
                            [0, 0], [0.5 + a, 0], [1, 0],
                            [0, 0.5 + b], [0.5 - a, 0.45 + b], [1, 0.5 - a],
                            [0, 1], [0.5 + b, 1], [1, 1],
                        ],
                        colors: colors
                    )
                }
            } else {
                LinearGradient(colors: [colors[0], colors[4], colors[8]], startPoint: .top, endPoint: .bottom)
            }
        }
        .ignoresSafeArea()
    }

    private var colors: [Color] {
        scheme == .dark ? [
            Color(hex: 0x05201A), Color(hex: 0x0A3A30), Color(hex: 0x071C2A),
            Color(hex: 0x082B24), Color(hex: 0x0C4638), Color(hex: 0x0A2C3D),
            Color(hex: 0x040E0C), Color(hex: 0x082420), Color(hex: 0x06131C),
        ] : [
            Color(hex: 0xD6F2E5), Color(hex: 0xE9F7F1), Color(hex: 0xD3ECF5),
            Color(hex: 0xC2E8D7), Color(hex: 0xF2FAF6), Color(hex: 0xC9E6F1),
            Color(hex: 0xE1F4EB), Color(hex: 0xCFEBE0), Color(hex: 0xE3F1F7),
        ]
    }
}

struct CardStyle: ViewModifier {
    var padding: CGFloat = 16
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        let base = content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
        if #available(iOS 26.0, *) {
            base.glassEffect(.regular, in: shape)
        } else {
            base.background(.ultraThinMaterial, in: shape)
        }
    }
}

struct GlassTinted: ViewModifier {
    let color: Color
    let shape: AnyShape
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.tint(color).interactive(), in: shape)
        } else {
            content.background(color.gradient, in: shape)
        }
    }
}

struct GlassPlain: ViewModifier {
    let shape: AnyShape
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            content.background(.ultraThinMaterial, in: shape)
        }
    }
}

extension View {
    func glCard(padding: CGFloat = 16) -> some View { modifier(CardStyle(padding: padding)) }

    func glBackground() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .scrollContentBackground(.hidden)
            .background { GLBackground() }
    }

    func glassTinted(_ color: Color, in shape: some Shape = Capsule()) -> some View {
        modifier(GlassTinted(color: color, shape: AnyShape(shape)))
    }

    func glassPlain(in shape: some Shape = Capsule()) -> some View {
        modifier(GlassPlain(shape: AnyShape(shape)))
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = GL.primary
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .foregroundStyle(.white)
            .glassTinted(color)
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .foregroundStyle(.primary)
            .glassPlain()
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
