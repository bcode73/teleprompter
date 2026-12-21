import SwiftUI
import TeleprompterCore

/// Fine adjustments on top of the selected preset. Changes apply live, so
/// the preview behind the sheet updates while dragging.
struct LookAdjustmentsView: View {
    let selection: LookSelection
    let onChange: (LookSelection) -> Void
    /// Called when a slider is released (editors group undo steps with it).
    var onEditingEnded: (() -> Void)?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                LookAdjustmentControls(adjustments: adjustmentsBinding, onEditingEnded: onEditingEnded)
            }
            .navigationTitle("Adjust Look")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") {
                        var reset = selection
                        reset.adjustments = LookAdjustments()
                        onChange(reset)
                        onEditingEnded?()
                    }
                    .disabled(selection.adjustments.isZero)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var adjustmentsBinding: Binding<LookAdjustments> {
        Binding(
            get: { selection.adjustments },
            set: { value in
                var updated = selection
                updated.adjustments = value.clamped()
                onChange(updated)
            }
        )
    }
}

/// The adjustment sliders as form sections: light, colour, colour balance
/// and finish. Shared by the look sheet and the photo editor.
struct LookAdjustmentControls: View {
    @Binding var adjustments: LookAdjustments
    var onEditingEnded: (() -> Void)?

    static let lightControls: [(String, String, WritableKeyPath<LookAdjustments, Double>)] = [
        ("Exposure", "plusminus.circle", \.exposure),
        ("Brightness", "sun.min", \.brightness),
        ("Contrast", "circle.lefthalf.filled", \.contrast),
        ("Highlights", "sun.max", \.highlights),
        ("Shadows", "moon", \.shadows),
        ("Gamma", "chart.line.uptrend.xyaxis", \.gamma),
    ]

    static let colorControls: [(String, String, WritableKeyPath<LookAdjustments, Double>)] = [
        ("Saturation", "drop", \.saturation),
        ("Vibrance", "drop.halffull", \.vibrance),
        ("Warmth", "thermometer.medium", \.temperature),
        ("Tint", "eyedropper", \.tint),
    ]

    static let finishControls: [(String, String, WritableKeyPath<LookAdjustments, Double>)] = [
        ("Fade", "circle.dotted", \.fade),
        ("Vignette", "circle.circle", \.vignette),
        ("Film Grain", "circle.grid.3x3", \.grain),
        ("Sharpness", "triangle", \.sharpness),
    ]

    var body: some View {
        sliders("Light", Self.lightControls)
        sliders("Colour", Self.colorControls)
        Section {
            ColorWheelControl(title: "Shadows", wheel: $adjustments.shadowWheel, onEditingEnded: onEditingEnded)
            ColorWheelControl(title: "Midtones", wheel: $adjustments.midtoneWheel, onEditingEnded: onEditingEnded)
            ColorWheelControl(title: "Highlights", wheel: $adjustments.highlightWheel, onEditingEnded: onEditingEnded)
        } header: {
            Text("Colour Balance")
        } footer: {
            Text("Tints the dark, middle and bright tones separately, as in split toning.")
        }
        sliders("Finish", Self.finishControls)
    }

    private func sliders(_ title: String, _ controls: [(String, String, WritableKeyPath<LookAdjustments, Double>)]) -> some View {
        Section(title) {
            ForEach(controls, id: \.0) { control in
                AdjustmentSlider(
                    title: control.0,
                    systemImage: control.1,
                    value: Binding(
                        get: { adjustments[keyPath: control.2] },
                        set: { adjustments[keyPath: control.2] = $0 }
                    ),
                    onEditingEnded: onEditingEnded
                )
            }
        }
    }
}

/// One tonal range's colour balance: a hue and an amount, with a swatch of
/// the resulting tint.
struct ColorWheelControl: View {
    let title: String
    @Binding var wheel: ColorWheel
    var onEditingEnded: (() -> Void)?

    /// The hue is remembered while the amount is zero, so dragging the
    /// amount back up keeps the chosen colour.
    @State private var hue: Double = 30

    private var amountPercent: Int { Int((wheel.amount * 100).rounded()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Circle()
                    .fill(Self.swatch(for: ColorWheel(hueDegrees: currentHue, amount: max(wheel.amount, 0.35))))
                    .frame(width: 18, height: 18)
                    .overlay(Circle().strokeBorder(.white.opacity(0.4), lineWidth: 1))
                Text(title)
                Spacer()
                Text(amountPercent == 0 ? "Off" : "\(amountPercent)")
                    .monospacedDigit()
                    .foregroundStyle(amountPercent == 0 ? Color.secondary : Color.accentColor)
                    .onTapGesture(count: 2) {
                        wheel = .zero
                        onEditingEnded?()
                    }
                    .accessibilityHidden(true)
            }
            HStack(spacing: 10) {
                Text("Hue").font(.caption).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                VStack(spacing: 0) {
                    Slider(value: Binding(
                        get: { currentHue },
                        set: { newHue in
                            hue = newHue
                            wheel = ColorWheel(hueDegrees: newHue, amount: wheel.amount)
                        }
                    ), in: 0...359, onEditingChanged: { editing in if !editing { onEditingEnded?() } })
                    .accessibilityLabel("\(title) hue")
                    .accessibilityValue("\(Int(currentHue)) degrees")
                    LinearGradient(colors: Self.hueStops, startPoint: .leading, endPoint: .trailing)
                        .frame(height: 4)
                        .clipShape(Capsule())
                        .accessibilityHidden(true)
                }
            }
            HStack(spacing: 10) {
                Text("Amount").font(.caption).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                Slider(value: Binding(
                    get: { wheel.amount },
                    set: { wheel = ColorWheel(hueDegrees: currentHue, amount: $0) }
                ), in: 0...1, onEditingChanged: { editing in if !editing { onEditingEnded?() } })
                .accessibilityLabel("\(title) amount")
                .accessibilityValue("\(amountPercent) percent")
            }
        }
        .onAppear {
            if wheel.amount > 0 { hue = wheel.hueDegrees }
        }
    }

    private var currentHue: Double {
        wheel.amount > 0.001 ? wheel.hueDegrees : hue
    }

    /// The colour a mid-grey takes with this tint, exaggerated for display.
    static func swatch(for wheel: ColorWheel) -> Color {
        let offset = wheel.offset * 3
        return Color(
            red: min(1, max(0, 0.5 + offset.r)),
            green: min(1, max(0, 0.5 + offset.g)),
            blue: min(1, max(0, 0.5 + offset.b))
        )
    }

    static let hueStops: [Color] = stride(from: 0.0, through: 360, by: 30).map {
        swatch(for: ColorWheel(hueDegrees: $0, amount: 1))
    }
}

/// A −100…+100 slider centred on zero; double-tap the value to reset it.
struct AdjustmentSlider: View {
    let title: String
    let systemImage: String
    @Binding var value: Double
    var onEditingEnded: (() -> Void)?

    private var percent: Int { Int((value * 100).rounded()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Label(title, systemImage: systemImage)
                Spacer()
                Text(percent > 0 ? "+\(percent)" : "\(percent)")
                    .monospacedDigit()
                    .foregroundStyle(percent == 0 ? Color.secondary : Color.accentColor)
                    .onTapGesture(count: 2) {
                        value = 0
                        onEditingEnded?()
                    }
                    .accessibilityHidden(true)
            }
            Slider(value: $value, in: -1...1, onEditingChanged: { editing in
                if !editing { onEditingEnded?() }
            })
            .accessibilityLabel(title)
            .accessibilityValue("\(percent)")
        }
    }
}
