import Darwin
import Foundation

protocol LiveStatusTimer {
    func cancel()
    func resume()
}

private final class DispatchSourceLiveStatusTimer: LiveStatusTimer {
    private let timer: DispatchSourceTimer

    init(timer: DispatchSourceTimer) {
        self.timer = timer
    }

    func cancel() {
        timer.cancel()
    }

    func resume() {
        timer.resume()
    }
}

final class LiveStatusLine {
    typealias InteractiveTerminalChecker = () -> Bool
    typealias CurrentDateProvider = () -> Date
    typealias TerminalWidthProvider = () -> Int?
    typealias TimerFactory = (DispatchQueue, @escaping () -> Void) -> (any LiveStatusTimer)?
    typealias LineWriter = (String) -> Void
    typealias MessageWriter = (String) -> Void
    typealias VoidWriter = () -> Void
    typealias ClearLineWriter = (Int) -> Void
    typealias CursorVisibilityWriter = (Bool) -> Void

    private let stopHint = "Ctrl+C to stop"
    private let pulseFrames = ["●", "○"]
    private let meterWidth = 10
    private let levelFalloff: Float = 0.4
    private let stateQueueKey = DispatchSpecificKey<Void>()
    private let levelProvider: (() -> Float)?
    private let startTime: Date
    private let currentDate: CurrentDateProvider
    private let terminalWidthProvider: TerminalWidthProvider
    private let updateQueue = DispatchQueue(label: "scap.live-status")
    private var timer: (any LiveStatusTimer)?
    private let lineWriter: LineWriter
    private let clearLineWriter: ClearLineWriter
    private let cursorVisibilityWriter: CursorVisibilityWriter
    private let finalMessageWriter: MessageWriter
    private let flushWriter: VoidWriter

    private var frameIndex = 0
    private var isStopped = false
    private var displayedLevel: Float = 0
    private var lastRenderedWidth = 0

    init?(
        levelProvider: (() -> Float)? = nil,
        isInteractiveTerminal: InteractiveTerminalChecker = { isatty(STDERR_FILENO) != 0 },
        startTime: Date = Date(),
        currentDate: @escaping CurrentDateProvider = Date.init,
        terminalWidthProvider: @escaping TerminalWidthProvider = LiveStatusLine
            .currentTerminalWidth,
        timerFactory: @escaping TimerFactory = LiveStatusLine.makeTimer,
        lineWriter: @escaping LineWriter = LiveStatusLine.writeStatusLine,
        clearLineWriter: @escaping ClearLineWriter = LiveStatusLine.clearStatusLine,
        cursorVisibilityWriter: @escaping CursorVisibilityWriter = LiveStatusLine
            .writeCursorVisibility,
        finalMessageWriter: @escaping MessageWriter = LiveStatusLine.writeFinalMessage,
        flushWriter: @escaping VoidWriter = LiveStatusLine.flushStderr,
    ) {
        guard isInteractiveTerminal() else { return nil }
        self.levelProvider = levelProvider
        self.startTime = startTime
        self.currentDate = currentDate
        self.terminalWidthProvider = terminalWidthProvider
        self.lineWriter = lineWriter
        self.clearLineWriter = clearLineWriter
        self.cursorVisibilityWriter = cursorVisibilityWriter
        self.finalMessageWriter = finalMessageWriter
        self.flushWriter = flushWriter
        updateQueue.setSpecific(key: stateQueueKey, value: ())

        timer = timerFactory(updateQueue) { [weak self] in
            self?.render()
        }
        cursorVisibilityWriter(false)
        timer?.resume()
    }

    deinit {
        stop()
    }

    func stop(finalMessage: String? = nil) {
        performStateTransition {
            stopLocked(finalMessage: finalMessage)
        }
    }

    private func render() {
        guard !isStopped else { return }
        clearCurrentLine()
        let renderedLine = makeStatusLine()
        write(renderedLine.text)
        lastRenderedWidth = renderedLine.visibleWidth
    }

    private func performStateTransition(_ operation: () -> Void) {
        if DispatchQueue.getSpecific(key: stateQueueKey) != nil {
            operation()
            return
        }

        updateQueue.sync(execute: operation)
    }

    private func stopLocked(finalMessage: String?) {
        guard !isStopped else { return }
        isStopped = true
        timer?.cancel()
        clearCurrentLine()
        cursorVisibilityWriter(true)
        if let finalMessage {
            finalMessageWriter(finalMessage)
        }
        flushWriter()
    }

    private func makeStatusLine() -> (text: String, visibleWidth: Int) {
        let elapsedSeconds = Int(currentDate().timeIntervalSince(startTime))
        let pulse = pulseFrames[frameIndex % pulseFrames.count]
        let currentLevel = levelProvider?() ?? 0
        displayedLevel = max(currentLevel, displayedLevel * levelFalloff)
        frameIndex += 1
        let meter = makeLevelMeter(for: displayedLevel)
        let elapsedTime = formatElapsedTime(elapsedSeconds)
        let visibleParts = [pulse, "REC", meter, elapsedTime, stopHint]
        let styledParts = [
            ConsoleOutput.redTerminalText(pulse),
            ConsoleOutput.redTerminalText("REC"),
            meter,
            elapsedTime,
            ConsoleOutput.dimTerminalText(stopHint),
        ]
        return (styledParts.joined(separator: " "), visibleParts.joined(separator: " ").count)
    }

    private func write(_ line: String) {
        lineWriter(line)
    }

    private func makeLevelMeter(for level: Float) -> String {
        let clampedLevel = min(max(level, 0), 1)
        let filledCount = min(meterWidth, Int(floor(Double(clampedLevel) * Double(meterWidth))))
        let filled = String(repeating: "▮", count: filledCount)
        let empty = String(repeating: "▯", count: meterWidth - filledCount)
        return filled + empty
    }

    private func clearCurrentLine() {
        clearLineWriter(renderedRowCount())
        lastRenderedWidth = 0
    }

    private func renderedRowCount() -> Int {
        guard lastRenderedWidth > 0 else { return 1 }
        let terminalWidth = max(1, terminalWidthProvider() ?? lastRenderedWidth)
        return max(1, (lastRenderedWidth + terminalWidth - 1) / terminalWidth)
    }

    private static func makeTimer(
        queue: DispatchQueue,
        handler: @escaping () -> Void,
    ) -> (any LiveStatusTimer)? {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(500))
        timer.setEventHandler(handler: handler)
        return DispatchSourceLiveStatusTimer(timer: timer)
    }

    private static func writeStatusLine(_ line: String) {
        fputs(line, Darwin.stderr)
        fflush(Darwin.stderr)
    }

    private static func clearStatusLine(_ rowCount: Int) {
        let clearSequence =
            String(
                repeating: "\(ConsoleOutput.clearTerminalLine)\u{001B}[1A",
                count: max(0, rowCount - 1),
            ) + ConsoleOutput.clearTerminalLine
        fputs(clearSequence, Darwin.stderr)
    }

    private static func writeFinalMessage(_ message: String) {
        fputs("\(message)\n", Darwin.stderr)
    }

    private static func writeCursorVisibility(_ isVisible: Bool) {
        fputs(isVisible ? "\u{001B}[?25h" : "\u{001B}[?25l", Darwin.stderr)
    }

    private static func flushStderr() {
        fflush(Darwin.stderr)
    }

    private static func currentTerminalWidth() -> Int? {
        var windowSize = winsize()
        guard ioctl(STDERR_FILENO, TIOCGWINSZ, &windowSize) == 0 else { return nil }
        let columns = Int(windowSize.ws_col)
        return columns > 0 ? columns : nil
    }
}

extension LiveStatusLine: StatusLineControlling {}

private func formatElapsedTime(_ elapsedSeconds: Int) -> String {
    let minutes = elapsedSeconds / 60
    let seconds = elapsedSeconds % 60
    return String(format: "%02d:%02d", minutes, seconds)
}
