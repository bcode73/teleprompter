import AVFoundation
import Observation
import QuartzCore
import SwiftUI
import UIKit
import TeleprompterCore

/// Drives the video editor: playback with a live graded preview, trimming,
/// looks and adjustments, and exporting the result.
///
/// The preview pulls decoded frames from the player
/// (`AVPlayerItemVideoOutput`) and draws them with the same renderer and
/// grade as the export, so what plays is what gets saved. The original file
/// is never changed unless the user confirms "Replace Original".
@MainActor
@Observable
final class VideoEditorModel {

    enum ExportState: Equatable {
        case idle
        case exporting(progress: Double)
        case finished(RecordingItem, replacedOriginal: Bool)
        case failed(String)

        var isExporting: Bool {
            if case .exporting = self { return true }
            return false
        }
    }

    let item: RecordingItem
    let player = AVPlayer()
    let renderer = GradedPreviewRenderer()

    private(set) var isLoaded = false
    private(set) var loadError: String?
    private(set) var duration: TimeInterval = 0
    private(set) var trim = TrimRange(assetDuration: 0)
    private(set) var currentTime: TimeInterval = 0
    private(set) var isPlaying = false
    private(set) var look = LookSelection.original
    private(set) var isComparing = false
    private(set) var exportState: ExportState = .idle
    private(set) var timelineFrames: [UIImage] = []
    private(set) var isSavingToPhotos = false
    private(set) var photosMessage: String?

    var access: FeatureAccess { entitlements.access }
    var lookTitle: String { looks.title(for: look) }
    var resolvedLook: ResolvedLook? { looks.resolve(access.sanitized(look)) }
    var hasChanges: Bool { !trim.isFullLength || resolvedLook != nil }

    @ObservationIgnored private let library: RecordingLibrary
    @ObservationIgnored private let looks: LooksStore
    @ObservationIgnored private let entitlements: EntitlementStore
    @ObservationIgnored private let preferences: PreferencesStore
    @ObservationIgnored private let grader = GradeRenderer()
    @ObservationIgnored private let renderQueue = DispatchQueue(label: "Teleprompter.editor.render", qos: .userInitiated)
    @ObservationIgnored private var asset: AVURLAsset?
    @ObservationIgnored private var videoOutput: AVPlayerItemVideoOutput?
    @ObservationIgnored private var displayLink: CADisplayLink?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var lastFrame: CVPixelBuffer?
    @ObservationIgnored private var lastFrameTime: CMTime = .zero
    @ObservationIgnored private var needsRedraw = false
    @ObservationIgnored private var frameRate: Double = 30
    @ObservationIgnored private var pendingSeek: CMTime?
    @ObservationIgnored private var isSeeking = false
    @ObservationIgnored private var exporter: VideoExporter?
    @ObservationIgnored private var exportTask: Task<Void, Never>?

    init(
        item: RecordingItem,
        library: RecordingLibrary,
        looks: LooksStore,
        entitlements: EntitlementStore,
        preferences: PreferencesStore
    ) {
        self.item = item
        self.library = library
        self.looks = looks
        self.entitlements = entitlements
        self.preferences = preferences
        renderer.setContentMode(.fit)
    }

    // MARK: - Lifecycle

    func load() async {
        guard !isLoaded, loadError == nil else { return }
        let url = library.url(for: item)
        guard FileManager.default.fileExists(atPath: url.path) else {
            loadError = "The video file is missing. It may have been removed in the Files app."
            return
        }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        self.asset = asset
        do {
            let assetDuration = try await asset.load(.duration).seconds
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                loadError = "This file doesn't contain a video track."
                return
            }
            let (transform, nominalRate) = try await track.load(.preferredTransform, .nominalFrameRate)
            duration = assetDuration.isFinite ? assetDuration : 0
            trim = TrimRange(assetDuration: duration)
            frameRate = nominalRate > 0 ? Double(nominalRate) : 30
            // Frames come out of the decoder in the track's stored orientation;
            // turn them the way the file is meant to be shown.
            let degrees = atan2(transform.b, transform.a) * 180 / .pi
            renderer.setRotationAngle(degrees)
            renderer.setMirrored(false)
        } catch {
            loadError = "The video couldn't be opened: \(error.localizedDescription)"
            return
        }

        let playerItem = AVPlayerItem(asset: asset)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        playerItem.add(output)
        videoOutput = output
        player.replaceCurrentItem(with: playerItem)
        player.actionAtItemEnd = .pause
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 30),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                self?.playerTimeChanged(time)
            }
        }
        startDisplayLink()
        isLoaded = true
        seek(to: 0)
        await loadTimelineFrames(asset: asset)
    }

    /// Stops playback, the display link and any export. Call when leaving.
    func tearDown() {
        cancelExport()
        player.pause()
        displayLink?.invalidate()
        displayLink = nil
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        lastFrame = nil
    }

    func scenePhaseChanged(to phase: ScenePhase) {
        guard phase == .background else { return }
        pause()
        // The GPU isn't available to apps in the background, so a graded
        // export can't continue there.
        if exportState.isExporting {
            cancelExport()
            exportState = .failed("The export stopped because the app left the screen. Export again to finish it.")
        }
    }

    // MARK: - Playback

    func togglePlay() {
        isPlaying ? pause() : play()
    }

    func play() {
        guard isLoaded, !exportState.isExporting else { return }
        if currentTime >= trim.end - 0.05 || currentTime < trim.start {
            seek(to: trim.start)
        }
        player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: trim.end, preferredTimescale: 600)
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    /// Seeks frame-accurately, dropping intermediate requests while a seek
    /// is in progress (smooth scrubbing).
    func seek(to seconds: TimeInterval) {
        let clamped = min(max(0, seconds), duration)
        currentTime = clamped
        pendingSeek = CMTime(seconds: clamped, preferredTimescale: 600)
        if !isSeeking {
            performPendingSeek()
        }
    }

    private func performPendingSeek() {
        guard let target = pendingSeek else {
            isSeeking = false
            return
        }
        pendingSeek = nil
        isSeeking = true
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.performPendingSeek()
            }
        }
    }

    private func playerTimeChanged(_ time: CMTime) {
        guard !isSeeking else { return }
        let seconds = time.seconds
        if seconds.isFinite {
            currentTime = seconds
        }
        if isPlaying, player.rate == 0 {
            // Reached the end of the trimmed range.
            isPlaying = false
        }
    }

    // MARK: - Trimming

    func setTrimStart(_ seconds: TimeInterval) {
        pause()
        trim.setStart(seconds)
        seek(to: trim.start)
    }

    func setTrimEnd(_ seconds: TimeInterval) {
        pause()
        trim.setEnd(seconds)
        player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: trim.end, preferredTimescale: 600)
        seek(to: trim.end)
    }

    /// Moves the playhead within the kept range.
    func scrub(to seconds: TimeInterval) {
        pause()
        seek(to: trim.clamp(seconds))
    }

    func resetTrim() {
        trim.reset()
        player.currentItem?.forwardPlaybackEndTime = .invalid
        seek(to: 0)
    }

    // MARK: - Look

    func setLook(_ selection: LookSelection) {
        guard !exportState.isExporting else { return }
        let allowed = access.sanitized(looks.library.validated(selection))
        look = allowed
        grader.update(looks.resolve(allowed)) { [weak self] in
            Task { @MainActor [weak self] in
                self?.needsRedraw = true
            }
        }
        if looks.resolve(allowed) == nil {
            setComparing(false)
        }
    }

    func setComparing(_ comparing: Bool) {
        isComparing = comparing && resolvedLook != nil
        renderer.setCompareMode(isComparing ? .split : .off)
        needsRedraw = true
    }

    /// Brightness and contrast are adjustments on top of the look.
    func setBrightness(_ value: Double) {
        var updated = look
        updated.adjustments.brightness = value
        setLook(updated)
    }

    func setContrast(_ value: Double) {
        var updated = look
        updated.adjustments.contrast = value
        setLook(updated)
    }

    /// The frame at the playhead, small, for look thumbnails.
    func thumbnailFrame() async -> CGImage? {
        guard let asset else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 360, height: 360)
        let tolerance = CMTime(value: 1, timescale: 10)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        let time = CMTime(seconds: currentTime, preferredTimescale: 600)
        return try? await generator.image(at: time).image
    }

    // MARK: - Export

    /// Exports the edit as a new video, or (after the user confirmed it)
    /// in place of the original.
    func export(replacingOriginal: Bool) {
        guard isLoaded, !exportState.isExporting, hasChanges else { return }
        pause()
        let resolved = resolvedLook
        if resolved != nil { looks.noteUsed(access.sanitized(look)) }
        let method = ExportPlanning.method(hasLook: resolved != nil)
        let estimate = ExportPlanning.estimatedBytes(
            sourceFileSize: item.fileSize,
            sourceDuration: duration,
            keptDuration: trim.duration,
            method: method
        )
        guard ExportPlanning.hasRoom(availableBytes: RecordingLibrary.availableCapacity(), estimatedBytes: estimate) else {
            exportState = .failed("There isn't enough free storage to export this video. Free up some space and try again.")
            return
        }

        let request = VideoExporter.Request(
            sourceURL: library.url(for: item),
            destinationURL: library.makeTemporaryExportURL(),
            start: trim.start,
            end: trim.end,
            look: resolved,
            codec: preferences.recording.codec
        )
        let exporter = VideoExporter(request: request)
        self.exporter = exporter
        exportState = .exporting(progress: 0)
        UIApplication.shared.isIdleTimerDisabled = true

        let reportProgress: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor [weak self] in
                guard let self, self.exportState.isExporting else { return }
                self.exportState = .exporting(progress: value)
            }
        }
        exportTask = Task { [weak self] in
            do {
                let output = try await exporter.run(progress: reportProgress)
                self?.exportFinished(output, replacingOriginal: replacingOriginal)
            } catch VideoExporter.ExportError.cancelled {
                try? FileManager.default.removeItem(at: request.destinationURL)
                if self?.exportState.isExporting == true {
                    self?.exportState = .idle
                }
            } catch {
                try? FileManager.default.removeItem(at: request.destinationURL)
                self?.exportState = .failed(error.localizedDescription)
            }
            UIApplication.shared.isIdleTimerDisabled = false
            self?.exporter = nil
        }
    }

    private func exportFinished(_ output: VideoExporter.Output, replacingOriginal: Bool) {
        let draft = RecordingLibrary.Draft(
            duration: output.duration,
            pixelWidth: output.pixelWidth,
            pixelHeight: output.pixelHeight,
            frameRate: output.frameRate,
            scriptTitle: replacingOriginal ? item.scriptTitle : ExportPlanning.editedTitle(item.scriptTitle)
        )
        // The player still has the old file open; stop it before replacing.
        let playerItem = player.currentItem
        do {
            let saved: RecordingItem
            if replacingOriginal {
                player.pause()
                player.replaceCurrentItem(with: nil)
                saved = try library.replaceVideo(of: item, with: output.url, draft: draft)
            } else {
                saved = try library.addRecording(from: output.url, draft: draft)
            }
            exportState = .finished(saved, replacedOriginal: replacingOriginal)
        } catch {
            try? FileManager.default.removeItem(at: output.url)
            // The original is unchanged: show it again so editing can go on.
            if player.currentItem == nil, let playerItem {
                player.replaceCurrentItem(with: playerItem)
            }
            exportState = .failed("The edited video couldn't be saved: \(error.localizedDescription)")
        }
    }

    func cancelExport() {
        exporter?.cancel()
    }

    func dismissExportResult() {
        if case .failed = exportState {
            exportState = .idle
        }
    }

    func saveExportToPhotos() async {
        guard case .finished(let saved, _) = exportState else { return }
        isSavingToPhotos = true
        defer { isSavingToPhotos = false }
        do {
            try await library.saveToPhotos(saved)
            photosMessage = "Saved to your photo library."
        } catch {
            photosMessage = error.localizedDescription
        }
    }

    // MARK: - Preview frames

    private func startDisplayLink() {
        let proxy = DisplayLinkProxy { [weak self] in
            MainActor.assumeIsolated {
                self?.displayTick()
            }
        }
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        let rate = Float(min(max(frameRate, 24), 60))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: rate, preferred: rate)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func displayTick() {
        guard let output = videoOutput else { return }
        let itemTime = output.itemTime(forHostTime: CACurrentMediaTime())
        if output.hasNewPixelBuffer(forItemTime: itemTime),
           let buffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil) {
            lastFrame = buffer
            lastFrameTime = itemTime
            draw(buffer, at: itemTime)
            needsRedraw = false
        } else if needsRedraw, let lastFrame {
            needsRedraw = false
            draw(lastFrame, at: lastFrameTime)
        }
    }

    private func draw(_ buffer: CVPixelBuffer, at time: CMTime) {
        let renderer = self.renderer
        let grader = self.grader
        let seconds = time.seconds.isFinite ? time.seconds : 0
        let frameNumber = UInt32(truncatingIfNeeded: Int((seconds * frameRate).rounded()))
        renderQueue.async {
            renderer.render(CIImage(cvPixelBuffer: buffer), grader: grader, frameNumber: frameNumber)
        }
    }

    // MARK: - Timeline

    private func loadTimelineFrames(asset: AVAsset) async {
        guard duration > 0 else { return }
        let count = 10
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 160, height: 160)
        let tolerance = CMTime(seconds: duration / Double(count) / 2, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        var frames: [UIImage] = []
        for index in 0..<count {
            let seconds = duration * (Double(index) + 0.5) / Double(count)
            if let image = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image {
                frames.append(UIImage(cgImage: image))
            }
        }
        timelineFrames = frames
    }
}

/// CADisplayLink retains its target; this keeps the model out of that cycle.
private final class DisplayLinkProxy: NSObject {
    private let handler: () -> Void

    init(handler: @escaping () -> Void) {
        self.handler = handler
    }

    @objc func tick(_ link: CADisplayLink) {
        handler()
    }
}

extension VideoEditorModel: Identifiable {}
