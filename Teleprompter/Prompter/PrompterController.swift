import Foundation
import Observation
import TeleprompterCore

/// Drives a `PrompterTextView`: play/pause, speed, restart, rewind and
/// fast-forward in Auto Scroll mode, and target positions in Voice Follow
/// mode. SwiftUI controls observe its state; the UIKit view does the
/// frame-by-frame scrolling.
@MainActor
@Observable
final class PrompterController {
    let text: String
    let tokenIndex: TokenIndex

    private(set) var isPlaying = false
    private(set) var isAtEnd = false
    /// 0...1, how far through the script the reading line is.
    private(set) var progress: Double = 0

    private(set) var mode: ScrollMode
    private(set) var wordsPerMinute: Double

    /// Called when the user finishes dragging the text (or uses rewind /
    /// fast-forward), with the index of the first word on the reading line.
    @ObservationIgnored var onManualReposition: ((Int) -> Void)?
    /// Called whenever scrolling starts or stops (including a tap on the text).
    @ObservationIgnored var onPlaybackChange: ((Bool) -> Void)?

    @ObservationIgnored private(set) weak var view: PrompterTextView?

    func attach(_ view: PrompterTextView) {
        self.view = view
        view.setMode(mode)
        view.setWordsPerMinute(wordsPerMinute)
        view.setPlaying(isPlaying)
    }

    init(text: String, mode: ScrollMode, wordsPerMinute: Double) {
        self.text = text
        self.tokenIndex = TokenIndex(text: text)
        self.mode = mode
        self.wordsPerMinute = wordsPerMinute.clamped(TeleprompterSettings.wordsPerMinuteRange)
    }

    // MARK: - Commands

    func play() {
        if isAtEnd && mode == .automatic {
            restart(thenPlay: true)
            return
        }
        isPlaying = true
        view?.setPlaying(true)
        onPlaybackChange?(true)
    }

    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        view?.setPlaying(false)
        onPlaybackChange?(false)
    }

    func togglePlayback() {
        isPlaying ? pause() : play()
    }

    func restart(thenPlay: Bool = false) {
        isAtEnd = false
        view?.restart()
        onManualReposition?(0)
        if thenPlay { play() }
    }

    func rewind() {
        isAtEnd = false
        view?.jump(lines: -3)
    }

    func fastForward() {
        view?.jump(lines: 3)
    }

    func setMode(_ newMode: ScrollMode) {
        mode = newMode
        view?.setMode(newMode)
    }

    func setWordsPerMinute(_ value: Double) {
        wordsPerMinute = value.clamped(TeleprompterSettings.wordsPerMinuteRange)
        view?.setWordsPerMinute(wordsPerMinute)
    }

    func adjustSpeed(by delta: Double) {
        setWordsPerMinute(wordsPerMinute + delta)
    }

    /// Index of the first word on the reading line.
    func readingWordIndex() -> Int {
        view?.wordIndexAtReadingLine() ?? 0
    }

    /// Voice Follow: the speaker has reached word `index`.
    func followVoice(toWord index: Int) {
        guard mode == .voice, isPlaying else { return }
        view?.scrollToWord(index)
    }

    // MARK: - Callbacks from the view

    func viewDidUpdate(progress: Double) {
        let clamped = min(max(progress, 0), 1)
        // Avoid invalidating SwiftUI on every frame for imperceptible changes.
        if abs(clamped - self.progress) >= 0.002 || clamped == 0 || clamped == 1 {
            self.progress = clamped
        }
    }

    func viewDidReachEnd() {
        isAtEnd = true
        if mode == .automatic {
            pause()
        }
    }

    func viewDidLeaveEnd() {
        isAtEnd = false
    }

    func viewDidFinishManualScroll(wordIndex: Int) {
        onManualReposition?(wordIndex)
    }
}

private extension Double {
    func clamped(_ range: ClosedRange<Double>) -> Double {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
