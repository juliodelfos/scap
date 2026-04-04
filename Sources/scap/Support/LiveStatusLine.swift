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
    typealias TimerFactory = (DispatchQueue, @escaping () -> Void) -> (any LiveStatusTimer)?
    typealias LineWriter = (String) -> Void
    typealias MessageWriter = (String) -> Void
    typealias VoidWriter = () -> Void

    private let stopHint = "Ctrl+C to stop"
    private let pulseFrames = ["●", "○"]
    private let meterWidth = 10
    private let levelFalloff: Float = 0.4
    private let stateQueueKey = DispatchSpecificKey<Void>()
    private let levelProvider: (() -> Float)?
    private let startTime: Date
    private let currentDate: CurrentDateProvider
    private let updateQueue = DispatchQueue(label: "scap.live-status")
    private var timer: (any LiveStatusTimer)?
    private let lineWriter: LineWriter
    private let clearLineWriter: VoidWriter
    private let finalMessageWriter: MessageWriter
    private let flushWriter: VoidWriter

    private var frameIndex = 0
    private var isStopped = false
    private var displayedLevel: Float = 0

    init?(
        levelProvider: (() -> Float)? = nil,
        isInteractiveTerminal: InteractiveTerminalChecker = { isatty(STDERR_FILENO) != 0 },
        startTime: Date = Date(),
        currentDate: @escaping CurrentDateProvider = Date.init,
        timerFactory: @escaping TimerFactory = LiveStatusLine.makeTimer,
        lineWriter: @escaping LineWriter = LiveStatusLine.writeStatusLine,
        clearLineWriter: @escaping VoidWriter = LiveStatusLine.clearStatusLine,
        finalMessageWriter: @escaping MessageWriter = LiveStatusLine.writeFinalMessage,
        flushWriter: @escaping VoidWriter = LiveStatusLine.flushStderr,
    ) {
        guard isInteractiveTerminal() else { return nil }
        self.levelProvider = levelProvider
        self.startTime = startTime
        self.currentDate = currentDate
        self.lineWriter = lineWriter
        self.clearLineWriter = clearLineWriter
        self.finalMessageWriter = finalMessageWriter
        self.flushWriter = flushWriter
        updateQueue.setSpecific(key: stateQueueKey, value: ())

        timer = timerFactory(updateQueue) { [weak self] in
            self?.render()
        }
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
        let line = makeStatusLine()
        write(line)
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
        if let finalMessage {
            finalMessageWriter(finalMessage)
        }
        flushWriter()
    }

    private func makeStatusLine() -> String {
        let elapsedSeconds = Int(currentDate().timeIntervalSince(startTime))
        let pulse = pulseFrames[frameIndex % pulseFrames.count]
        let currentLevel = levelProvider?() ?? 0
        displayedLevel = max(currentLevel, displayedLevel * levelFalloff)
        frameIndex += 1
        let parts = [
            ConsoleOutput.clearTerminalLine,
            ConsoleOutput.redTerminalText(pulse),
            " ",
            ConsoleOutput.redTerminalText("REC"),
            " ",
            makeLevelMeter(for: displayedLevel),
            " ",
            formatElapsedTime(elapsedSeconds),
            " ",
            ConsoleOutput.dimTerminalText(stopHint),
        ]
        return parts.joined()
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
        clearLineWriter()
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

    private static func clearStatusLine() {
        fputs(ConsoleOutput.clearTerminalLine, Darwin.stderr)
    }

    private static func writeFinalMessage(_ message: String) {
        fputs("\(message)\n", Darwin.stderr)
    }

    private static func flushStderr() {
        fflush(Darwin.stderr)
    }
}

extension LiveStatusLine: StatusLineControlling {}

private func formatElapsedTime(_ elapsedSeconds: Int) -> String {
    let minutes = elapsedSeconds / 60
    let seconds = elapsedSeconds % 60
    return String(format: "%02d:%02d", minutes, seconds)
}
