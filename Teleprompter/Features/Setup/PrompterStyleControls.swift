import SwiftUI
import TeleprompterCore

/// Form sections for how the teleprompter text looks. Used on the setup
/// screen, in the studio's settings sheet and in Settings, so the same
/// controls appear everywhere.
struct PrompterStyleControls: View {
    @Binding var settings: TeleprompterSettings
    /// Shows options that only apply over the camera (background opacity,
    /// prompter height).
    var showsCameraOptions = true

    var body: some View {
        Section {
            ColorPresetPicker(settings: $settings)
            ColorPicker("Text Color", selection: colorBinding(\.textColor), supportsOpacity: false)
            ColorPicker("Background Color", selection: colorBinding(\.backgroundColor), supportsOpacity: false)
            if showsCameraOptions {
                LabeledSlider(
                    title: "Background Opacity",
                    value: $settings.backgroundOpacity,
                    range: 0...1,
                    step: 0.05,
                    format: { "\(Int(($0 * 100).rounded()))%" }
                )
            }
        } header: {
            Text("Colors")
        } footer: {
            if RGBAColor.contrastRatio(settings.textColor, settings.backgroundColor) < 3 {
                Label("These colors have low contrast and may be hard to read.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            } else if showsCameraOptions {
                Text("Background opacity applies over the camera preview. It never appears in your video.")
            }
        }

        Section("Text") {
            LabeledSlider(
                title: "Size",
                value: $settings.fontSize,
                range: TeleprompterSettings.fontSizeRange,
                step: 1,
                format: { "\(Int($0)) pt" }
            )
            Picker("Font", selection: $settings.fontDesign) {
                ForEach(FontDesignOption.allCases, id: \.self) { design in
                    Text(design.title)
                        .font(.body.weight(.medium))
                        .fontDesign(design.swiftUIDesign)
                        .tag(design)
                }
            }
            Picker("Weight", selection: $settings.fontWeight) {
                ForEach(FontWeightOption.allCases, id: \.self) { weight in
                    Text(weight.title).tag(weight)
                }
            }
            LabeledSlider(
                title: "Line Spacing",
                value: $settings.lineSpacing,
                range: TeleprompterSettings.lineSpacingRange,
                step: 0.05,
                format: { String(format: "%.2f×", $0) }
            )
            Picker("Alignment", selection: $settings.alignment) {
                ForEach(TextAlignmentOption.allCases, id: \.self) { alignment in
                    Text(alignment.title).tag(alignment)
                }
            }
            .pickerStyle(.segmented)
            LabeledSlider(
                title: "Text Width",
                value: $settings.textWidthFraction,
                range: TeleprompterSettings.textWidthRange,
                step: 0.05,
                format: { "\(Int(($0 * 100).rounded()))%" }
            )
        }

        Section {
            Toggle("Highlight Reading Line", isOn: $settings.highlightReadingPosition)
            LabeledSlider(
                title: "Reading Line Position",
                value: $settings.readingLinePosition,
                range: TeleprompterSettings.readingLineRange,
                step: 0.05,
                format: { "\(Int(($0 * 100).rounded()))%" }
            )
            if showsCameraOptions {
                Picker("Prompter Position", selection: $settings.placement) {
                    ForEach(PrompterPlacement.allCases, id: \.self) { placement in
                        Text(placement.title).tag(placement)
                    }
                }
                .pickerStyle(.segmented)
                LabeledSlider(
                    title: "Prompter Height",
                    value: $settings.prompterHeightFraction,
                    range: TeleprompterSettings.prompterHeightRange,
                    step: 0.05,
                    format: { "\(Int(($0 * 100).rounded()))%" }
                )
            }
        } header: {
            Text("Reading Position")
        } footer: {
            Text("With the front camera, keep the prompter at the top, the reading line high and the text narrow so your eyes stay close to the lens.")
        }

        Section {
            Toggle("Mirror Horizontally", isOn: $settings.mirrorHorizontally)
            Toggle("Mirror Vertically", isOn: $settings.mirrorVertically)
        } header: {
            Text("Mirroring")
        } footer: {
            Text("For teleprompter glass that reflects the screen. Recordings are never mirrored.")
        }
    }

    private func colorBinding(_ keyPath: WritableKeyPath<TeleprompterSettings, RGBAColor>) -> Binding<Color> {
        Binding(
            get: { Color(settings[keyPath: keyPath]) },
            set: { settings[keyPath: keyPath] = RGBAColor($0) }
        )
    }
}

/// Quick text/background colour combinations.
private struct ColorPresetPicker: View {
    @Binding var settings: TeleprompterSettings

    private struct Preset: Identifiable {
        let name: String
        let text: RGBAColor
        let background: RGBAColor
        var id: String { name }
    }

    private let presets = [
        Preset(name: "Classic", text: .white, background: .black),
        Preset(name: "Paper", text: .black, background: .white),
        Preset(name: "Warm", text: .warmYellow, background: .black),
        Preset(name: "Mint", text: .mint, background: .navy),
    ]

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            ForEach(presets) { preset in
                let isSelected = settings.textColor == preset.text && settings.backgroundColor == preset.background
                Button {
                    settings.textColor = preset.text
                    settings.backgroundColor = preset.background
                } label: {
                    VStack(spacing: 6) {
                        Text("Aa")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Color(preset.text))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color(preset.background), in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: isSelected ? 2.5 : 1)
                            }
                        Text(preset.name)
                            .font(.caption)
                            .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(preset.name) colors")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.vertical, Theme.Spacing.xxs)
    }
}

/// A slider with its title and current value.
struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            HStack {
                Text(title)
                Spacer()
                Text(format(value))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: $value, in: range, step: step)
                .accessibilityLabel(title)
                .accessibilityValue(format(value))
        }
    }
}
