import AVFoundation
import CoreAudio
import Foundation
import Synchronization
import Testing

@testable import scap

struct SystemAudioRecorderTests {
    @Test
    func `start and stop orchestrate capture sessions and writer`() async throws {
        let outputFormat = try TestAudioSupport.makeInterleavedStereoFormat(sampleRate: 48000)
        let tapSession = FakeProcessTapSession(tapFormat: outputFormat)
        let metrics = WriterMetrics()

        let recorder = SystemAudioRecorder(
            outputURL: TestAudioSupport.temporaryOutputURL("orchestration"),
            permissionChecker: FakePermissionChecker(status: .authorized),
            tapSession: tapSession,
            writerFactory: { _, _ in
                FakeAudioFileWriter(metrics: metrics)
            },
        )

        try await recorder.start()
        #expect(tapSession.prepareCallCount == 1)
        #expect(tapSession.startCallCount == 1)

        try await recorder.stop()
        #expect(tapSession.stopCallCount >= 1)
        #expect(tapSession.teardownCallCount >= 1)
        #expect(metrics.finishCount() == 1)
    }

    @Test
    func `system samples are ingested by writer`() async throws {
        let outputFormat = try TestAudioSupport.makeInterleavedStereoFormat(sampleRate: 48000)
        let tapSession = FakeProcessTapSession(tapFormat: outputFormat)
        let metrics = WriterMetrics()

        let recorder = SystemAudioRecorder(
            outputURL: TestAudioSupport.temporaryOutputURL("system"),
            permissionChecker: FakePermissionChecker(status: .authorized),
            tapSession: tapSession,
            writerFactory: { _, _ in
                FakeAudioFileWriter(metrics: metrics)
            },
        )

        try await recorder.start()
        tapSession.emitInterleavedSystemSamples([0.25, -0.25, 0.5, -0.5], channelCount: 2)

        try await recorder.stop()

        #expect(metrics.batchCount() >= 1)
    }

    @Test
    func `known system audio produces non-silent m4a output`() async throws {
        let outputURL = TestAudioSupport.temporaryOutputURL("known-system-audio")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let tapFormat = try TestAudioSupport.makeInterleavedStereoFormat(sampleRate: 48000)
        let tapSession = FakeProcessTapSession(tapFormat: tapFormat)
        let frameCount = 48000 / 2
        let knownSamples = TestAudioSupport.makeStereoSineSamples(
            sampleRate: tapFormat.sampleRate,
            frameCount: frameCount,
            frequency: 997,
            leftAmplitude: 0.75,
            rightAmplitude: 0.35,
        )

        let recorder = SystemAudioRecorder(
            outputURL: outputURL,
            permissionChecker: FakePermissionChecker(status: .authorized),
            tapSession: tapSession,
        )

        try await recorder.start()
        tapSession.emitInterleavedSystemSamples(
            knownSamples,
            channelCount: tapFormat.channelCount,
        )
        try await recorder.stop()

        let analysis = try TestAudioSupport.analyzeAudioFile(at: outputURL)

        #expect(analysis.sampleCount > frameCount)
        #expect(analysis.nonSilentSampleCount > analysis.sampleCount / 2)
        #expect(analysis.peak > 0.18)
        #expect(analysis.rms > 0.08)
    }

    @Test
    func `known system audio produces interleaved float32 stdout PCM`() async throws {
        let outputURL = TestAudioSupport.temporaryOutputURL(
            "known-stdout-pcm", pathExtension: "pcm",
        )
        let tapFormat = try TestAudioSupport.makeInterleavedStereoFormat(sampleRate: 48000)
        let tapSession = FakeProcessTapSession(tapFormat: tapFormat)
        let writtenData = Locked<Data>(Data())
        let flushCount = Locked<Int>(0)
        let knownSamples: [Float] = [0.25, -0.25, 0.5, -0.5, -0.125, 0.125]

        let recorder = SystemAudioRecorder(
            outputURL: outputURL,
            permissionChecker: FakePermissionChecker(status: .authorized),
            tapSession: tapSession,
            writerFactory: { _, _ in
                StdoutPCMWriter(
                    writeHandler: { buffer in
                        writtenData.withLock { $0.append(Data(buffer)) }
                        return nil
                    },
                    flushHandler: {
                        flushCount.withLock { $0 += 1 }
                        return nil
                    },
                )
            },
        )

        try await recorder.start()
        tapSession.emitInterleavedSystemSamples(
            knownSamples,
            channelCount: tapFormat.channelCount,
        )
        try await recorder.stop()

        #expect(flushCount.value == 1)
        #expect(writtenData.value == knownSamples.withUnsafeBytes { Data($0) })
    }

    @Test
    func `custom output format factory can normalize stdout PCM to 48kHz stereo`() async throws {
        guard
            let tapFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 44100,
                channels: 1,
                interleaved: true,
            ),
            let expectedOutputFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 48000,
                channels: 2,
                interleaved: true,
            )
        else {
            Issue.record("Failed to create mono/stereo formats.")
            return
        }

        let tapSession = FakeProcessTapSession(tapFormat: tapFormat)
        let capturedOutputFormat = Locked<OutputFormatSummary?>(nil)
        let recorder = SystemAudioRecorder(
            outputURL: TestAudioSupport.temporaryOutputURL(
                "stdout-normalized", pathExtension: "pcm",
            ),
            permissionChecker: FakePermissionChecker(status: .authorized),
            tapSession: tapSession,
            writerFactory: { _, outputFormat in
                capturedOutputFormat.set(
                    OutputFormatSummary(
                        sampleRate: outputFormat.sampleRate,
                        channelCount: outputFormat.channelCount,
                    ),
                )
                return FakeAudioFileWriter(metrics: WriterMetrics())
            },
            outputFormatFactory: { _ in expectedOutputFormat },
        )

        try await recorder.start()
        try await recorder.stop()

        #expect(capturedOutputFormat.value?.sampleRate == 48000)
        #expect(capturedOutputFormat.value?.channelCount == 2)
    }

    @Test
    func `writer is discarded when start fails after writer creation`() async throws {
        let outputFormat = try TestAudioSupport.makeInterleavedStereoFormat(sampleRate: 48000)
        let tapSession = FakeProcessTapSession(
            tapFormat: outputFormat,
            startError: RuntimeError("Injected start failure."),
        )
        let metrics = WriterMetrics()

        let recorder = SystemAudioRecorder(
            outputURL: TestAudioSupport.temporaryOutputURL("start-failure"),
            permissionChecker: FakePermissionChecker(status: .authorized),
            tapSession: tapSession,
            writerFactory: { _, _ in
                FakeAudioFileWriter(metrics: metrics)
            },
        )

        await #expect(throws: Error.self) {
            try await recorder.start()
        }
        #expect(metrics.discardCount() == 1)
        #expect(metrics.finishCount() == 0)
    }

    @Test
    func `stop surfaces tap stop errors after finishing the writer`() async throws {
        let outputFormat = try TestAudioSupport.makeInterleavedStereoFormat(sampleRate: 48000)
        let stopError = RuntimeError("Injected stop failure.")
        let tapSession = FakeProcessTapSession(tapFormat: outputFormat, stopError: stopError)
        let metrics = WriterMetrics()

        let recorder = SystemAudioRecorder(
            outputURL: TestAudioSupport.temporaryOutputURL("stop-failure"),
            permissionChecker: FakePermissionChecker(status: .authorized),
            tapSession: tapSession,
            writerFactory: { _, _ in
                FakeAudioFileWriter(metrics: metrics)
            },
        )

        try await recorder.start()

        await #expect(throws: RuntimeError.self) {
            try await recorder.stop()
        }
        #expect(metrics.finishCount() == 1)
        #expect(tapSession.teardownCallCount >= 1)
    }

    @Test
    func `stop surfaces writer finish errors when tap stop succeeds`() async throws {
        let outputFormat = try TestAudioSupport.makeInterleavedStereoFormat(sampleRate: 48000)
        let tapSession = FakeProcessTapSession(tapFormat: outputFormat)
        let finishError = RuntimeError("Injected writer finish failure.")

        let recorder = SystemAudioRecorder(
            outputURL: TestAudioSupport.temporaryOutputURL("writer-finish-failure"),
            permissionChecker: FakePermissionChecker(status: .authorized),
            tapSession: tapSession,
            writerFactory: { _, _ in
                FakeAudioFileWriter(metrics: WriterMetrics(), finishError: finishError)
            },
        )

        try await recorder.start()

        await #expect(throws: RuntimeError.self) {
            try await recorder.stop()
        }
        #expect(tapSession.teardownCallCount >= 1)
    }

    @Test
    func `stop before start is a no-op for the tap session`() async throws {
        let outputFormat = try TestAudioSupport.makeInterleavedStereoFormat(sampleRate: 48000)
        let tapSession = FakeProcessTapSession(tapFormat: outputFormat)
        let recorder = SystemAudioRecorder(
            outputURL: TestAudioSupport.temporaryOutputURL("stop-before-start"),
            permissionChecker: FakePermissionChecker(status: .authorized),
            tapSession: tapSession,
            writerFactory: { _, _ in
                FakeAudioFileWriter(metrics: WriterMetrics())
            },
        )

        try await recorder.stop()

        #expect(tapSession.stopCallCount == 0)
        #expect(tapSession.teardownCallCount == 0)
    }

    @Test
    func `stop prefers tap stop errors when stop and writer finish both fail`() async throws {
        let outputFormat = try TestAudioSupport.makeInterleavedStereoFormat(sampleRate: 48000)
        let stopError = RuntimeError("Injected stop failure.")
        let finishError = RuntimeError("Injected writer finish failure.")
        let tapSession = FakeProcessTapSession(
            tapFormat: outputFormat,
            stopError: stopError,
        )

        let recorder = SystemAudioRecorder(
            outputURL: TestAudioSupport.temporaryOutputURL("stop-priority-failure"),
            permissionChecker: FakePermissionChecker(status: .authorized),
            tapSession: tapSession,
            writerFactory: { _, _ in
                FakeAudioFileWriter(metrics: WriterMetrics(), finishError: finishError)
            },
        )

        try await recorder.start()

        let thrownError = await #expect(throws: Error.self) {
            try await recorder.stop()
        }
        #expect(thrownError != nil)
        #expect(
            try ConsoleOutput.userFacingErrorDescription(#require(thrownError))
                == "Injected stop failure.",
        )
        #expect(tapSession.teardownCallCount >= 1)
    }

    @Test
    func `queued audio callbacks are processed before writer is finalized on stop`() async throws {
        let outputFormat = try TestAudioSupport.makeInterleavedStereoFormat(sampleRate: 48000)
        let tapSession = FakeProcessTapSession(tapFormat: outputFormat)
        let metrics = WriterMetrics()

        let recorder = SystemAudioRecorder(
            outputURL: TestAudioSupport.temporaryOutputURL("stop-drain"),
            permissionChecker: FakePermissionChecker(status: .authorized),
            tapSession: tapSession,
            writerFactory: { _, _ in
                FakeAudioFileWriter(metrics: metrics)
            },
        )

        try await recorder.start()
        tapSession.emitInterleavedSystemSamples([0.5, -0.5, 0.25, -0.25], channelCount: 2)
        try await recorder.stop()

        #expect(metrics.batchCount() >= 1)
        #expect(metrics.finishCount() == 1)
    }

    @Test
    func `writer is finalized when recorder is deinitialized without stop`() async throws {
        let outputFormat = try TestAudioSupport.makeInterleavedStereoFormat(sampleRate: 48000)
        let tapSession = FakeProcessTapSession(tapFormat: outputFormat)
        let metrics = WriterMetrics()

        var recorder: SystemAudioRecorder? = SystemAudioRecorder(
            outputURL: TestAudioSupport.temporaryOutputURL("deinit-finalize"),
            permissionChecker: FakePermissionChecker(status: .authorized),
            tapSession: tapSession,
            writerFactory: { _, _ in
                FakeAudioFileWriter(metrics: metrics)
            },
        )

        try await recorder?.start()
        recorder = nil

        // isolated deinit runs on the actor's executor; yield to let it complete.
        try await Task.sleep(for: .milliseconds(50))

        #expect(metrics.finishCount() == 1)
    }

    @Test
    func `denied system audio permission fails before tap setup`() async throws {
        let outputFormat = try TestAudioSupport.makeInterleavedStereoFormat(sampleRate: 48000)
        let tapSession = FakeProcessTapSession(tapFormat: outputFormat)
        let metrics = WriterMetrics()

        let recorder = SystemAudioRecorder(
            outputURL: TestAudioSupport.temporaryOutputURL("permission-denied"),
            permissionChecker: FakePermissionChecker(status: .denied),
            tapSession: tapSession,
            writerFactory: { _, _ in
                FakeAudioFileWriter(metrics: metrics)
            },
        )

        await #expect(throws: Error.self) {
            try await recorder.start()
        }
        #expect(tapSession.prepareCallCount == 0)
        #expect(tapSession.startCallCount == 0)
        #expect(metrics.finishCount() == 0)
    }
}

private struct FakePermissionChecker: SystemAudioRecordingPermissionChecking {
    let status: SystemAudioRecordingPermissionStatus

    func preflightStatus() -> SystemAudioRecordingPermissionStatus {
        status
    }
}

private final class FakeProcessTapSession: ProcessTapSession, Sendable {
    private let tapFormat: AVAudioFormat
    private let startError: (any Error)?
    private let stopError: (any Error)?
    private nonisolated(unsafe) var processTapHandler: AudioBufferInputHandler?
    private nonisolated(unsafe) var callbackQueue: DispatchQueue?

    private let _prepareCallCount = Locked<Int>(0)
    private let _startCallCount = Locked<Int>(0)
    private let _stopCallCount = Locked<Int>(0)
    private let _teardownCallCount = Locked<Int>(0)

    var prepareCallCount: Int {
        _prepareCallCount.value
    }

    var startCallCount: Int {
        _startCallCount.value
    }

    var stopCallCount: Int {
        _stopCallCount.value
    }

    var teardownCallCount: Int {
        _teardownCallCount.value
    }

    init(
        tapFormat: AVAudioFormat,
        startError: (any Error)? = nil,
        stopError: (any Error)? = nil,
    ) {
        self.tapFormat = tapFormat
        self.startError = startError
        self.stopError = stopError
    }

    func prepare(excludingProcessObjectID _: AudioObjectID?) throws {
        _prepareCallCount.withLock { $0 += 1 }
    }

    func readTapFormat() throws -> AVAudioFormat {
        tapFormat
    }

    func start(
        callbackQueue: DispatchQueue,
        inputHandler: @escaping AudioBufferInputHandler,
    ) throws {
        _startCallCount.withLock { $0 += 1 }
        if let startError {
            throw startError
        }
        self.callbackQueue = callbackQueue
        processTapHandler = inputHandler
    }

    func stop() throws {
        _stopCallCount.withLock { $0 += 1 }
        if let stopError { throw stopError }
    }

    func teardown() {
        _teardownCallCount.withLock { $0 += 1 }
        callbackQueue = nil
        processTapHandler = nil
    }

    func emitInterleavedSystemSamples(_ samples: [Float], channelCount: UInt32) {
        guard let processTapHandler, let callbackQueue else { return }

        let floatPointer = UnsafeMutablePointer<Float>.allocate(capacity: samples.count)
        floatPointer.initialize(from: samples, count: samples.count)
        defer {
            floatPointer.deinitialize(count: samples.count)
            floatPointer.deallocate()
        }

        let byteCount = UInt32(samples.count * MemoryLayout<Float>.size)
        var audioBufferList = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(
                mNumberChannels: channelCount,
                mDataByteSize: byteCount,
                mData: UnsafeMutableRawPointer(floatPointer),
            ),
        )
        callbackQueue.sync {
            withUnsafePointer(to: &audioBufferList) { pointer in
                processTapHandler(pointer)
            }
        }
    }
}

private final class WriterMetrics: Sendable {
    private struct Snapshot {
        var batchCount = 0
        var finishCount = 0
        var discardCount = 0
    }

    private let state = Mutex(Snapshot())

    func recordBatch() {
        state.withLock { snapshot in
            snapshot.batchCount += 1
        }
    }

    func recordFinish() {
        state.withLock { snapshot in
            snapshot.finishCount += 1
        }
    }

    func recordDiscard() {
        state.withLock { snapshot in
            snapshot.discardCount += 1
        }
    }

    func batchCount() -> Int {
        state.withLock { $0.batchCount }
    }

    func finishCount() -> Int {
        state.withLock { $0.finishCount }
    }

    func discardCount() -> Int {
        state.withLock { $0.discardCount }
    }
}

private final class FakeAudioFileWriter: AudioFileWriting {
    private let metrics: WriterMetrics
    private let finishError: Error?

    init(metrics: WriterMetrics, finishError: Error? = nil) {
        self.metrics = metrics
        self.finishError = finishError
    }

    func write(samples _: [Float]) {
        metrics.recordBatch()
    }

    func finish() throws {
        metrics.recordFinish()
        if let finishError { throw finishError }
    }

    func discard() {
        metrics.recordDiscard()
    }
}

private struct OutputFormatSummary {
    let sampleRate: Double
    let channelCount: AVAudioChannelCount
}
