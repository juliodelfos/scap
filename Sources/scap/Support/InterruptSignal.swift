import Foundation
import Synchronization

protocol TerminationSignalMonitoring {
    func wait() async
}

private func interruptSignalNoOpHandler(_: Int32) {}

enum InterruptSignal {
    private static let handlerState = Mutex(HandlerState())

    static func makeMonitor() -> any TerminationSignalMonitoring {
        Monitor()
    }

    private final class Monitor: TerminationSignalMonitoring {
        private static let handledSignals: [Int32] = [SIGINT, SIGHUP, SIGTERM]
        private let stream: AsyncStream<Void>

        init() {
            Self.acquireSignalHandlers()
            stream = Self.makeTerminationSignalStream()
        }

        deinit {
            Self.releaseSignalHandlers()
        }

        func wait() async {
            for await _ in stream {
                return
            }
        }

        private static func makeTerminationSignalStream() -> AsyncStream<Void> {
            AsyncStream { continuation in
                let queue = DispatchQueue(label: "scap.termination-signal")
                let sigintSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: queue)
                let sighupSource = DispatchSource.makeSignalSource(signal: SIGHUP, queue: queue)
                let sigtermSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: queue)
                var emitted = false

                let emitOnce: () -> Void = {
                    guard !emitted else { return }
                    emitted = true
                    continuation.yield(())
                    continuation.finish()
                    sigintSource.cancel()
                    sighupSource.cancel()
                    sigtermSource.cancel()
                }

                sigintSource.setEventHandler(handler: emitOnce)
                sighupSource.setEventHandler(handler: emitOnce)
                sigtermSource.setEventHandler(handler: emitOnce)

                continuation.onTermination = { _ in
                    sigintSource.cancel()
                    sighupSource.cancel()
                    sigtermSource.cancel()
                }
                sigintSource.resume()
                sighupSource.resume()
                sigtermSource.resume()
            }
        }

        private static func acquireSignalHandlers() {
            InterruptSignal.handlerState.withLock { state in
                if state.activeMonitorCount == 0 {
                    state.previousHandlers = handledSignals.map { signalNumber in
                        SignalHandlerState(
                            signalNumber: signalNumber,
                            previousHandler: signal(signalNumber, interruptSignalNoOpHandler),
                        )
                    }
                }

                state.activeMonitorCount += 1
            }
        }

        private static func releaseSignalHandlers() {
            InterruptSignal.handlerState.withLock { state in
                guard state.activeMonitorCount > 0 else { return }

                state.activeMonitorCount -= 1
                guard state.activeMonitorCount == 0 else { return }

                for handlerState in state.previousHandlers {
                    restoreSignalHandlerIfOwned(
                        handlerState.signalNumber,
                        previous: handlerState.previousHandler,
                    )
                }
                state.previousHandlers.removeAll(keepingCapacity: true)
            }
        }

        private static func restoreSignalHandlerIfOwned(
            _ signalNumber: Int32,
            previous: StoredSignalHandler,
        ) {
            let currentHandler = signal(signalNumber, interruptSignalNoOpHandler)
            guard !sameSignalHandler(currentHandler, SIG_ERR) else { return }

            if sameSignalHandler(currentHandler, interruptSignalNoOpHandler) {
                signal(signalNumber, previous)
            } else {
                signal(signalNumber, currentHandler)
            }
        }

        private static func sameSignalHandler(_ lhs: sig_t?, _ rhs: sig_t?) -> Bool {
            unsafeBitCast(lhs, to: Int.self) == unsafeBitCast(rhs, to: Int.self)
        }
    }

    private struct HandlerState {
        var activeMonitorCount = 0
        var previousHandlers: [SignalHandlerState] = []
    }

    private struct SignalHandlerState {
        let signalNumber: Int32
        let previousHandler: StoredSignalHandler
    }
}

private typealias StoredSignalHandler = sig_t?
