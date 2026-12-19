import SwiftUI
import TeleprompterCore

/// SwiftUI wrapper for the teleprompter surface.
struct PrompterView: UIViewRepresentable {
    let controller: PrompterController
    let settings: TeleprompterSettings
    /// Whether the text is drawn over the camera preview (uses the background
    /// opacity setting) or fills the screen on its own.
    let isOverCamera: Bool
    /// Height at the top hidden by the status bar or Dynamic Island, when the
    /// view extends behind it.
    var topInset: CGFloat = 0

    func makeUIView(context: Context) -> PrompterTextView {
        let view = PrompterTextView(frame: .zero)
        view.setTopInset(topInset)
        view.configure(controller: controller)
        view.apply(settings: settings, isOverCamera: isOverCamera)
        view.accessibilityLabel = "Teleprompter text"
        view.accessibilityHint = "Tap to pause or resume scrolling. Drag to move through the script."
        return view
    }

    func updateUIView(_ view: PrompterTextView, context: Context) {
        view.setTopInset(topInset)
        view.apply(settings: settings, isOverCamera: isOverCamera)
    }
}

/// A small, static rendering of the current text style, used on the setup
/// screen so changes can be seen before starting.
struct PrompterStylePreview: View {
    let settings: TeleprompterSettings
    let sampleText: String
    var showsCameraBackdrop = true

    var body: some View {
        GeometryReader { proxy in
            let scale = min(1, proxy.size.width / 390)
            ZStack(alignment: .top) {
                if showsCameraBackdrop {
                    LinearGradient(
                        colors: [Color(white: 0.32), Color(white: 0.12)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    Image(systemName: "person.fill")
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(.white.opacity(0.14))
                        .frame(height: proxy.size.height * 0.75)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
                Color(settings.backgroundColor)
                    .opacity(showsCameraBackdrop ? settings.backgroundOpacity : 1)

                Text(sampleText)
                    .font(.system(size: settings.fontSize * scale, weight: settings.fontWeight.swiftUIWeight, design: settings.fontDesign.swiftUIDesign))
                    .lineSpacing(settings.fontSize * scale * (settings.lineSpacing - 1))
                    .multilineTextAlignment(settings.alignment == .center ? .center : .leading)
                    .foregroundStyle(Color(settings.textColor))
                    .frame(width: proxy.size.width * settings.textWidthFraction, alignment: settings.alignment == .center ? .center : .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.top, proxy.size.height * settings.readingLinePosition - settings.fontSize * scale * 0.6)

                if settings.highlightReadingPosition {
                    Rectangle()
                        .fill(Color(settings.textColor).opacity(0.08))
                        .frame(height: settings.fontSize * scale * settings.lineSpacing * 1.05)
                        .offset(y: proxy.size.height * settings.readingLinePosition - settings.fontSize * scale * settings.lineSpacing * 0.525)
                }
            }
            .scaleEffect(x: settings.mirrorHorizontally ? -1 : 1, y: settings.mirrorVertically ? -1 : 1)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        }
        .accessibilityElement()
        .accessibilityLabel("Preview of the teleprompter text style")
    }
}

extension FontWeightOption {
    var swiftUIWeight: Font.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }
}

extension FontDesignOption {
    var swiftUIDesign: Font.Design {
        switch self {
        case .standard: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        }
    }
}
