import Foundation
import Testing

@testable import scap

struct LiveStatusLineTests {
    @Test
    func `timer clears reflowed rows when terminal shrinks`() {
        let timer = TestLiveStatusTimer()
        let renderedLines = Locked<[String]>([])
        let clearedRowCounts = Locked<[Int]>([])
        let cursorVisibility = Locked<[Bool]>([])
        let levels = Locked<[Float]>([1.0, 0.0])
        let currentDates = Locked<[Date]>([
            Date(timeIntervalSinceReferenceDate: 65),
            Date(timeIntervalSinceReferenceDate: 66),
        ])
        let terminalWidth = Locked<Int?>(80)

        let statusLine = LiveStatusLine(
            levelProvider: {
                levels.withLock { $0.removeFirst() }
            },
            isInteractiveTerminal: { true },
            startTime: Date(timeIntervalSinceReferenceDate: 0),
            currentDate: {
                currentDates.withLock { $0.removeFirst() }
            },
            terminalWidthProvider: {
                terminalWidth.value
            },
            timerFactory: { _, handler in
                timer.handler = handler
                return timer
            },
            lineWriter: { line in
                renderedLines.withLock { $0.append(line) }
            },
            clearLineWriter: { rowCount in
                clearedRowCounts.withLock { $0.append(rowCount) }
            },
            cursorVisibilityWriter: { isVisible in
                cursorVisibility.withLock { $0.append(isVisible) }
            },
        )

        #expect(statusLine != nil)
        #expect(timer.resumeCallCount == 1)
        #expect(cursorVisibility.value == [false])

        timer.fire()
        terminalWidth.withLock { $0 = 20 }
        timer.fire()

        let output = renderedLines.value
        #expect(clearedRowCounts.value == [1, 2])
        #expect(output.count == 2)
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
    func `timer clears a single row when terminal widens and cursor line reflows`() {
        let timer = TestLiveStatusTimer()
        let clearedRowCounts = Locked<[Int]>([])
        let cursorVisibility = Locked<[Bool]>([])
        let levels = Locked<[Float]>([1.0, 0.0])
        let currentDates = Locked<[Date]>([
            Date(timeIntervalSinceReferenceDate: 65),
            Date(timeIntervalSinceReferenceDate: 66),
        ])
        let terminalWidth = Locked<Int?>(20)

        let statusLine = LiveStatusLine(
            levelProvider: {
                levels.withLock { $0.removeFirst() }
            },
            isInteractiveTerminal: { true },
            startTime: Date(timeIntervalSinceReferenceDate: 0),
            currentDate: {
                currentDates.withLock { $0.removeFirst() }
            },
            terminalWidthProvider: {
                terminalWidth.value
            },
            timerFactory: { _, handler in
                timer.handler = handler
                return timer
            },
            lineWriter: { _ in },
            clearLineWriter: { rowCount in
                clearedRowCounts.withLock { $0.append(rowCount) }
            },
            cursorVisibilityWriter: { isVisible in
                cursorVisibility.withLock { $0.append(isVisible) }
            },
        )

        #expect(statusLine != nil)

        timer.fire()
        terminalWidth.withLock { $0 = 80 }
        timer.fire()

        #expect(clearedRowCounts.value == [1, 1])
        #expect(cursorVisibility.value == [false])
    }

    @Test
    func `stop cancels timer clears line and suppresses further renders`() {
        let timer = TestLiveStatusTimer()
        let renderedLines = Locked<[String]>([])
        let clearedRowCounts = Locked<[Int]>([])
        let cursorVisibility = Locked<[Bool]>([])
        let finalMessages = Locked<[String]>([])
        let flushCount = Locked<Int>(0)

        let statusLine = LiveStatusLine(
            levelProvider: { 0.5 },
            isInteractiveTerminal: { true },
            terminalWidthProvider: { 20 },
            timerFactory: { _, handler in
                timer.handler = handler
                return timer
            },
            lineWriter: { line in
                renderedLines.withLock { $0.append(line) }
            },
            clearLineWriter: { rowCount in
                clearedRowCounts.withLock { $0.append(rowCount) }
            },
            cursorVisibilityWriter: { isVisible in
                cursorVisibility.withLock { $0.append(isVisible) }
            },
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
        #expect(clearedRowCounts.value == [1, 2])
        #expect(cursorVisibility.value == [false, true])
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
