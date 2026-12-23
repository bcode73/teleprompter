import SwiftUI
import TeleprompterCore

/// Shared spacing, radii and colours.
enum Theme {
    enum Spacing {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 8
        static let s: CGFloat = 12
        static let m: CGFloat = 16
        static let l: CGFloat = 20
        static let xl: CGFloat = 28
        static let xxl: CGFloat = 40
    }

    enum Radius {
        static let small: CGFloat = 10
        static let medium: CGFloat = 16
        static let large: CGFloat = 22
    }

    /// The red used for anything that records.
    static let recordRed = Color(red: 1.0, green: 0.23, blue: 0.19)

    /// The amber of the app icon's light streak, used for Pro.
    static let proGradient = LinearGradient(
        colors: [Color(red: 1.0, green: 0.76, blue: 0.35), Color(red: 1.0, green: 0.48, blue: 0.1)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// The near-black of the app icon, behind Pro symbols.
    static let proTile = LinearGradient(
        colors: [Color(red: 0.11, green: 0.11, blue: 0.13), Color(red: 0.02, green: 0.02, blue: 0.03)],
        startPoint: .top,
        endPoint: .bottom
    )

    /// A soft gradient used behind hero elements.
    static let heroGradient = LinearGradient(
        colors: [Color.accentColor, Color.accentColor.opacity(0.65)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

extension Color {
    init(_ rgba: RGBAColor) {
        self.init(.sRGB, red: rgba.red, green: rgba.green, blue: rgba.blue, opacity: rgba.alpha)
    }
}

extension RGBAColor {
    /// Converts a SwiftUI colour to sRGB components.
    init(_ color: Color) {
        let uiColor = UIColor(color)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        if !uiColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
            // Grayscale or pattern colours: resolve through CoreGraphics.
            let converted = uiColor.cgColor.converted(
                to: CGColorSpace(name: CGColorSpace.sRGB)!,
                intent: .defaultIntent,
                options: nil
            )
            let components = converted?.components ?? [0, 0, 0, 1]
            if components.count >= 3 {
                red = components[0]; green = components[1]; blue = components[2]
                alpha = components.count >= 4 ? components[3] : 1
            } else {
                red = components.first ?? 0; green = red; blue = red
                alpha = components.count >= 2 ? components[1] : 1
            }
        }
        self.init(red: Double(red), green: Double(green), blue: Double(blue), alpha: Double(alpha))
    }

    var uiColor: UIColor {
        UIColor(red: red, green: green, blue: blue, alpha: alpha)
    }
}

// MARK: - Button styles

/// Full-width, filled call-to-action.
struct PrimaryButtonStyle: ButtonStyle {
    var tint: Color = .accentColor

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(tint, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

/// Tinted, secondary call-to-action.
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Color.accentColor)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

/// Round translucent button used over the camera preview.
struct GlassCircleButtonStyle: ButtonStyle {
    var diameter: CGFloat = 50
    var isActive = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: diameter * 0.38, weight: .semibold))
            .foregroundStyle(isActive ? Color.black : Color.white)
            .frame(width: diameter, height: diameter)
            .background {
                Circle()
                    .fill(isActive ? AnyShapeStyle(Color.white) : AnyShapeStyle(.ultraThinMaterial))
                    .environment(\.colorScheme, .dark)
            }
            .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
            .opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.7), value: configuration.isPressed)
            .contentShape(Circle())
    }
}

// MARK: - Containers

struct CardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(Theme.Spacing.m)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
    }
}

extension View {
    func card() -> some View { modifier(CardModifier()) }
}

/// A rounded label used for small facts ("312 words", "2 min").
struct InfoChip: View {
    let systemImage: String
    let text: String

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
    }
}
