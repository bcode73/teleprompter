import SwiftUI
import TeleprompterCore

/// The photo editor: looks, adjustments and framing, all non-destructive.
/// The picture is a screen-sized working copy rendered exactly as the
/// full-resolution export will be.
struct PhotoEditorView: View {
    @State private var model: PhotoEditorModel

    @Environment(\.dismiss) private var dismiss
    @Environment(LooksStore.self) private var looks
    @Environment(EntitlementStore.self) private var entitlements

    @State private var confirmsDiscard = false
    @State private var showsColourBalance = false
    @State private var lockedFeature: PremiumFeature?

    init(model: PhotoEditorModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                canvas
                toolPanel
                    .frame(maxWidth: 780)
                    .frame(maxWidth: .infinity)
                    .background(Color(uiColor: .secondarySystemBackground))
                toolTabs
            }
            .background(Color.black)
            .toolbar { toolbar }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(model.hasUnsavedChanges)
        .task { await model.load() }
        .onChange(of: looks.library) {
            model.looksChanged()
        }
        .confirmationDialog("Discard your changes?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        }
        .sheet(isPresented: $showsColourBalance) {
            LookAdjustmentsView(
                selection: model.recipe.look,
                onChange: { model.setLook($0) },
                onEditingEnded: { model.endMerging() }
            )
            .presentationDetents([.medium, .large])
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
        .proLockedAlert($lockedFeature)
        .sensoryFeedback(.selection, trigger: model.tool)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") {
                if model.hasUnsavedChanges {
                    confirmsDiscard = true
                } else {
                    dismiss()
                }
            }
        }
        ToolbarItemGroup(placement: .principal) {
            HStack(spacing: Theme.Spacing.l) {
                Button {
                    model.undo()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .disabled(!model.canUndo)
                .accessibilityLabel("Undo")

                Button {
                    model.redo()
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                }
                .disabled(!model.canRedo)
                .accessibilityLabel("Redo")

                Menu {
                    Button(role: .destructive) {
                        model.revertToOriginal()
                    } label: {
                        Label("Revert to Original", systemImage: "arrow.counterclockwise")
                    }
                    .disabled(model.recipe.isUnedited)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("More")
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("Done") {
                model.save()
                dismiss()
            }
            .fontWeight(.semibold)
            .disabled(model.loadState != .ready)
        }
    }

    // MARK: - Picture

    private var canvas: some View {
        GeometryReader { proxy in
            let area = CGSize(width: max(1, proxy.size.width - 32), height: max(1, proxy.size.height - 32))
            let size = Self.fitted(aspect: imageAspect, in: area)
            ZStack {
                switch model.loadState {
                case .loading:
                    ProgressView()
                        .tint(.white)
                case .failed(let message):
                    ContentUnavailableView("Can't Open Photo", systemImage: "exclamationmark.triangle", description: Text(message))
                        .foregroundStyle(.white)
                case .ready:
                    picture(size: size)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .background(Color.black)
        .overlay(alignment: .topTrailing) { compareButton }
        .overlay(alignment: .bottom) {
            if model.tool == .crop, model.loadState == .ready {
                Text(sizeLabel)
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.bottom, 4)
            }
        }
    }

    private var imageAspect: CGFloat {
        if let image = model.displayImage, image.height > 0 {
            return CGFloat(image.width) / CGFloat(image.height)
        }
        let size = model.tool == .crop ? model.canvasSize : model.outputSize
        return CGFloat(size.width / max(1, size.height))
    }

    private var sizeLabel: String {
        let size = model.outputSize
        return "\(Int(size.width)) × \(Int(size.height))"
    }

    @ViewBuilder
    private func picture(size: CGSize) -> some View {
        ZStack {
            if let image = model.displayImage {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size.width, height: size.height)
                    .accessibilityLabel(model.isComparing ? "Original photo" : "Edited photo")
            } else {
                ProgressView()
                    .tint(.white)
            }
            if model.tool == .crop, !model.isComparing {
                CropOverlay(model: model, size: size)
            }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.2, maximumDistance: 20) {
        } onPressingChanged: { pressing in
            // Hold the picture to see the original (not while cropping).
            if model.tool != .crop { model.setComparing(pressing) }
        }
    }

    private var compareButton: some View {
        Button {
            model.setComparing(!model.isComparing)
        } label: {
            Label(model.isComparing ? "Original" : "Compare", systemImage: "square.split.2x1")
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(.ultraThinMaterial, in: Capsule())
                .foregroundStyle(model.isComparing ? Color.yellow : Color.white)
        }
        .buttonStyle(.plain)
        .padding(Theme.Spacing.s)
        .disabled(model.loadState != .ready || model.recipe.isUnedited)
        .accessibilityLabel("Compare with original")
        .accessibilityValue(model.isComparing ? "Showing original" : "Showing edits")
    }

    private static func fitted(aspect: CGFloat, in size: CGSize) -> CGSize {
        guard aspect > 0, size.width > 0, size.height > 0 else { return .zero }
        if size.width / size.height > aspect {
            return CGSize(width: size.height * aspect, height: size.height)
        }
        return CGSize(width: size.width, height: size.width / aspect)
    }

    // MARK: - Tool panels

    @ViewBuilder
    private var toolPanel: some View {
        switch model.tool {
        case .looks:
            LookPickerView(
                selection: model.recipe.look,
                onChange: { model.setLook($0) },
                thumbnailSource: { await model.lookThumbnailSource() },
                colorSpace: GradingContext.photoColorSpace,
                onAdjustmentEditingEnded: { model.endMerging() }
            )
            .disabled(model.loadState != .ready)
        case .adjust:
            adjustPanel
        case .crop:
            cropPanel
        }
    }

    private var adjustPanel: some View {
        let access = model.access
        return VStack(spacing: Theme.Spacing.s) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Spacing.s) {
                    ForEach(PhotoAdjustment.allCases) { adjustment in
                        AdjustmentDial(
                            adjustment: adjustment,
                            value: model.value(of: adjustment),
                            isSelected: model.selectedAdjustment == adjustment,
                            isLocked: !model.isAvailable(adjustment) && access.showsProBadges
                        ) {
                            if model.isAvailable(adjustment) {
                                model.endMerging()
                                model.selectedAdjustment = adjustment
                            } else {
                                lockedFeature = .advancedPhotoEditing
                            }
                        }
                    }
                }
                .padding(.horizontal, Theme.Spacing.m)
            }

            let adjustment = model.selectedAdjustment
            let percent = Int((model.value(of: adjustment) * 100).rounded())
            HStack(spacing: Theme.Spacing.s) {
                Text(adjustment.title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(percent > 0 ? "+\(percent)" : "\(percent)")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(percent == 0 ? Color.secondary : Color.yellow)
            }
            .padding(.horizontal, Theme.Spacing.l)

            Slider(
                value: Binding(
                    get: { model.value(of: adjustment) },
                    set: { model.setValue($0, for: adjustment) }
                ),
                in: -1...1,
                onEditingChanged: { editing in
                    if !editing { model.endMerging() }
                }
            )
            .tint(.yellow)
            .padding(.horizontal, Theme.Spacing.l)
            .accessibilityLabel(adjustment.title)
            .accessibilityValue("\(percent)")

            HStack {
                Button("Reset Adjustments") {
                    model.resetAdjustments()
                }
                .disabled(model.recipe.look.adjustments.isZero)
                Spacer()
                Button {
                    if access.isAvailable(.advancedPhotoEditing) {
                        showsColourBalance = true
                    } else {
                        lockedFeature = .advancedPhotoEditing
                    }
                } label: {
                    Label("Colour Balance", systemImage: "circle.hexagongrid")
                }
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, Theme.Spacing.l)
        }
        .padding(.vertical, Theme.Spacing.m)
        .disabled(model.loadState != .ready)
    }

    private var cropPanel: some View {
        VStack(spacing: Theme.Spacing.m) {
            HStack(spacing: Theme.Spacing.m) {
                Button {
                    model.rotateLeft()
                } label: {
                    Image(systemName: "rotate.left")
                }
                .accessibilityLabel("Rotate left")

                Button {
                    model.flipHorizontally()
                } label: {
                    Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                }
                .accessibilityLabel("Flip horizontally")

                Button {
                    model.flipVertically()
                } label: {
                    Image(systemName: "arrow.up.and.down.righttriangle.up.righttriangle.down")
                }
                .accessibilityLabel("Flip vertically")

                Spacer()

                Menu {
                    Picker("Aspect Ratio", selection: Binding(get: { model.recipe.aspect }, set: { model.setAspect($0) })) {
                        ForEach(CropAspect.allCases, id: \.self) { aspect in
                            Text(aspect.title).tag(aspect)
                        }
                    }
                } label: {
                    Label(model.recipe.aspect.title, systemImage: "aspectratio")
                        .font(.subheadline.weight(.semibold))
                }
                .accessibilityLabel("Aspect ratio")
                .accessibilityValue(model.recipe.aspect.title)

                Button("Reset") {
                    model.resetGeometry()
                }
                .font(.subheadline.weight(.semibold))
                .disabled(!model.recipe.hasGeometryEdits && model.recipe.aspect == .free)
            }
            .font(.title3)
            .buttonStyle(.borderless)
            .padding(.horizontal, Theme.Spacing.l)

            VStack(spacing: Theme.Spacing.xxs) {
                HStack {
                    Label("Straighten", systemImage: "level")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(String(format: "%.1f°", model.straightenDegrees))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(model.straightenDegrees == 0 ? Color.secondary : Color.yellow)
                        .onTapGesture(count: 2) {
                            model.setStraighten(0)
                            model.endMerging()
                        }
                }
                Slider(
                    value: Binding(get: { model.straightenDegrees }, set: { model.setStraighten($0) }),
                    in: PhotoEditRecipe.straightenRange,
                    onEditingChanged: { editing in
                        if !editing { model.endMerging() }
                    }
                )
                .tint(.yellow)
                .accessibilityLabel("Straighten")
                .accessibilityValue(String(format: "%.1f degrees", model.straightenDegrees))
            }
            .padding(.horizontal, Theme.Spacing.l)

            Text("Drag the corners to crop, or inside the frame to move it.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, Theme.Spacing.m)
        .disabled(model.loadState != .ready)
    }

    private var toolTabs: some View {
        HStack(spacing: 0) {
            ForEach(PhotoEditorModel.Tool.allCases) { tool in
                Button {
                    model.selectTool(tool)
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tool.systemImage)
                            .font(.system(size: 20, weight: .semibold))
                        Text(tool.title)
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(model.tool == tool ? Color.yellow : Color.white.opacity(0.75))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.Spacing.s)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(model.tool == tool ? .isSelected : [])
            }
        }
        .background(Color(uiColor: .systemBackground))
    }
}

// MARK: - Components

/// A round button for one adjustment, with a ring showing its value.
private struct AdjustmentDial: View {
    let adjustment: PhotoAdjustment
    let value: Double
    let isSelected: Bool
    let isLocked: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.2), lineWidth: 2)
                    if value != 0 {
                        Circle()
                            .trim(from: 0, to: abs(value))
                            .stroke(Color.yellow, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .scaleEffect(x: value < 0 ? -1 : 1, y: 1)
                            .padding(1)
                    }
                    Image(systemName: isLocked ? "lock.fill" : adjustment.systemImage)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.yellow : Color.white)
                }
                .frame(width: 50, height: 50)
                .background(Circle().fill(isSelected ? Color.white.opacity(0.12) : Color.clear))
                Text(adjustment.title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(isSelected ? Color.yellow : Color.white.opacity(0.8))
                    .lineLimit(1)
            }
            .frame(width: 66)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(adjustment.title)
        .accessibilityValue(isLocked ? "Pro" : "\(Int((value * 100).rounded()))")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The crop frame over the turned and straightened picture: drag a corner
/// to resize (keeping the chosen aspect ratio) or the inside to move it.
private struct CropOverlay: View {
    let model: PhotoEditorModel
    let size: CGSize

    @State private var dragStart: EditRect?
    @State private var isDragging = false

    private var crop: EditRect { model.recipe.crop }

    private var cropRect: CGRect {
        CGRect(
            x: crop.x * size.width,
            y: crop.y * size.height,
            width: crop.width * size.width,
            height: crop.height * size.height
        )
    }

    var body: some View {
        let rect = cropRect
        ZStack {
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                path.addRect(rect)
            }
            .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)

            if isDragging {
                Path { path in
                    for step in 1...2 {
                        let x = rect.minX + rect.width * CGFloat(step) / 3
                        path.move(to: CGPoint(x: x, y: rect.minY))
                        path.addLine(to: CGPoint(x: x, y: rect.maxY))
                        let y = rect.minY + rect.height * CGFloat(step) / 3
                        path.move(to: CGPoint(x: rect.minX, y: y))
                        path.addLine(to: CGPoint(x: rect.maxX, y: y))
                    }
                }
                .stroke(Color.white.opacity(0.5), lineWidth: 0.75)
                .allowsHitTesting(false)
            }

            Rectangle()
                .strokeBorder(Color.white, lineWidth: 1.5)
                .frame(width: rect.width, height: rect.height)
                .contentShape(Rectangle())
                .position(x: rect.midX, y: rect.midY)
                .gesture(moveGesture)
                .accessibilityHidden(true)

            ForEach(CropGeometry.Corner.allCases, id: \.self) { corner in
                CornerHandle(corner: corner)
                    .position(point(of: corner, in: rect))
                    .gesture(resizeGesture(corner))
                    .accessibilityHidden(true)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func point(of corner: CropGeometry.Corner, in rect: CGRect) -> CGPoint {
        switch corner {
        case .topLeft: return CGPoint(x: rect.minX, y: rect.minY)
        case .topRight: return CGPoint(x: rect.maxX, y: rect.minY)
        case .bottomLeft: return CGPoint(x: rect.minX, y: rect.maxY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.maxY)
        }
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                let start = dragStart ?? crop
                dragStart = start
                isDragging = true
                let moved = CropGeometry.moved(
                    start,
                    by: value.translation.width / max(1, size.width),
                    value.translation.height / max(1, size.height)
                )
                model.setCrop(moved)
            }
            .onEnded { _ in finishDrag() }
    }

    private func resizeGesture(_ corner: CropGeometry.Corner) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                let start = dragStart ?? crop
                dragStart = start
                isDragging = true
                let startPoint = point(of: corner, in: CGRect(
                    x: start.x * size.width, y: start.y * size.height,
                    width: start.width * size.width, height: start.height * size.height
                ))
                let target = EditPoint(
                    x: (startPoint.x + value.translation.width) / max(1, size.width),
                    y: (startPoint.y + value.translation.height) / max(1, size.height)
                )
                let resized = CropGeometry.resized(
                    start,
                    corner: corner,
                    to: target,
                    ratio: model.cropRatio,
                    canvas: model.canvasSize
                )
                model.setCrop(resized)
            }
            .onEnded { _ in finishDrag() }
    }

    private func finishDrag() {
        dragStart = nil
        isDragging = false
        model.endMerging()
    }
}

/// An L-shaped corner grip with a generous touch area.
private struct CornerHandle: View {
    let corner: CropGeometry.Corner

    var body: some View {
        let length: CGFloat = 20
        let horizontalSign: CGFloat = (corner == .topLeft || corner == .bottomLeft) ? 1 : -1
        let verticalSign: CGFloat = (corner == .topLeft || corner == .topRight) ? 1 : -1
        Path { path in
            path.move(to: CGPoint(x: 22 + horizontalSign * length, y: 22))
            path.addLine(to: CGPoint(x: 22, y: 22))
            path.addLine(to: CGPoint(x: 22, y: 22 + verticalSign * length))
        }
        .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
}
