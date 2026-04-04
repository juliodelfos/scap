import Foundation

protocol StatusLineControlling {
    func stop(finalMessage: String?)
}

struct CaptureCommand {
    typealias RecorderFactory = @Sendable () -> any AudioRecording
    typealias StatusLineFactory = @Sendable (@escaping () -> Float) -> (any StatusLineControlling)?
    typealias SignalMonitorFactory = @Sendable () -> any TerminationSignalMonitoring
    typealias CompletionHandler = @Sendable (URL) -> Void

    private let outputURL: URL?
    private let recorderFactory: RecorderFactory
    private let statusLineFactory: StatusLineFactory
    private let signalMonitorFactory: SignalMonitorFactory
    private let completionHandler: CompletionHandler?

    init(
        outputURL: URL? = nil,
        recorderFactory: @escaping RecorderFactory,
        statusLineFactory: @escaping StatusLineFactory = { LiveStatusLine(levelProvider: $0) },
        signalMonitorFactory: @escaping SignalMonitorFactory = InterruptSignal.makeMonitor,
        completionHandler: CompletionHandler? = ConsoleOutput.reportRecordingSaved,
    ) {
        self.outputURL = outputURL
        self.recorderFactory = recorderFactory
        self.statusLineFactory = statusLineFactory
        self.signalMonitorFactory = signalMonitorFactory
        self.completionHandler = completionHandler
    }

    func run() async throws {
        if let outputURL {
            try ensureOutputDirectoryExists(for: outputURL)
        }

        let signalMonitor = signalMonitorFactory()
        let recorder = recorderFactory()
        try await recorder.start()

        let statusLine = statusLineFactory {
            recorder.takePeakLevel()
        }

        await signalMonitor.wait()
        do {
            try await recorder.stop()
        } catch {
            statusLine?.stop(finalMessage: nil)
            throw error
        }
        statusLine?.stop(finalMessage: nil)
        if let outputURL {
            completionHandler?(outputURL)
        }
    }

    private func ensureOutputDirectoryExists(for url: URL) throws {
        let outputDirectoryURL = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: outputDirectoryURL,
                withIntermediateDirectories: true,
            )
        } catch {
            throw RuntimeError(
                "Failed to create output directory at \(outputDirectoryURL.path): \(error)",
                source: "CaptureCommand",
            )
        }
    }
}
