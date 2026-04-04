import AVFoundation
import CoreAudio
import Foundation
import Synchronization

protocol AudioRecording: AnyObject {
    func start() async throws
    func stop() async throws
    func takePeakLevel() -> Float
}

actor SystemAudioRecorder: AudioRecording {
    typealias WriterFactory =
        @Sendable (_ outputURL: URL, _ outputFormat: AVAudioFormat) throws -> any AudioFileWriting
    typealias OutputFormatFactory = @Sendable (_ tapFormat: AVAudioFormat) throws -> AVAudioFormat

    private static func makeDefaultWriter(outputURL: URL, outputFormat: AVAudioFormat) throws
        -> any AudioFileWriting
    {
        try AudioFileWriter(outputURL: outputURL, outputFormat: outputFormat)
    }

    private let callbackQueue = DispatchSerialQueue(
        label: "scap.process-tap-io", qos: .userInitiated,
    )

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        callbackQueue.asUnownedSerialExecutor()
    }

    private let outputURL: URL
    private let sampleConverter: SampleConverter
    private let permissionChecker: any SystemAudioRecordingPermissionChecking
    private let tapSession: any ProcessTapSession
    private let writerFactory: WriterFactory
    private let outputFormatFactory: OutputFormatFactory

    private var tapFormat: AVAudioFormat?
    private var outputFormat: AVAudioFormat?
    private var writer: (any AudioFileWriting)?
    private var isRunning = false
    /// Mutex because takePeakLevel() is nonisolated (called from a sync timer callback).
    private let peakLevel = Mutex<Float>(0)

    init(
        outputURL: URL,
        sampleConverter: SampleConverter = SampleConverter(),
        permissionChecker: sending any SystemAudioRecordingPermissionChecking =
            SystemAudioRecordingPermissionChecker(),
        tapSession: any ProcessTapSession = CoreAudioProcessTapSession(),
        writerFactory: @escaping WriterFactory = SystemAudioRecorder.makeDefaultWriter,
        outputFormatFactory: @escaping OutputFormatFactory = SystemAudioRecorder.makeTapOutputFormat,
    ) {
        self.outputURL = outputURL
        self.sampleConverter = sampleConverter
        self.permissionChecker = permissionChecker
        self.tapSession = tapSession
        self.writerFactory = writerFactory
        self.outputFormatFactory = outputFormatFactory
    }

    isolated deinit {
        try? tapSession.stop()
        try? writer?.finish()
        sampleConverter.reset()
        tapSession.teardown()
    }

    func start() throws {
        guard !isRunning else { return }
        try ensurePermissionIsAvailable()

        do {
            try tapSession.prepare(excludingProcessObjectID: currentProcessObjectID())
            let tapFormat = try tapSession.readTapFormat()
            let outputFormat = try outputFormatFactory(tapFormat)
            let writer = try writerFactory(outputURL, outputFormat)

            self.tapFormat = tapFormat
            self.outputFormat = outputFormat
            self.writer = writer
            peakLevel.withLock { $0 = 0 }
            isRunning = true

            try tapSession.start(callbackQueue: callbackQueue) { [weak self] inputData in
                guard let self, let inputData else { return }
                // Safety: Core Audio invokes this callback on callbackQueue, so we can
                // treat inputData as actor-isolated for the duration of this call.
                nonisolated(unsafe) let unsafeInputData: UnsafePointer<AudioBufferList> = inputData
                assumeIsolated { isolated in
                    isolated.handleSystemInputData(unsafeInputData)
                }
            }
        } catch {
            try? tapSession.stop()
            isRunning = false
            let writer = writer
            tapFormat = nil
            outputFormat = nil
            self.writer = nil
            writer?.discard()
            sampleConverter.reset()
            tapSession.teardown()
            throw error
        }
    }

    func stop() async throws {
        guard isRunning else { return }

        var firstError: Error?
        do {
            try tapSession.stop()
        } catch {
            firstError = error
        }

        // Let pending audio callbacks on callbackQueue complete before finalizing.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            callbackQueue.async { continuation.resume() }
        }

        isRunning = false
        let writer = writer
        tapFormat = nil
        outputFormat = nil
        self.writer = nil

        var writerError: Error?
        do {
            try writer?.finish()
        } catch {
            writerError = error
        }

        sampleConverter.reset()
        tapSession.teardown()

        if let firstError { throw firstError }
        if let writerError { throw writerError }
    }

    nonisolated func takePeakLevel() -> Float {
        peakLevel.withLock {
            let peak = min(max($0, 0), 1)
            $0 = 0
            return peak
        }
    }

    private static func makeTapOutputFormat(from tapFormat: AVAudioFormat) throws -> AVAudioFormat {
        let channelCount = max(AVAudioChannelCount(1), tapFormat.channelCount)
        guard
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: tapFormat.sampleRate,
                channels: channelCount,
                interleaved: true,
            )
        else {
            throw RuntimeError("Failed to create output format.", source: "SystemAudioRecorder")
        }
        return format
    }

    private func handleSystemInputData(_ inputData: UnsafePointer<AudioBufferList>) {
        guard isRunning,
            let tapFormat,
            let outputFormat,
            let writer
        else { return }

        guard
            let samples = extractInterleavedFloatSamples(
                from: inputData,
                sourceFormat: tapFormat,
                outputFormat: outputFormat,
            ),
            !samples.isEmpty
        else {
            return
        }
        recordPeakLevel(samples: samples)
        writer.write(samples: samples)
    }

    private func extractInterleavedFloatSamples(
        from inputData: UnsafePointer<AudioBufferList>,
        sourceFormat: AVAudioFormat,
        outputFormat: AVAudioFormat,
    ) -> [Float]? {
        let frameCount = sourceFormat.framesAvailable(in: inputData)
        guard frameCount > 0 else { return nil }

        guard
            let sourceBuffer = AVAudioPCMBuffer(
                pcmFormat: sourceFormat,
                frameCapacity: AVAudioFrameCount(frameCount),
            )
        else {
            return nil
        }
        sourceBuffer.frameLength = AVAudioFrameCount(frameCount)

        let sourceBuffers = UnsafeMutableAudioBufferListPointer(
            UnsafeMutablePointer(mutating: inputData),
        )
        let destinationBuffers = UnsafeMutableAudioBufferListPointer(
            sourceBuffer.mutableAudioBufferList,
        )
        guard !sourceBuffers.isEmpty, !destinationBuffers.isEmpty else { return nil }

        if sourceFormat.isInterleaved {
            sourceBuffers.copyInterleavedAudio(to: destinationBuffers)
        } else {
            sourceBuffers.copyNonInterleavedAudio(to: destinationBuffers)
        }

        return sampleConverter.convertToInterleavedFloatSamples(
            sourceBuffer, outputFormat: outputFormat,
        )
    }

    private func currentProcessObjectID() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain,
        )
        var pid = getpid()
        var processObjectID: AudioObjectID = kAudioObjectUnknown
        var propertySize = UInt32(MemoryLayout<AudioObjectID>.size)

        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            UInt32(MemoryLayout<pid_t>.size),
            &pid,
            &propertySize,
            &processObjectID,
        )
        guard status == noErr, processObjectID.isValid else { return nil }
        return processObjectID
    }

    private func ensurePermissionIsAvailable() throws {
        let permissionStatus = permissionChecker.preflightStatus()
        guard permissionStatus != .denied else {
            throw RuntimeError(
                """
                System audio recording access is denied. Enable `System Audio Recording` \
                for the terminal app in `System Settings > Privacy & Security`.
                """,
                source: "SystemAudioRecorder",
            )
        }
    }

    private func recordPeakLevel(samples: [Float]) {
        let peak = samples.lazy.map { abs($0) }.max() ?? 0
        peakLevel.withLock { $0 = max($0, peak) }
    }
}
