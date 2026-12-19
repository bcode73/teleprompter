import SwiftUI
import TeleprompterCore

/// Fine adjustments on top of the selected preset. Changes apply live, so
/// the preview behind the sheet updates while dragging.
struct LookAdjustmentsView: View {
    let selection: LookSelection
    let onChange: (LookSelection) -> Void

    @Environment(\.dismiss) private var dismiss

    private struct Control: Identifiable {
        let id: String
        let title: String
        let systemImage: String
        let keyPath: WritableKeyPath<LookAdjustments, Double>
    }

    private static let lightControls: [Control] = [
        Control(id: "exposure", title: "Exposure", systemImage: "plusminus.circle", keyPath: \.exposure),
        Control(id: "contrast", title: "Contrast", systemImage: "circle.lefthalf.filled", keyPath: \.contrast),
        Control(id: "highlights", title: "Highlights", systemImage: "sun.max", keyPath: \.highlights),
        Control(id: "shadows", title: "Shadows", systemImage: "moon", keyPath: \.shadows),
    ]

    private static let colorControls: [Control] = [
        Control(id: "saturation", title: "Saturation", systemImage: "drop", keyPath: \.saturation),
        Control(id: "temperature", title: "Warmth", systemImage: "thermometer.medium", keyPath: \.temperature),
        Control(id: "tint", title: "Tint", systemImage: "eyedropper", keyPath: \.tint),
    ]

    private static let textureControls: [Control] = [
        Control(id: "fade", title: "Fade", systemImage: "circle.dotted", keyPath: \.fade),
        Control(id: "vignette", title: "Vignette", systemImage: "circle.circle", keyPath: \.vignette),
        Control(id: "grain", title: "Film Grain", systemImage: "circle.grid.3x3", keyPath: \.grain),
        Control(id: "sharpness", title: "Sharpness", systemImage: "triangle", keyPath: \.sharpness),
    ]

    var body: some View {
        NavigationStack {
            Form {
                section("Light", Self.lightControls)
                section("Colour", Self.colorControls)
                section("Texture", Self.textureControls)
            }
            .navigationTitle("Adjust Look")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") {
                        var reset = selection
                        reset.adjustments = LookAdjustments()
                        onChange(reset)
                    }
                    .disabled(selection.adjustments.isZero)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func section(_ title: String, _ controls: [Control]) -> some View {
        Section(title) {
            ForEach(controls) { control in
                AdjustmentSlider(
                    title: control.title,
                    systemImage: control.systemImage,
                    value: Binding(
                        get: { selection.adjustments[keyPath: control.keyPath] },
                        set: { value in
                            var updated = selection
                            updated.adjustments[keyPath: control.keyPath] = value
                            updated.adjustments = updated.adjustments.clamped()
                            onChange(updated)
                        }
                    )
                )
            }
        }
    }
}

/// A −100…+100 slider centred on zero; double-tap the value to reset it.
struct AdjustmentSlider: View {
    let title: String
    let systemImage: String
    @Binding var value: Double

    private var percent: Int { Int((value * 100).rounded()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Label(title, systemImage: systemImage)
                Spacer()
                Text(percent > 0 ? "+\(percent)" : "\(percent)")
                    .monospacedDigit()
                    .foregroundStyle(percent == 0 ? Color.secondary : Color.accentColor)
                    .onTapGesture(count: 2) { value = 0 }
                    .accessibilityHidden(true)
            }
            Slider(value: $value, in: -1...1)
                .accessibilityLabel(title)
                .accessibilityValue("\(percent)")
        }
    }
}
