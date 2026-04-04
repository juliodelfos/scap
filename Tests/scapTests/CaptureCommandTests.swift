import Foundation
import Synchronization
import Testing

@testable import scap

struct CaptureCommandTests {
    @Test
    func `signal monitoring is armed before recording starts`() async throws {
        let state = CaptureCommandTestState()
        let outputURL = TestAudioSupport.temporaryOutputURL("capture-command")

        let command = CaptureCommand(
            outputURL: outputURL,
            recorderFactory: {
                state.recordRecorderStart()
                return FakeAudioRecorder(
                    startHandler: {
                        state.recordRecorderDidStart()
                    },
                    stopHandler: {
                        state.recordRecorderDidStop()
                    },
                )
            },
            statusLineFactory: { _ in nil },
            signalMonitorFactory: {
                FakeTerminationSignalMonitor(
                    onCreate: {
                        state.recordMonitorCreated()
                    },
                    onWait: {
                        state.recordMonitorWaited()
                    },
                )
            },
            completionHandler: nil,
        )

        try await command.run()

        #expect(state.monitorCreatedBeforeRecorderStart)
        #expect(state.recorderStopped)
        #expect(state.monitorWaited)
    }

    @Test
    func `completion handler receives the output URL after a successful run`() async throws {
        let outputURL = TestAudioSupport.temporaryOutputURL("capture-command-complete")
        let completedURL = Locked<URL?>(nil)

        let command = CaptureCommand(
            outputURL: outputURL,
            recorderFactory: {
                FakeAudioRecorder(startHandler: {}, stopHandler: {})
            },
            statusLineFactory: { _ in nil },
            signalMonitorFactory: {
                FakeTerminationSignalMonitor(onCreate: {}, onWait: {})
            },
            completionHandler: { completedURL.set($0) },
        )

        try await command.run()

        #expect(completedURL.value == outputURL)
    }

    @Test
    func `successful runs stop the status line exactly once without a final message`() async throws
    {
        let outputURL = TestAudioSupport.temporaryOutputURL("capture-command-status-line-success")
        let statusLine = FakeStatusLine()

        let command = CaptureCommand(
            outputURL: outputURL,
            recorderFactory: {
                FakeAudioRecorder(startHandler: {}, stopHandler: {})
            },
            statusLineFactory: { _ in statusLine },
            signalMonitorFactory: {
                FakeTerminationSignalMonitor(onCreate: {}, onWait: {})
            },
            completionHandler: nil,
        )

        try await command.run()

        #expect(statusLine.stopCallCount == 1)
        #expect(statusLine.finalMessages == [nil])
    }

    @Test
    func `successful runs stop the status line before reporting completion`() async throws {
        let outputURL = TestAudioSupport.temporaryOutputURL("capture-command-status-line-order")
        let statusLine = FakeStatusLine()
        let events = Locked<[String]>([])

        let command = CaptureCommand(
            outputURL: outputURL,
            recorderFactory: {
                FakeAudioRecorder(startHandler: {}, stopHandler: {})
            },
            statusLineFactory: { _ in
                statusLine.setOnStop {
                    events.withLock { $0.append("status-stop") }
                }
                return statusLine
            },
            signalMonitorFactory: {
                FakeTerminationSignalMonitor(onCreate: {}, onWait: {})
            },
            completionHandler: { _ in
                events.withLock { $0.append("completion") }
            },
        )

        try await command.run()

        #expect(events.value == ["status-stop", "completion"])
    }

    @Test
    func `output directory creation failure is surfaced as a runtime error`() async {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("capture-command-failure-\(UUID().uuidString)")
        let blockingPathURL = rootURL.appendingPathComponent("not-a-directory")
        let outputURL = blockingPathURL.appendingPathComponent("capture.m4a")

        try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: blockingPathURL.path, contents: Data())

        let command = CaptureCommand(
            outputURL: outputURL,
            recorderFactory: {
                Issue.record("recorder should not be created when output directory setup fails")
                return FakeAudioRecorder(startHandler: {}, stopHandler: {})
            },
            statusLineFactory: { _ in nil },
            signalMonitorFactory: {
                Issue.record(
                    "signal monitor should not be created when output directory setup fails",
                )
                return FakeTerminationSignalMonitor(onCreate: {}, onWait: {})
            },
            completionHandler: nil,
        )

        await #expect(throws: RuntimeError.self) {
            try await command.run()
        }
    }

    @Test
    func `start failure does not create a status line or call completion`() async {
        let outputURL = TestAudioSupport.temporaryOutputURL("capture-command-start-failure")
        let completionCalls = Locked<Int>(0)
        let statusLineCalls = Locked<Int>(0)

        let command = CaptureCommand(
            outputURL: outputURL,
            recorderFactory: {
                FakeAudioRecorder(
                    startError: RuntimeError("Injected start failure."),
                    startHandler: {},
                    stopHandler: {},
                )
            },
            statusLineFactory: { _ in
                statusLineCalls.withLock { $0 += 1 }
                return FakeStatusLine()
            },
            signalMonitorFactory: {
                FakeTerminationSignalMonitor(onCreate: {}, onWait: {})
            },
            completionHandler: { _ in
                completionCalls.withLock { $0 += 1 }
            },
        )

        await #expect(throws: RuntimeError.self) {
            try await command.run()
        }
        #expect(statusLineCalls.value == 0)
        #expect(completionCalls.value == 0)
    }

    @Test
    func `stop failure still stops the status line and suppresses completion`() async {
        let outputURL = TestAudioSupport.temporaryOutputURL("capture-command-stop-failure")
        let completionCalls = Locked<Int>(0)
        let statusLine = FakeStatusLine()

        let command = CaptureCommand(
            outputURL: outputURL,
            recorderFactory: {
                FakeAudioRecorder(
                    startHandler: {},
                    stopHandler: {},
                    stopError: RuntimeError("Injected stop failure."),
                )
            },
            statusLineFactory: { _ in statusLine },
            signalMonitorFactory: {
                FakeTerminationSignalMonitor(onCreate: {}, onWait: {})
            },
            completionHandler: { _ in
                completionCalls.withLock { $0 += 1 }
            },
        )

        await #expect(throws: RuntimeError.self) {
            try await command.run()
        }
        #expect(statusLine.stopCallCount == 1)
        #expect(completionCalls.value == 0)
    }
}

private final class CaptureCommandTestState: Sendable {
    private struct State {
        var monitorCreated = false
        var recorderStarted = false
        var monitorCreatedBeforeRecorderStart = false
        var recorderStopped = false
        var monitorWaited = false
    }

    private let state = Mutex(State())

    var monitorCreatedBeforeRecorderStart: Bool {
        state.withLock { $0.monitorCreatedBeforeRecorderStart }
    }

    var recorderStopped: Bool {
        state.withLock { $0.recorderStopped }
    }

    var monitorWaited: Bool {
        state.withLock { $0.monitorWaited }
    }

    func recordMonitorCreated() {
        state.withLock {
            $0.monitorCreated = true
            $0.monitorCreatedBeforeRecorderStart = !$0.recorderStarted
        }
    }

    func recordRecorderStart() {}

    func recordRecorderDidStart() {
        state.withLock { $0.recorderStarted = true }
    }

    func recordRecorderDidStop() {
        state.withLock { $0.recorderStopped = true }
    }

    func recordMonitorWaited() {
        state.withLock { $0.monitorWaited = true }
    }
}

private final class FakeTerminationSignalMonitor: TerminationSignalMonitoring {
    private let onCreate: @Sendable () -> Void
    private let onWait: @Sendable () -> Void

    init(onCreate: @escaping @Sendable () -> Void, onWait: @escaping @Sendable () -> Void) {
        self.onCreate = onCreate
        self.onWait = onWait
        onCreate()
    }

    func wait() async {
        onWait()
    }
}

private final class FakeAudioRecorder: AudioRecording {
    private let startError: Error?
    private let startHandler: @Sendable () -> Void
    private let stopHandler: @Sendable () -> Void
    private let stopError: Error?

    init(
        startError: Error? = nil,
        startHandler: @escaping @Sendable () -> Void,
        stopHandler: @escaping @Sendable () -> Void,
        stopError: Error? = nil,
    ) {
        self.startError = startError
        self.startHandler = startHandler
        self.stopHandler = stopHandler
        self.stopError = stopError
    }

    func start() throws {
        if let startError { throw startError }
        startHandler()
    }

    func stop() throws {
        stopHandler()
        if let stopError { throw stopError }
    }

    func takePeakLevel() -> Float {
        0
    }
}

private final class FakeStatusLine: StatusLineControlling, Sendable {
    private struct State {
        var stopCallCount = 0
        var finalMessages: [String?] = []
    }

    private let state = Mutex(State())
    private let onStop = Mutex<(@Sendable () -> Void)?>(nil)

    var stopCallCount: Int {
        state.withLock { $0.stopCallCount }
    }

    var finalMessages: [String?] {
        state.withLock { $0.finalMessages }
    }

    func setOnStop(_ handler: @escaping @Sendable () -> Void) {
        onStop.withLock { $0 = handler }
    }

    func stop(finalMessage: String?) {
        state.withLock {
            $0.stopCallCount += 1
            $0.finalMessages.append(finalMessage)
        }
        onStop.withLock { $0 }?()
    }
}
