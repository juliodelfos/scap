import AVFoundation
import Foundation
import Synchronization

protocol AudioFileWriting: AnyObject {
    func write(samples: [Float])
    func finish() throws
    func discard()
}

final class StdoutPCMWriter: AudioFileWriting {
    typealias WriteHandler = @Sendable (UnsafeRawBufferPointer) -> Error?
    typealias FlushHandler = @Sendable () -> Error?
    typealias FailureHandler = @Sendable (Error) -> Void

    private let stateLock = Mutex(StdoutWriterState())
    private let writeHandler: WriteHandler
    private let flushHandler: FlushHandler
    private let failureHandler: FailureHandler?

    private struct StdoutWriterState {
        var isFinished = false
        var writeError: Error?
    }

    init(
        writeHandler: @escaping WriteHandler = { buffer in
            guard let baseAddress = buffer.baseAddress, !buffer.isEmpty else { return nil }
            let writtenCount = fwrite(baseAddress, 1, buffer.count, stdout)
            guard writtenCount == buffer.count else {
                return RuntimeError(
                    """
                    Failed to write raw PCM to stdout: \
                    \(ConsoleOutput.userFacingErrorDescription(StdoutPCMWriter.posixError()))
                    """,
                    source: "StdoutPCMWriter",
                )
            }
            return nil
        },
        flushHandler: @escaping FlushHandler = {
            guard fflush(stdout) == 0 else {
                return RuntimeError(
                    """
                    Failed to flush raw PCM output: \
                    \(ConsoleOutput.userFacingErrorDescription(StdoutPCMWriter.posixError()))
                    """,
                    source: "StdoutPCMWriter",
                )
            }
            return nil
        },
        failureHandler: FailureHandler? = nil,
    ) {
        self.writeHandler = writeHandler
        self.flushHandler = flushHandler
        self.failureHandler = failureHandler
    }

    func write(samples: [Float]) {
        guard !samples.isEmpty else { return }

        stateLock.withLock { state in
            guard !state.isFinished, state.writeError == nil else { return }

            samples.withUnsafeBytes { bytes in
                if let error = writeHandler(bytes) {
                    state.writeError = error
                    failureHandler?(error)
                }
            }
        }
    }

    func finish() throws {
        try stateLock.withLock { state in
            guard !state.isFinished else {
                if let writeError = state.writeError { throw writeError }
                return
            }
            state.isFinished = true
            if let writeError = state.writeError {
                throw writeError
            }
            if let flushError = flushHandler() {
                state.writeError = flushError
                throw flushError
            }
        }
    }

    func discard() {
        stateLock.withLock { state in state.isFinished = true }
    }

    private static func posixError() -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
}

final class AudioFileWriter: AudioFileWriting {
    typealias AudioFileFactory =
        @Sendable (
            _ outputURL: URL,
            _ settings: [String: Any],
            _ commonFormat: AVAudioCommonFormat,
            _ interleaved: Bool,
        ) throws -> AVAudioFile

    private let outputURL: URL
    private let temporaryOutputURL: URL
    private let outputFormat: AVAudioFormat
    private let outputChannelCount: Int
    private let fileManager: FileManager
    private let stateLock = Mutex(FileWriterState())

    private struct FileWriterState {
        var audioFile: AVAudioFile?
        var writeError: Error?
        var isFinished = false
    }

    convenience init(outputURL: URL, outputFormat: AVAudioFormat) throws {
        try self.init(
            outputURL: outputURL,
            outputFormat: outputFormat,
            fileManager: .default,
            audioFileFactory: { outputURL, settings, commonFormat, interleaved in
                try AVAudioFile(
                    forWriting: outputURL,
                    settings: settings,
                    commonFormat: commonFormat,
                    interleaved: interleaved,
                )
            },
        )
    }

    init(
        outputURL: URL,
        outputFormat: AVAudioFormat,
        fileManager: FileManager,
        audioFileFactory: AudioFileFactory,
    ) throws {
        self.outputURL = outputURL
        self.outputFormat = outputFormat
        outputChannelCount = max(1, Int(outputFormat.channelCount))
        self.fileManager = fileManager
        temporaryOutputURL = Self.makeTemporaryOutputURL(for: outputURL)

        do {
            let audioFile = try audioFileFactory(
                temporaryOutputURL,
                [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: outputFormat.sampleRate,
                    AVNumberOfChannelsKey: Int(outputFormat.channelCount),
                ],
                .pcmFormatFloat32,
                outputFormat.isInterleaved,
            )
            stateLock.withLock { $0.audioFile = audioFile }
        } catch {
            try? fileManager.removeItem(at: temporaryOutputURL)
            throw error
        }
    }

    func write(samples: [Float]) {
        guard !samples.isEmpty else { return }
        stateLock.withLock { state in
            guard !state.isFinished, state.writeError == nil else { return }
            writeOutputSamples(samples, frames: samples.count / outputChannelCount, state: &state)
        }
    }

    func finish() throws {
        try stateLock.withLock { state in
            guard !state.isFinished else {
                if let writeError = state.writeError { throw writeError }
                return
            }
            state.isFinished = true

            state.audioFile = nil
            if let writeError = state.writeError {
                removeTemporaryFileIfPresent()
                throw writeError
            }

            let replacementError = replaceDestinationWithTemporaryFile()
            if let replacementError {
                state.writeError = replacementError
                removeTemporaryFileIfPresent()
                throw replacementError
            }
        }
    }

    private func writeOutputSamples(_ samples: [Float], frames: Int, state: inout FileWriterState) {
        guard let audioFile = state.audioFile, state.writeError == nil, frames > 0 else { return }
        guard outputFormat.isInterleaved else {
            state.writeError = RuntimeError(
                "Writer requires interleaved output format.",
                source: "AudioFileWriter",
            )
            return
        }
        guard
            let buffer = AVAudioPCMBuffer(
                pcmFormat: outputFormat,
                frameCapacity: AVAudioFrameCount(frames),
            )
        else {
            state.writeError = RuntimeError(
                "Failed to allocate PCM buffer for writing.",
                source: "AudioFileWriter",
            )
            return
        }
        buffer.frameLength = AVAudioFrameCount(frames)

        let audioBuffer = buffer.audioBufferList.pointee.mBuffers
        guard let destination = audioBuffer.mData else {
            state.writeError = RuntimeError(
                "Failed to access PCM buffer memory for writing.",
                source: "AudioFileWriter",
            )
            return
        }
        let byteCount = samples.count * MemoryLayout<Float>.size
        guard byteCount <= Int(audioBuffer.mDataByteSize) else {
            state.writeError = RuntimeError(
                "PCM buffer size mismatch while writing.",
                source: "AudioFileWriter",
            )
            return
        }
        samples.withUnsafeBytes { sourceBytes in
            guard let source = sourceBytes.baseAddress else { return }
            memcpy(destination, source, byteCount)
        }

        do {
            try audioFile.write(from: buffer)
        } catch {
            let description = ConsoleOutput.userFacingErrorDescription(error)
            state.writeError = RuntimeError(
                "Failed to write captured audio: \(description)",
                source: "AudioFileWriter",
            )
            ConsoleOutput.writeStderr("Failed to write captured audio: \(description)")
        }
    }

    private func replaceDestinationWithTemporaryFile() -> Error? {
        do {
            if fileManager.fileExists(atPath: outputURL.path) {
                _ = try fileManager.replaceItemAt(outputURL, withItemAt: temporaryOutputURL)
            } else {
                try fileManager.moveItem(at: temporaryOutputURL, to: outputURL)
            }
            return nil
        } catch {
            return RuntimeError(
                """
                Failed to finalize captured audio file: \
                \(ConsoleOutput.userFacingErrorDescription(error))
                """,
                source: "AudioFileWriter",
            )
        }
    }

    func discard() {
        stateLock.withLock { state in
            guard !state.isFinished else { return }
            state.isFinished = true
            state.audioFile = nil
        }
        removeTemporaryFileIfPresent()
    }

    private func removeTemporaryFileIfPresent() {
        do {
            try fileManager.removeItem(at: temporaryOutputURL)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        } catch {
            ConsoleOutput.writeStderr(
                """
                Failed to remove temporary audio file: \
                \(ConsoleOutput.userFacingErrorDescription(error))
                """,
            )
        }
    }

    private static func makeTemporaryOutputURL(for outputURL: URL) -> URL {
        outputURL
            .deletingLastPathComponent()
            .appendingPathComponent(
                ".\(UUID().uuidString)-\(outputURL.lastPathComponent)",
                isDirectory: false,
            )
    }
}
