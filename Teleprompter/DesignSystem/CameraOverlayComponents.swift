import SwiftUI

// Controls shared by the photo camera and the video studio.

enum CameraLabels {
    /// "1×", "2×", "0.5×", "1.4×".
    static func zoom(_ factor: CGFloat) -> String {
        let rounded = (factor * 10).rounded() / 10
        if abs(rounded - rounded.rounded()) < 0.05 {
            return "\(Int(rounded.rounded()))×"
        }
        return String(format: "%.1f×", rounded)
    }
}

/// A small capsule button over the camera (quality, look, zoom).
struct StudioChipStyle: ButtonStyle {
    var isActive = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.footnote.weight(.semibold))
            .foregroundStyle(isActive ? Color.yellow : Color.white)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(.ultraThinMaterial, in: Capsule())
            .background(Capsule().fill(Color.black.opacity(0.25)))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
            .contentShape(Capsule())
    }
}

/// The before/after line drawn over the preview while comparing.
struct CompareDivider: View {
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Rectangle()
                    .fill(Color.white)
                    .frame(width: 2, height: proxy.size.height)
                    .shadow(color: .black.opacity(0.5), radius: 2)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                HStack {
                    label("Before")
                    Spacer()
                    label("After")
                }
                .padding(.horizontal, Theme.Spacing.m)
                .position(x: proxy.size.width / 2, y: proxy.size.height * 0.55)
            }
        }
        .ignoresSafeArea()
        .accessibilityElement()
        .accessibilityLabel("Comparing: original on the left, look on the right")
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.black.opacity(0.45), in: Capsule())
    }
}

/// A message shown over the camera area.
struct StudioMessageCard: View {
    let systemImage: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: Theme.Spacing.s) {
            Image(systemName: systemImage)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
            Text(title)
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .padding(.top, Theme.Spacing.xxs)
            }
        }
        .foregroundStyle(.white)
        .padding(Theme.Spacing.l)
        .frame(maxWidth: 360)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        .padding(Theme.Spacing.l)
    }
}
