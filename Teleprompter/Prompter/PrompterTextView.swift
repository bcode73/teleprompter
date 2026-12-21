import UIKit
import TeleprompterCore

/// The scrolling teleprompter surface.
///
/// A TextKit 1 `UITextView` lays out the script once; a `CADisplayLink`
/// advances its content offset every frame (up to 120 Hz on ProMotion
/// displays) for perfectly smooth scrolling. The user can drag the text at
/// any time; automatic scrolling pauses while their finger is down and
/// continues from wherever they leave it.
///
/// Layout, from back to front: background colour, then a container that
/// carries the mirror transform and holds the text and the reading-line
/// guide. Text above the reading line is faded so the eye is drawn to the
/// current line.
final class PrompterTextView: UIView, UITextViewDelegate {

    // MARK: Subviews

    private let backgroundView = UIView()
    private let container = UIView()
    private let textView = UITextView(usingTextLayoutManager: false)
    private let readingBand = UIView()
    private let leadingMarker = UIImageView(image: UIImage(systemName: "arrowtriangle.right.fill"))
    private let trailingMarker = UIImageView(image: UIImage(systemName: "arrowtriangle.left.fill"))
    private let fadeMask = CAGradientLayer()

    // MARK: Configuration

    private weak var controller: PrompterController?
    private var tokenIndex = TokenIndex(tokens: [])
    private var textLength = 0
    private var settings = TeleprompterSettings()
    private var isOverCamera = false
    private var appliedStyle: StyleKey?
    private var lastLayout: LayoutKey?

    // MARK: Scrolling state

    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var mode: ScrollMode = .automatic
    private var isPlaying = false
    private var wordsPerMinute = ScriptStatistics.defaultWordsPerMinute
    /// Points per second in Auto Scroll.
    private var velocity: CGFloat = 0
    /// The offset we are scrolling, kept separately from `contentOffset` so
    /// sub-point progress accumulates precisely at slow speeds.
    private var exactOffset: CGFloat = 0
    /// Voice Follow: where the reading line should glide to.
    private var voiceTargetOffset: CGFloat?
    /// Voice Follow: words before this index are shown as already read.
    private var spokenWordCount = 0
    private var highlightedUTF16End = 0
    private var isAnimatingJump = false
    private var wasAtEnd = false

    private var lineHeight: CGFloat = 40
    /// Space at the top covered by the status bar / Dynamic Island; the
    /// reading line is placed within the area below it.
    private var topInset: CGFloat = 0
    private var readingLineY: CGFloat {
        topInset + max(0, bounds.height - topInset) * CGFloat(settings.readingLinePosition)
    }
    private var minimumOffset: CGFloat { -textView.contentInset.top }
    private var maximumOffset: CGFloat {
        max(minimumOffset, textView.contentSize.height + textView.contentInset.bottom - textView.bounds.height)
    }
    private var isUserInteracting: Bool {
        textView.isTracking || textView.isDragging || textView.isDecelerating
    }

    /// Geometry that, when changed, requires keeping the current word on the
    /// reading line.
    private struct LayoutKey: Equatable {
        var size: CGSize
        var style: StyleKey
        var textWidthFraction: Double
        var readingLinePosition: Double
        var topInset: CGFloat
    }

    /// Everything that requires re-laying out the text when changed.
    private struct StyleKey: Equatable {
        var fontSize: Double
        var weight: FontWeightOption
        var design: FontDesignOption
        var lineSpacing: Double
        var alignment: TextAlignmentOption
        var textColor: RGBAColor
    }

    // MARK: - Init

    override init(frame: CGRect) {
        super.init(frame: frame)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        clipsToBounds = true
        backgroundColor = .clear

        addSubview(backgroundView)
        addSubview(container)

        readingBand.isUserInteractionEnabled = false
        readingBand.layer.cornerRadius = 8
        readingBand.layer.cornerCurve = .continuous
        container.addSubview(readingBand)

        textView.isEditable = false
        textView.isSelectable = false
        textView.isScrollEnabled = true
        textView.backgroundColor = .clear
        textView.showsVerticalScrollIndicator = false
        textView.showsHorizontalScrollIndicator = false
        textView.alwaysBounceVertical = true
        textView.contentInsetAdjustmentBehavior = .never
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.layoutManager.allowsNonContiguousLayout = false
        textView.delegate = self
        textView.accessibilityTraits = .staticText
        container.addSubview(textView)

        for marker in [leadingMarker, trailingMarker] {
            marker.contentMode = .scaleAspectFit
            marker.isUserInteractionEnabled = false
            container.addSubview(marker)
        }

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        addGestureRecognizer(tap)
    }

    // MARK: - Public API (used by PrompterController / PrompterView)

    func configure(controller: PrompterController) {
        self.controller = controller
        tokenIndex = controller.tokenIndex
        textLength = (controller.text as NSString).length
        appliedStyle = nil
        textView.text = controller.text
        controller.attach(self)
        setNeedsLayout()
    }

    func apply(settings newSettings: TeleprompterSettings, isOverCamera newIsOverCamera: Bool) {
        let previous = settings
        settings = newSettings
        isOverCamera = newIsOverCamera

        let background = newSettings.backgroundColor.uiColor
        backgroundView.backgroundColor = background.withAlphaComponent(isOverCamera ? CGFloat(newSettings.backgroundOpacity) : 1)

        container.transform = CGAffineTransform(
            scaleX: newSettings.mirrorHorizontally ? -1 : 1,
            y: newSettings.mirrorVertically ? -1 : 1
        )

        let marker = newSettings.textColor.uiColor.withAlphaComponent(0.55)
        leadingMarker.tintColor = marker
        trailingMarker.tintColor = marker
        readingBand.backgroundColor = newSettings.textColor.uiColor.withAlphaComponent(0.08)

        let layoutChanged = previous.readingLinePosition != newSettings.readingLinePosition
            || previous.textWidthFraction != newSettings.textWidthFraction
        if styleKey(for: newSettings) != appliedStyle || layoutChanged {
            setNeedsLayout()
        } else {
            updateGuides()
        }
    }

    func setTopInset(_ inset: CGFloat) {
        guard inset != topInset else { return }
        topInset = inset
        setNeedsLayout()
    }

    func setMode(_ newMode: ScrollMode) {
        guard newMode != mode else { return }
        mode = newMode
        voiceTargetOffset = nil
        if mode == .automatic {
            clearSpokenHighlight()
        } else {
            spokenWordCount = wordIndexAtReadingLine()
            updateSpokenHighlight()
        }
        updateGuides()
        updateDisplayLinkState()
    }

    func setPlaying(_ playing: Bool) {
        isPlaying = playing
        lastTimestamp = nil
        exactOffset = textView.contentOffset.y
        updateDisplayLinkState()
    }

    func setWordsPerMinute(_ value: Double) {
        wordsPerMinute = value
        updateVelocity()
    }

    func restart() {
        voiceTargetOffset = nil
        spokenWordCount = 0
        clearSpokenHighlight()
        jump(to: minimumOffset)
    }

    func jump(lines: Int) {
        jump(to: exactOffset + CGFloat(lines) * lineHeight)
    }

    /// Voice Follow: glide so the line containing word `index` sits on the
    /// reading line, and mark earlier words as read.
    func scrollToWord(_ index: Int) {
        spokenWordCount = max(0, min(index, tokenIndex.count))
        updateSpokenHighlight()
        guard !isUserInteracting, !isAnimatingJump else { return }
        voiceTargetOffset = offsetPlacingWordOnReadingLine(spokenWordCount)
        updateDisplayLinkState()
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }

        // Remember which word is on the reading line so it stays there when
        // the size changes (rotation) or the text is re-laid out.
        let style = styleKey(for: settings)
        let layoutKey = LayoutKey(
            size: bounds.size,
            style: style,
            textWidthFraction: settings.textWidthFraction,
            readingLinePosition: settings.readingLinePosition,
            topInset: topInset
        )
        let previousLayout = lastLayout
        let anchorWord: Int? = (previousLayout != nil && previousLayout != layoutKey) ? wordIndexAtReadingLine() : nil

        backgroundView.frame = bounds
        container.transform = .identity
        container.frame = bounds
        container.transform = CGAffineTransform(
            scaleX: settings.mirrorHorizontally ? -1 : 1,
            y: settings.mirrorVertically ? -1 : 1
        )

        let textWidth = (bounds.width * CGFloat(settings.textWidthFraction)).rounded()
        let textFrame = CGRect(x: ((bounds.width - textWidth) / 2).rounded(), y: 0, width: textWidth, height: bounds.height)
        let widthChanged = textView.frame.width != textFrame.width
        textView.frame = textFrame

        if style != appliedStyle || widthChanged {
            applyTextStyle(style)
        }

        textView.contentInset = UIEdgeInsets(
            top: readingLineY - lineHeight / 2,
            left: 0,
            bottom: max(0, bounds.height - readingLineY - lineHeight / 2),
            right: 0
        )
        updateGuides()
        updateVelocity()

        if let anchorWord {
            setOffset(offsetPlacingWordOnReadingLine(anchorWord))
        } else if previousLayout == nil {
            setOffset(minimumOffset)
        }
        lastLayout = layoutKey
        if mode == .voice {
            voiceTargetOffset = offsetPlacingWordOnReadingLine(spokenWordCount)
        }
        updateSpokenHighlight()
        reportProgress()
    }

    private func styleKey(for settings: TeleprompterSettings) -> StyleKey {
        StyleKey(
            fontSize: settings.fontSize,
            weight: settings.fontWeight,
            design: settings.fontDesign,
            lineSpacing: settings.lineSpacing,
            alignment: settings.alignment,
            textColor: settings.textColor
        )
    }

    private func applyTextStyle(_ style: StyleKey) {
        let font = UIFont.prompterFont(size: CGFloat(style.fontSize), weight: style.weight, design: style.design)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = style.alignment == .center ? .center : .natural
        paragraph.lineHeightMultiple = CGFloat(style.lineSpacing)
        paragraph.paragraphSpacing = font.lineHeight * 0.5
        paragraph.lineBreakMode = .byWordWrapping

        let attributed = NSAttributedString(string: controller?.text ?? textView.text, attributes: [
            .font: font,
            .foregroundColor: style.textColor.uiColor,
            .paragraphStyle: paragraph,
        ])
        textView.attributedText = attributed
        lineHeight = font.lineHeight * CGFloat(style.lineSpacing)
        appliedStyle = style
        // The new text has no spoken-word dimming.
        highlightedUTF16End = 0

        // Lay out the whole text now so positions and the scroll speed are exact.
        textView.layoutManager.ensureLayout(for: textView.textContainer)
        textView.layoutIfNeeded()
    }

    private func updateGuides() {
        let showGuides = settings.highlightReadingPosition
        let bandHeight = lineHeight * 1.05
        readingBand.isHidden = !showGuides
        readingBand.frame = CGRect(x: 8, y: readingLineY - bandHeight / 2, width: bounds.width - 16, height: bandHeight)

        let markerSize = min(22, max(12, lineHeight * 0.4))
        leadingMarker.isHidden = !showGuides
        trailingMarker.isHidden = !showGuides
        leadingMarker.frame = CGRect(x: 6, y: readingLineY - markerSize / 2, width: markerSize, height: markerSize)
        trailingMarker.frame = CGRect(x: bounds.width - 6 - markerSize, y: readingLineY - markerSize / 2, width: markerSize, height: markerSize)

        // Fade lines that have scrolled past the reading line.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if showGuides, bounds.height > 0 {
            let fadeEnd = max(0, readingLineY - lineHeight * 0.6) / bounds.height
            let fadeStart = max(0, readingLineY - lineHeight * 2.2) / bounds.height
            fadeMask.frame = container.bounds
            fadeMask.colors = [
                UIColor.black.withAlphaComponent(0.25).cgColor,
                UIColor.black.withAlphaComponent(0.35).cgColor,
                UIColor.black.cgColor,
                UIColor.black.cgColor,
            ]
            fadeMask.locations = [0, NSNumber(value: Double(fadeStart)), NSNumber(value: Double(fadeEnd)), 1]
            container.layer.mask = fadeMask
        } else {
            container.layer.mask = nil
        }
    }

    private func updateVelocity() {
        let contentHeight = textView.layoutManager.usedRect(for: textView.textContainer).height
        velocity = CGFloat(ScrollPhysics.velocity(
            wordsPerMinute: wordsPerMinute,
            contentHeight: Double(contentHeight),
            wordCount: tokenIndex.count
        ))
    }

    // MARK: - Display link

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            displayLink?.invalidate()
            displayLink = nil
        } else if displayLink == nil {
            let link = CADisplayLink(target: DisplayLinkProxy(target: self), selector: #selector(DisplayLinkProxy.tick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            displayLink = link
            updateDisplayLinkState()
        }
    }

    private func updateDisplayLinkState() {
        let needsFrames: Bool
        switch mode {
        case .automatic: needsFrames = isPlaying
        case .voice: needsFrames = voiceTargetOffset != nil
        }
        if needsFrames, displayLink?.isPaused == true {
            lastTimestamp = nil
            exactOffset = textView.contentOffset.y
        }
        displayLink?.isPaused = !needsFrames
    }

    fileprivate func step(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        defer { lastTimestamp = now }
        guard let last = lastTimestamp else { return }
        // Clamp long gaps (e.g. after an interruption) so the text never leaps.
        let deltaTime = min(max(now - last, 0), 1.0 / 20)
        guard deltaTime > 0 else { return }

        if isUserInteracting || isAnimatingJump {
            exactOffset = textView.contentOffset.y
            return
        }

        switch mode {
        case .automatic:
            guard isPlaying else { return }
            let next = min(exactOffset + velocity * CGFloat(deltaTime), maximumOffset)
            setOffset(next)
            if next >= maximumOffset - 0.5 {
                controller?.viewDidReachEnd()
            }

        case .voice:
            guard let target = voiceTargetOffset else { return }
            let next = CGFloat(ScrollPhysics.approach(
                current: Double(exactOffset),
                target: Double(target),
                deltaTime: deltaTime
            ))
            setOffset(next)
            if next == target {
                voiceTargetOffset = nil
                updateDisplayLinkState()
            }
        }
    }

    private func setOffset(_ offset: CGFloat) {
        let clamped = min(max(offset, minimumOffset), maximumOffset)
        exactOffset = clamped
        textView.contentOffset = CGPoint(x: 0, y: clamped)
        reportProgress()
    }

    private func reportProgress() {
        let range = maximumOffset - minimumOffset
        let progress = range > 0 ? (exactOffset - minimumOffset) / range : 0
        controller?.viewDidUpdate(progress: Double(progress))
        let atEnd = range > 0 && exactOffset >= maximumOffset - 0.5
        if wasAtEnd && !atEnd { controller?.viewDidLeaveEnd() }
        wasAtEnd = atEnd
    }

    // MARK: - Jumps

    private func jump(to offset: CGFloat) {
        let target = min(max(offset, minimumOffset), maximumOffset)
        voiceTargetOffset = nil
        guard abs(target - textView.contentOffset.y) > 0.5 else {
            finishJump()
            return
        }
        isAnimatingJump = true
        textView.setContentOffset(CGPoint(x: 0, y: target), animated: true)
    }

    private func finishJump() {
        isAnimatingJump = false
        exactOffset = textView.contentOffset.y
        lastTimestamp = nil
        reportProgress()
        let word = wordIndexAtReadingLine()
        if mode == .voice {
            spokenWordCount = word
            updateSpokenHighlight()
        }
        controller?.viewDidFinishManualScroll(wordIndex: word)
    }

    // MARK: - UIScrollViewDelegate

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        voiceTargetOffset = nil
        isAnimatingJump = false
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if isUserInteracting || isAnimatingJump {
            exactOffset = scrollView.contentOffset.y
            reportProgress()
        }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { finishJump() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        finishJump()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        finishJump()
    }

    @objc private func handleTap() {
        controller?.togglePlayback()
    }

    // MARK: - Text geometry

    /// Index of the first word on the line under the reading line.
    func wordIndexAtReadingLine() -> Int {
        guard textLength > 0, tokenIndex.count > 0 else { return 0 }
        let layoutManager = textView.layoutManager
        let y = textView.contentOffset.y + readingLineY
        let usedHeight = layoutManager.usedRect(for: textView.textContainer).height
        let point = CGPoint(x: 1, y: min(max(0, y), max(0, usedHeight - 1)))
        let glyphIndex = layoutManager.glyphIndex(for: point, in: textView.textContainer)
        var lineRange = NSRange(location: 0, length: 0)
        _ = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: &lineRange)
        let characterIndex = layoutManager.characterIndexForGlyph(at: lineRange.location)
        return tokenIndex.wordIndex(atOrAfter: characterIndex)
    }

    /// The content offset that centres word `index`'s line on the reading line.
    private func offsetPlacingWordOnReadingLine(_ index: Int) -> CGFloat {
        guard textLength > 0 else { return minimumOffset }
        let layoutManager = textView.layoutManager
        let characterIndex = min(tokenIndex.utf16Start(ofWord: index, textLength: textLength), textLength - 1)
        let glyphIndex = layoutManager.glyphIndexForCharacter(at: max(0, characterIndex))
        let lineRect = layoutManager.lineFragmentUsedRect(forGlyphAt: glyphIndex, effectiveRange: nil)
        let offset = lineRect.midY - readingLineY
        return min(max(offset, minimumOffset), maximumOffset)
    }

    // MARK: - Spoken-word highlighting (Voice Follow)

    private func updateSpokenHighlight() {
        guard mode == .voice, settings.highlightReadingPosition, textLength > 0 else {
            clearSpokenHighlight()
            return
        }
        let end = min(tokenIndex.utf16Start(ofWord: spokenWordCount, textLength: textLength), textLength)
        guard end != highlightedUTF16End else { return }
        let normal = textColor
        if end > highlightedUTF16End {
            setTextColor(
                normal.withAlphaComponent(0.4),
                in: NSRange(location: highlightedUTF16End, length: end - highlightedUTF16End)
            )
        } else {
            setTextColor(normal, in: NSRange(location: end, length: highlightedUTF16End - end))
        }
        highlightedUTF16End = end
    }

    private func clearSpokenHighlight() {
        guard highlightedUTF16End > 0 else { return }
        setTextColor(textColor, in: NSRange(location: 0, length: highlightedUTF16End))
        highlightedUTF16End = 0
    }

    /// The colour the text was laid out with.
    private var textColor: UIColor {
        (appliedStyle?.textColor ?? settings.textColor).uiColor
    }

    /// Recolours already laid-out text. Only the colour changes, so line
    /// breaks and the scroll position stay exactly as they are. (UIKit has
    /// no temporary layout attributes, so the text storage is edited.)
    private func setTextColor(_ color: UIColor, in range: NSRange) {
        let storage = textView.textStorage
        let clamped = NSIntersectionRange(range, NSRange(location: 0, length: storage.length))
        guard clamped.length > 0 else { return }
        storage.beginEditing()
        storage.addAttribute(.foregroundColor, value: color, range: clamped)
        storage.endEditing()
    }
}

// MARK: - Helpers

/// Breaks the retain cycle between `CADisplayLink` (which retains its target)
/// and the view.
private final class DisplayLinkProxy: NSObject {
    weak var target: PrompterTextView?

    init(target: PrompterTextView) {
        self.target = target
    }

    @MainActor @objc func tick(_ link: CADisplayLink) {
        guard let target else {
            link.invalidate()
            return
        }
        target.step(link)
    }
}

extension UIFont {
    /// The system font in the chosen weight and design (rounded, serif,
    /// monospaced), falling back to the default design if unavailable.
    static func prompterFont(size: CGFloat, weight: FontWeightOption, design: FontDesignOption) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight.uiFontWeight)
        guard let descriptor = base.fontDescriptor.withDesign(design.uiDesign) else { return base }
        return UIFont(descriptor: descriptor, size: size)
    }
}

extension FontDesignOption {
    var uiDesign: UIFontDescriptor.SystemDesign {
        switch self {
        case .standard: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        }
    }
}

extension FontWeightOption {
    var uiFontWeight: UIFont.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }
}
