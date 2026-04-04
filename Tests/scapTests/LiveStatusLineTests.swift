import Foundation
import Testing

@testable import scap

struct LiveStatusLineTests {
    @Test
    func `timer renders alternating pulse elapsed time and meter falloff`() {
        let timer = TestLiveStatusTimer()
        let renderedLines = Locked<[String]>([])
        let levels = Locked<[Float]>([1.0, 0.0])
        let currentDates = Locked<[Date]>([
            Date(timeIntervalSinceReferenceDate: 65),
            Date(timeIntervalSinceReferenceDate: 66),
        ])

        let statusLine = LiveStatusLine(
            levelProvider: {
                levels.withLock { $0.removeFirst() }
            },
            isInteractiveTerminal: { true },
            startTime: Date(timeIntervalSinceReferenceDate: 0),
            currentDate: {
                currentDates.withLock { $0.removeFirst() }
            },
            timerFactory: { _, handler in
                timer.handler = handler
                return timer
            },
            lineWriter: { line in
                renderedLines.withLock { $0.append(line) }
            },
        )

        #expect(statusLine != nil)
        #expect(timer.resumeCallCount == 1)

        timer.fire()
        timer.fire()

        let output = renderedLines.value
        #expect(output.count == 2)
        #expect(output[0].contains(ConsoleOutput.clearTerminalLine))
        #expect(output[0].contains("●"))
        #expect(output[0].contains("REC"))
        #expect(output[0].contains("▮▮▮▮▮▮▮▮▮▮"))
        #expect(output[0].contains("01:05"))
        #expect(output[0].contains("Ctrl+C to stop"))
        #expect(output[1].contains("○"))
        #expect(output[1].contains("▮▮▮▮▯▯▯▯▯▯"))
        #expect(output[1].contains("01:06"))
    }

    @Test
    func `stop cancels timer clears line and suppresses further renders`() {
        let timer = TestLiveStatusTimer()
        let renderedLines = Locked<[String]>([])
        let clearedLineCount = Locked<Int>(0)
        let finalMessages = Locked<[String]>([])
        let flushCount = Locked<Int>(0)

        let statusLine = LiveStatusLine(
            levelProvider: { 0.5 },
            isInteractiveTerminal: { true },
            timerFactory: { _, handler in
                timer.handler = handler
                return timer
            },
            lineWriter: { line in
                renderedLines.withLock { $0.append(line) }
            },
            clearLineWriter: { clearedLineCount.withLock { $0 += 1 } },
            finalMessageWriter: { message in
                finalMessages.withLock { $0.append(message) }
            },
            flushWriter: { flushCount.withLock { $0 += 1 } },
        )

        #expect(statusLine != nil)

        timer.fire()
        statusLine?.stop(finalMessage: "Finished")
        statusLine?.stop(finalMessage: "Ignored")
        timer.fire()

        #expect(renderedLines.value.count == 1)
        #expect(timer.cancelCallCount == 1)
        #expect(clearedLineCount.value == 1)
        #expect(finalMessages.value == ["Finished"])
        #expect(flushCount.value == 1)
    }
}

private final class TestLiveStatusTimer: LiveStatusTimer {
    var handler: (() -> Void)?
    private(set) var cancelCallCount = 0
    private(set) var resumeCallCount = 0

    func cancel() {
        cancelCallCount += 1
    }

    func resume() {
        resumeCallCount += 1
    }

    func fire() {
        handler?()
    }
}
