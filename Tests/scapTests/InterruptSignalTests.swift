import Darwin
import Synchronization
import Testing

@testable import scap

struct InterruptSignalTests {
    @Test
    func `monitor restores previous handler when it still owns the signal`() {
        withSignalTestLock {
            let original = signal(SIGINT, testInterruptHandlerA)
            defer {
                _ = signal(SIGINT, original)
            }

            do {
                let monitor = InterruptSignal.makeMonitor()
                _ = monitor
                let currentHandler = signal(SIGINT, testInterruptHandlerA)
                #expect(
                    signalHandlerEquals(currentHandler, testInterruptHandlerAReference) == false,
                )
            }

            let restoredHandler = signal(SIGINT, testInterruptHandlerA)
            #expect(signalHandlerEquals(restoredHandler, testInterruptHandlerAReference))
        }
    }

    @Test
    func `monitor leaves replacement handler installed when ownership changed`() {
        withSignalTestLock {
            let original = signal(SIGINT, testInterruptHandlerA)
            defer {
                _ = signal(SIGINT, original)
            }

            do {
                let monitor = InterruptSignal.makeMonitor()
                _ = monitor
                _ = signal(SIGINT, testInterruptHandlerB)
            }

            let remainingHandler = signal(SIGINT, testInterruptHandlerA)
            #expect(signalHandlerEquals(remainingHandler, testInterruptHandlerBReference))
        }
    }
}

private let interruptSignalTestLock = Mutex(())

private func withSignalTestLock(_ body: () -> Void) {
    interruptSignalTestLock.withLock { _ in
        body()
    }
}

private func signalHandlerEquals(_ lhs: sig_t?, _ rhs: sig_t?) -> Bool {
    unsafeBitCast(lhs, to: Int.self) == unsafeBitCast(rhs, to: Int.self)
}

private func testInterruptHandlerA(_: Int32) {}

private func testInterruptHandlerB(_: Int32) {}

private let testInterruptHandlerAReference: sig_t? = testInterruptHandlerA
private let testInterruptHandlerBReference: sig_t? = testInterruptHandlerB
