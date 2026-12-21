import AVFoundation
import SwiftUI
import TeleprompterCore

/// The full-screen photo camera.
///
/// The preview shows the whole 4:3 sensor frame with the live look; the
/// frame shape, grid, level and focus point are drawn over it and are never
/// part of the photo. Settings sit along the top, zoom, exposure and looks
/// above the shutter. In landscape the bars move to the sides.
struct PhotoCameraView: View {
    @State private var model: PhotoCameraModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(LooksStore.self) private var looks
    @Environment(PhotoLibrary.self) private var library

    @State private var showsLooks = false
    @State private var showsExposure = false
    @State private var lockedFeature: PremiumFeature?
    @State private var flashOpacity: Double = 0
    @State private var viewedPhoto: PhotoItem?
    @State private var isClosing = false

    init(model: PhotoCameraModel) {
        _model = State(initialValue: model)
    }

    private var settings: PhotoSettings { model.settings }
    private var isRunning: Bool { model.cameraState == .running }

    var body: some View {
        GeometryReader { proxy in
            let isLandscape = proxy.size.width > proxy.size.height
            let layout = isLandscape ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                topBar(isLandscape: isLandscape)
                previewArea(isLandscape: isLandscape)
                bottomControls(isLandscape: isLandscape)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .task { await model.start() }
        .onDisappear {
            Task { await model.shutdown() }
        }
        .onChange(of: scenePhase) { _, phase in
            model.scenePhaseChanged(to: phase)
        }
        .onChange(of: looks.library) {
            model.refreshLook()
        }
        .onChange(of: library.items) {
            Task { await model.libraryChanged() }
        }
        .onChange(of: model.shutterCount) {
            withAnimation(.linear(duration: 0.04)) {
                flashOpacity = 0.85
            } completion: {
                withAnimation(.easeOut(duration: 0.3)) { flashOpacity = 0 }
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: model.shutterCount)
        .sensoryFeedback(.impact(weight: .light), trigger: model.countdown)
        .sensoryFeedback(.selection, trigger: model.nearestZoomPreset)
        .sensoryFeedback(.selection, trigger: model.level?.isLevel == true) { _, isLevel in isLevel }
        .fullScreenCover(item: $viewedPhoto) { item in
            NavigationStack {
                PhotoDetailView(itemID: item.id, showsDoneButton: true)
            }
        }
        .proLockedAlert($lockedFeature)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: showsLooks)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: showsExposure)
        .animation(.easeInOut(duration: 0.25), value: model.notice)
    }

    // MARK: - Top bar

    private func topBar(isLandscape: Bool) -> some View {
        let layout = isLandscape
            ? AnyLayout(VStackLayout(spacing: Theme.Spacing.s))
            : AnyLayout(HStackLayout(spacing: Theme.Spacing.s))
        return layout {
            Button {
                close()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(GlassCircleButtonStyle(diameter: 40))
            .disabled(isClosing)
            .accessibilityLabel("Close")

            Spacer(minLength: Theme.Spacing.xs)

            flashMenu
            timerMenu
            aspectMenu
            formatMenu
            optionsMenu
        }
        .padding(.horizontal, isLandscape ? Theme.Spacing.s : Theme.Spacing.m)
        .padding(.vertical, isLandscape ? Theme.Spacing.m : Theme.Spacing.xs)
    }

    @ViewBuilder
    private var flashMenu: some View {
        if model.availableFlashModes.count > 1 {
            Menu {
                Picker("Flash", selection: Binding(get: { model.effectiveFlash }, set: { model.setFlash($0) })) {
                    ForEach(model.availableFlashModes, id: \.self) { mode in
                        Label(mode.title, systemImage: Self.flashIcon(mode)).tag(mode)
                    }
                }
            } label: {
                Image(systemName: Self.flashIcon(model.effectiveFlash))
            }
            .menuStyle(.button)
            .buttonStyle(GlassCircleButtonStyle(diameter: 40, isActive: model.effectiveFlash == .on))
            .disabled(!isRunning)
            .accessibilityLabel("Flash")
            .accessibilityValue(model.effectiveFlash.title)
        }
    }

    private static func flashIcon(_ mode: FlashOption) -> String {
        switch mode {
        case .off: return "bolt.slash.fill"
        case .auto: return "bolt.badge.automatic.fill"
        case .on: return "bolt.fill"
        }
    }

    private var timerMenu: some View {
        Menu {
            Picker("Self-Timer", selection: Binding(get: { settings.timer }, set: { model.setTimer($0) })) {
                ForEach(PhotoTimerOption.allCases, id: \.self) { option in
                    Text(option == .off ? "Off" : "\(option.seconds) seconds").tag(option)
                }
            }
        } label: {
            if settings.timer == .off {
                Image(systemName: "timer")
            } else {
                Text(settings.timer.title)
                    .font(.system(size: 14, weight: .bold))
                    .monospacedDigit()
            }
        }
        .menuStyle(.button)
        .buttonStyle(GlassCircleButtonStyle(diameter: 40, isActive: settings.timer != .off))
        .disabled(model.countdown != nil)
        .accessibilityLabel("Self-timer")
        .accessibilityValue(settings.timer == .off ? "Off" : "\(settings.timer.seconds) seconds")
    }

    private var aspectMenu: some View {
        Menu {
            Picker("Frame", selection: Binding(get: { settings.aspect }, set: { model.setAspect($0) })) {
                ForEach(CameraAspect.allCases, id: \.self) { aspect in
                    Text(aspect.title).tag(aspect)
                }
            }
            Text("The full picture is kept, so you can change the frame later.")
        } label: {
            Text(settings.aspect.title)
                .monospacedDigit()
        }
        .menuStyle(.button)
        .buttonStyle(StudioChipStyle(isActive: settings.aspect != .standard))
        .accessibilityLabel("Frame shape")
        .accessibilityValue(settings.aspect.title)
    }

    private var formatMenu: some View {
        let access = model.access
        return Menu {
            Section("Format") {
                ForEach(model.offeredFormats, id: \.self) { format in
                    Button {
                        Task { lockedFeature = await model.setFormat(format) }
                    } label: {
                        if format == settings.format {
                            Label(format.title, systemImage: "checkmark")
                        } else if format.isRAW, !access.isAvailable(.rawCapture), access.showsProBadges {
                            Label(format.title + " (Pro)", systemImage: "lock.fill")
                        } else {
                            Text(format.title)
                        }
                    }
                    .disabled(model.isReconfiguring)
                }
            }
            Text(formatFootnote)
        } label: {
            Text(model.effectiveFormat.title)
        }
        .menuStyle(.button)
        .buttonStyle(StudioChipStyle(isActive: model.effectiveFormat.isRAW))
        .disabled(!isRunning || model.countdown != nil)
        .accessibilityLabel("Photo format")
        .accessibilityValue(model.effectiveFormat.title)
    }

    private var formatFootnote: String {
        let megapixels = model.capabilities.megapixels
        let size = megapixels > 0 ? "Up to \(megapixels) MP with this camera. " : ""
        return size + "RAW keeps the most detail for editing; RAW files are much larger. RAW uses the main lens only."
    }

    private var optionsMenu: some View {
        Menu {
            Toggle(isOn: Binding(get: { settings.showsGrid }, set: { model.setShowsGrid($0) })) {
                Label("Grid", systemImage: "grid")
            }
            Toggle(isOn: Binding(get: { settings.showsLevel }, set: { model.setShowsLevel($0) })) {
                Label("Level", systemImage: "level")
            }
            Picker(selection: Binding(get: { settings.whiteBalance }, set: { model.setWhiteBalance($0) })) {
                ForEach(WhiteBalanceOption.allCases, id: \.self) { option in
                    Text(option.title).tag(option)
                }
            } label: {
                Label("White Balance", systemImage: "thermometer.sun")
                Text(settings.whiteBalance.title)
            }
            .pickerStyle(.menu)
            .disabled(!model.capabilities.supportsCustomWhiteBalance)
            Toggle(isOn: Binding(get: { settings.saveToPhotosAutomatically }, set: { model.setSavesToPhotos($0) })) {
                Label("Also Save to Photos", systemImage: "photo.on.rectangle")
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
        }
        .menuStyle(.button)
        .buttonStyle(GlassCircleButtonStyle(diameter: 40, isActive: settings.whiteBalance != .auto))
        .accessibilityLabel("Camera options")
    }

    // MARK: - Preview

    private func previewArea(isLandscape: Bool) -> some View {
        GeometryReader { proxy in
            let size = Self.fitted(aspect: isLandscape ? 4.0 / 3.0 : 3.0 / 4.0, in: proxy.size)
            previewStack(size: size)
                .frame(width: size.width, height: size.height)
                .clipped()
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .overlay(alignment: .bottom) {
            panels
                .padding(.bottom, Theme.Spacing.xs)
        }
        .overlay { countdownOverlay }
    }

    private static func fitted(aspect: CGFloat, in size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return .zero }
        if size.width / size.height > aspect {
            return CGSize(width: (size.height * aspect).rounded(), height: size.height)
        }
        return CGSize(width: size.width, height: (size.width / aspect).rounded())
    }

    private func previewStack(size: CGSize) -> some View {
        ZStack {
            GradedPreviewView(renderer: model.camera.preview) { layer in
                model.previewLayerReady(layer)
            }
            .gesture(
                SpatialTapGesture()
                    .onEnded { value in
                        model.focus(atViewPoint: value.location, viewSize: size)
                    }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in model.pinchChanged(by: value.magnification) }
                    .onEnded { _ in model.pinchEnded() }
            )
            .accessibilityHint(model.canFocus ? "Tap to focus. Pinch to zoom." : "")

            FrameGuides(aspect: settings.aspect, showsGrid: settings.showsGrid)
                .allowsHitTesting(false)

            if model.isComparing {
                CompareDivider()
                    .allowsHitTesting(false)
            }

            if let mark = model.focusMark {
                FocusSquare()
                    .position(mark.location)
                    .id(mark.id)
                    .allowsHitTesting(false)
            }

            if settings.showsLevel {
                LevelIndicator(model: model)
                    .allowsHitTesting(false)
            }

            cameraStateOverlay

            Color.black
                .opacity(flashOpacity)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var cameraStateOverlay: some View {
        switch model.cameraState {
        case .notStarted, .running:
            EmptyView()
        case .starting:
            ProgressView()
                .tint(.white)
                .controlSize(.large)
                .accessibilityLabel("Starting camera")
        case .permissionDenied:
            StudioMessageCard(
                systemImage: "camera.fill",
                title: "Camera access is off",
                message: "Allow camera access in Settings to take photos.",
                actionTitle: "Open Settings"
            ) {
                if let url = PermissionCenter.settingsURL { UIApplication.shared.open(url) }
            }
        case .interrupted(let message):
            StudioMessageCard(systemImage: "pause.circle.fill", title: "Camera paused", message: message)
        case .failed(let message):
            StudioMessageCard(
                systemImage: "exclamationmark.triangle.fill",
                title: "Camera unavailable",
                message: message,
                actionTitle: "Try Again"
            ) {
                Task { await model.retryCamera() }
            }
        }
    }

    @ViewBuilder
    private var countdownOverlay: some View {
        if let remaining = model.countdown {
            VStack(spacing: Theme.Spacing.s) {
                Text("\(remaining)")
                    .font(.system(size: 120, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy, value: remaining)
                Text("Tap to cancel")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.8))
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.4), radius: 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { model.cancelCountdown() }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Photo in \(remaining)")
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityAction { model.cancelCountdown() }
        }
    }

    // MARK: - Panels over the preview

    private var panels: some View {
        VStack(spacing: Theme.Spacing.s) {
            noticeBanner
            if showsLooks {
                LookPickerView(
                    selection: model.look,
                    onChange: { model.setLook($0) },
                    thumbnailSource: { await model.previewSnapshot() },
                    isComparing: model.isComparing,
                    onCompareChange: { model.setComparing($0) },
                    onDone: {
                        model.setComparing(false)
                        showsLooks = false
                    },
                    colorSpace: GradingContext.photoColorSpace
                )
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                .padding(.horizontal, Theme.Spacing.s)
                .frame(maxWidth: 780)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if showsExposure, model.canAdjustExposure {
                exposureStrip
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    @ViewBuilder
    private var noticeBanner: some View {
        if let notice = model.notice {
            HStack(spacing: Theme.Spacing.s) {
                Image(systemName: Self.noticeIcon(notice.kind))
                    .foregroundStyle(Self.noticeTint(notice.kind))
                Text(notice.message)
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, Theme.Spacing.s)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            .padding(.horizontal, Theme.Spacing.m)
            .frame(maxWidth: 560)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .onTapGesture { model.dismissNotice() }
            .accessibilityElement(children: .combine)
            .accessibilityHint("Tap to dismiss")
        }
    }

    private static func noticeIcon(_ kind: PhotoCameraModel.Notice.Kind) -> String {
        switch kind {
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    private static func noticeTint(_ kind: PhotoCameraModel.Notice.Kind) -> Color {
        switch kind {
        case .info: return .blue
        case .warning: return .orange
        case .error: return .red
        }
    }

    private var exposureStrip: some View {
        let range = model.capabilities.exposureBiasRange
        return HStack(spacing: Theme.Spacing.s) {
            Image(systemName: "sun.min")
                .accessibilityHidden(true)
            Slider(
                value: Binding(
                    get: { Double(model.exposureBias) },
                    set: { model.setExposureBias(Float(($0 * 10).rounded() / 10)) }
                ),
                in: Double(range.lowerBound)...Double(range.upperBound)
            )
            .tint(.yellow)
            .accessibilityLabel("Exposure")
            .accessibilityValue(Self.exposureLabel(model.exposureBias))
            Image(systemName: "sun.max.fill")
                .accessibilityHidden(true)
            Text(Self.exposureLabel(model.exposureBias))
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .frame(width: 40)
            Button("Reset") {
                model.setExposureBias(0)
            }
            .font(.footnote.weight(.semibold))
            .disabled(model.exposureBias == 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.xs)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.horizontal, Theme.Spacing.m)
        .frame(maxWidth: 520)
    }

    private static func exposureLabel(_ bias: Float) -> String {
        let value = (bias * 10).rounded() / 10
        if value == 0 { return "±0" }
        return String(format: "%+.1f", value)
    }

    // MARK: - Bottom controls

    private func bottomControls(isLandscape: Bool) -> some View {
        let column = isLandscape
            ? AnyLayout(HStackLayout(spacing: Theme.Spacing.s))
            : AnyLayout(VStackLayout(spacing: Theme.Spacing.m))
        return column {
            if isLandscape {
                // Chips and zoom beside the shutter column.
                VStack(spacing: Theme.Spacing.s) {
                    zoomButtons(isLandscape: true)
                    chipButtons(isLandscape: true)
                }
                shutterRow(isLandscape: true)
            } else {
                zoomButtons(isLandscape: false)
                chipButtons(isLandscape: false)
                shutterRow(isLandscape: false)
            }
        }
        .padding(.horizontal, isLandscape ? Theme.Spacing.s : Theme.Spacing.l)
        .padding(.vertical, isLandscape ? Theme.Spacing.m : Theme.Spacing.s)
    }

    @ViewBuilder
    private func zoomButtons(isLandscape: Bool) -> some View {
        if model.canZoom {
            let layout = isLandscape
                ? AnyLayout(VStackLayout(spacing: Theme.Spacing.xxs))
                : AnyLayout(HStackLayout(spacing: Theme.Spacing.xxs))
            layout {
                ForEach(model.capabilities.zoomPresets, id: \.self) { preset in
                    let isNearest = model.nearestZoomPreset == preset
                    Button {
                        model.setZoom(preset, animated: true)
                    } label: {
                        Text(isNearest ? CameraLabels.zoom(model.zoom) : Self.shortZoom(preset))
                            .font(.system(size: isNearest ? 13 : 11, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(isNearest ? Color.yellow : Color.white)
                            .frame(width: 38, height: 38)
                            .background(Circle().fill(Color.black.opacity(isNearest ? 0.55 : 0.35)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Zoom \(CameraLabels.zoom(preset))")
                    .accessibilityAddTraits(isNearest ? .isSelected : [])
                }
            }
            .padding(Theme.Spacing.xxs)
            .background(Capsule().fill(Color.white.opacity(0.08)))
            .disabled(!isRunning)
        }
    }

    private static func shortZoom(_ value: CGFloat) -> String {
        let label = CameraLabels.zoom(value)
        return label.hasPrefix("0.") ? String(label.dropFirst().dropLast()) : String(label.dropLast())
    }

    private func chipButtons(isLandscape: Bool) -> some View {
        let layout = isLandscape
            ? AnyLayout(VStackLayout(spacing: Theme.Spacing.xs))
            : AnyLayout(HStackLayout(spacing: Theme.Spacing.xs))
        return layout {
            Button {
                showsLooks = false
                showsExposure.toggle()
            } label: {
                Label(Self.exposureLabel(model.exposureBias), systemImage: "plusminus.circle")
                    .monospacedDigit()
            }
            .buttonStyle(StudioChipStyle(isActive: showsExposure || model.exposureBias != 0))
            .disabled(!model.canAdjustExposure)
            .accessibilityLabel("Exposure")
            .accessibilityValue(Self.exposureLabel(model.exposureBias))

            Button {
                showsExposure = false
                showsLooks.toggle()
            } label: {
                Label(model.hasActiveLook ? model.lookTitle : "Looks", systemImage: "camera.filters")
                    .lineLimit(1)
            }
            .buttonStyle(StudioChipStyle(isActive: model.hasActiveLook))
            .accessibilityLabel("Looks")
            .accessibilityValue(model.lookTitle)
        }
    }

    private func shutterRow(isLandscape: Bool) -> some View {
        let layout = isLandscape
            ? AnyLayout(VStackLayout(spacing: Theme.Spacing.l))
            : AnyLayout(HStackLayout(spacing: Theme.Spacing.l))
        return layout {
            if isLandscape { switchButton } else { thumbnailButton }
            Spacer(minLength: 0)
            ShutterButton(
                isCountingDown: model.countdown != nil,
                isBusy: model.capturesInFlight >= 2
            ) {
                model.shutterPressed()
            }
            .disabled(!model.canCapture && model.countdown == nil)
            Spacer(minLength: 0)
            if isLandscape { thumbnailButton } else { switchButton }
        }
        .frame(maxWidth: isLandscape ? nil : 520, maxHeight: isLandscape ? 360 : nil)
    }

    private var thumbnailButton: some View {
        Button {
            viewedPhoto = model.lastPhoto
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.12))
                if let thumbnail = model.lastThumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.3), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(model.lastPhoto == nil)
        .accessibilityLabel("Last photo")
        .accessibilityHint("Opens the photo to view, edit or share it")
    }

    private var switchButton: some View {
        Button {
            Task { await model.switchCamera() }
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath")
        }
        .buttonStyle(GlassCircleButtonStyle(diameter: 52))
        .disabled(!model.canChangeCamera)
        .accessibilityLabel("Switch camera")
        .accessibilityValue(settings.camera == .front ? "Front camera" : "Back camera")
    }

    private func close() {
        guard !isClosing else { return }
        isClosing = true
        Task {
            await model.shutdown()
            dismiss()
        }
    }
}

// MARK: - Components

/// The shutter: a white ring around a disc. Shows a stop square while the
/// self-timer runs.
private struct ShutterButton: View {
    let isCountingDown: Bool
    let isBusy: Bool
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(Color.white, lineWidth: 4)
                    .frame(width: 76, height: 76)
                if isCountingDown {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Theme.recordRed)
                        .frame(width: 28, height: 28)
                } else {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 62, height: 62)
                }
                if isBusy && !isCountingDown {
                    ProgressView()
                        .tint(.black)
                }
            }
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Circle())
        }
        .buttonStyle(ShutterPressStyle())
        .accessibilityLabel(isCountingDown ? "Cancel self-timer" : "Take photo")
    }
}

private struct ShutterPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// The yellow square where the camera is focusing.
private struct FocusSquare: View {
    @State private var appeared = false

    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .strokeBorder(Color.yellow, lineWidth: 1.5)
            .frame(width: 76, height: 76)
            .scaleEffect(appeared ? 1 : 1.35)
            .opacity(appeared ? 1 : 0)
            .onAppear {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { appeared = true }
            }
            .accessibilityHidden(true)
    }
}

/// Darkens what falls outside the chosen frame shape and draws the
/// rule-of-thirds grid inside it.
struct FrameGuides: View {
    let aspect: CameraAspect
    let showsGrid: Bool

    var body: some View {
        GeometryReader { proxy in
            let frame = CGRect(origin: .zero, size: proxy.size)
            let crop = Self.cropRect(for: aspect, in: frame)
            ZStack {
                if aspect.cropsSensor {
                    Path { path in
                        path.addRect(frame)
                        path.addRect(crop)
                    }
                    .fill(Color.black.opacity(0.6), style: FillStyle(eoFill: true))
                    Rectangle()
                        .strokeBorder(Color.white.opacity(0.5), lineWidth: 0.75)
                        .frame(width: crop.width, height: crop.height)
                        .position(x: crop.midX, y: crop.midY)
                }
                if showsGrid {
                    Path { path in
                        for step in 1...2 {
                            let x = crop.minX + crop.width * CGFloat(step) / 3
                            path.move(to: CGPoint(x: x, y: crop.minY))
                            path.addLine(to: CGPoint(x: x, y: crop.maxY))
                            let y = crop.minY + crop.height * CGFloat(step) / 3
                            path.move(to: CGPoint(x: crop.minX, y: y))
                            path.addLine(to: CGPoint(x: crop.maxX, y: y))
                        }
                    }
                    .stroke(Color.white.opacity(0.35), lineWidth: 0.75)
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// The part of the 4:3 frame a photo keeps: the shape's long side lies
    /// along the frame's long side, centred (as the photo's crop is made).
    static func cropRect(for aspect: CameraAspect, in frame: CGRect) -> CGRect {
        let landscape = aspect.cropAspect(portrait: false).ratio(original: EditSize(width: 4, height: 3)) ?? 4.0 / 3.0
        let ratio = CGFloat(max(landscape, 1 / landscape))
        let long = max(frame.width, frame.height)
        let short = min(frame.width, frame.height)
        var cropLong = long
        var cropShort = long / ratio
        if cropShort > short {
            cropShort = short
            cropLong = short * ratio
        }
        let size = frame.width >= frame.height
            ? CGSize(width: cropLong, height: cropShort)
            : CGSize(width: cropShort, height: cropLong)
        return CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
    }
}

/// A horizon line that turns yellow when the camera is level. Shown only
/// when within 20° of level, like a spirit level.
private struct LevelIndicator: View {
    let model: PhotoCameraModel

    var body: some View {
        if let level = model.level, abs(level.tilt) <= 20 {
            let colour = level.isLevel ? Color.yellow : Color.white
            ZStack {
                HStack(spacing: 76) {
                    Capsule().frame(width: 24, height: 1.5)
                    Capsule().frame(width: 24, height: 1.5)
                }
                .foregroundStyle(colour.opacity(0.9))
                .rotationEffect(.degrees(level.referenceAngle))
                Capsule()
                    .fill(colour)
                    .frame(width: level.isLevel ? 124 : 66, height: 1.5)
                    .rotationEffect(.degrees(level.horizonAngle))
            }
            .shadow(color: .black.opacity(0.5), radius: 1)
            .animation(.easeOut(duration: 0.12), value: level)
            .accessibilityHidden(true)
        }
    }
}
