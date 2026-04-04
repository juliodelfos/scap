import AVFoundation
import Foundation
import Testing

@testable import scap

struct AudioFileWriterTests {
    @Test
    func `writes system audio output to m4a file`() throws {
        guard
            let outputFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 48000,
                channels: 2,
                interleaved: true,
            )
        else {
            Issue.record("Failed to create output format for AudioFileWriter test.")
            return
        }

        let outputURL = TestAudioSupport.temporaryOutputURL("AudioFileWriter")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let writer = try AudioFileWriter(
            outputURL: outputURL,
            outputFormat: outputFormat,
        )

        writer.write(samples: [0.2, -0.2, 0.4, -0.4])

        try writer.finish()

        let attributes = try FileManager.default.attributesOfItem(atPath: outputURL.path)
        let fileSize = (attributes[.size] as? NSNumber)?.intValue ?? 0
        #expect(fileSize > 0)
    }

    @Test
    func `preserves existing output file when writer initialization fails`() throws {
        guard
            let outputFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 48000,
                channels: 2,
                interleaved: true,
            )
        else {
            Issue.record("Failed to create output format for AudioFileWriter test.")
            return
        }

        let outputURL = TestAudioSupport.temporaryOutputURL("AudioFileWriterExisting")
        let originalContents = Data("existing recording".utf8)
        try originalContents.write(to: outputURL)
        defer { try? FileManager.default.removeItem(at: outputURL) }

        #expect(throws: Error.self) {
            _ = try AudioFileWriter(
                outputURL: outputURL,
                outputFormat: outputFormat,
                fileManager: .default,
                audioFileFactory: { _, _, _, _ in
                    throw RuntimeError("Injected writer creation failure.")
                },
            )
        }

        let preservedContents = try Data(contentsOf: outputURL)
        #expect(preservedContents == originalContents)
    }

    @Test
    func `stdoutPCMWriter writes raw interleaved float32 bytes`() throws {
        let writtenData = Locked<Data>(Data())
        let flushCount = Locked<Int>(0)

        let writer = StdoutPCMWriter(
            writeHandler: { buffer in
                writtenData.withLock { $0.append(Data(buffer)) }
                return nil
            },
            flushHandler: {
                flushCount.withLock { $0 += 1 }
                return nil
            },
        )

        let samples: [Float] = [0.25, -0.5, 1.0, 0.0]
        writer.write(samples: samples)
        try writer.finish()

        #expect(flushCount.value == 1)
        #expect(writtenData.value == samples.withUnsafeBytes { Data($0) })
    }

    @Test
    func `stdoutPCMWriter returns write failure from finish`() throws {
        let failureCount = Locked<Int>(0)
        let writer = StdoutPCMWriter(
            writeHandler: { _ in
                RuntimeError("Injected stdout write failure.")
            },
            flushHandler: {
                Issue.record("flushHandler should not run after a write failure.")
                return nil
            },
            failureHandler: { _ in
                failureCount.withLock { $0 += 1 }
            },
        )

        writer.write(samples: [0.25, -0.5])
        let finishError = #expect(throws: RuntimeError.self) {
            try writer.finish()
        }

        #expect(failureCount.value == 1)
        #expect(
            try ConsoleOutput.userFacingErrorDescription(#require(finishError))
                == "Injected stdout write failure.",
        )
    }

    @Test
    func `stdoutPCMWriter returns flush failure from finish`() throws {
        let writer = StdoutPCMWriter(
            writeHandler: { _ in nil },
            flushHandler: {
                RuntimeError("Injected stdout flush failure.")
            },
        )

        writer.write(samples: [0.25, -0.5])
        let finishError = #expect(throws: RuntimeError.self) {
            try writer.finish()
        }

        #expect(
            try ConsoleOutput.userFacingErrorDescription(#require(finishError))
                == "Injected stdout flush failure.",
        )
    }
}
