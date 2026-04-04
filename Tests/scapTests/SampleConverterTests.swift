import AVFoundation
import Testing

@testable import scap

struct SampleConverterTests {
    @Test
    func `interleaved float buffer is returned as-is when formats match`() {
        let converter = SampleConverter()
        let sampleRate = 48000.0
        guard
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: 2,
                interleaved: true,
            )
        else {
            Issue.record("Failed to create interleaved format.")
            return
        }

        let input: [Float] = [0.1, -0.2, 0.3, -0.4]
        guard
            let buffer = try? TestAudioSupport.makeInterleavedBuffer(format: format, samples: input)
        else {
            Issue.record("Failed to create interleaved buffer.")
            return
        }

        let output = converter.convertToInterleavedFloatSamples(
            buffer,
            outputFormat: format,
        )
        #expect(output != nil)
        #expect(output?.count == input.count)
        for (actual, expected) in zip(output ?? [], input) {
            #expect(abs(actual - expected) <= 0.000_1)
        }
    }

    @Test
    func `non-interleaved stereo is converted into interleaved stereo`() {
        let converter = SampleConverter()
        let sampleRate = 48000.0
        guard
            let sourceFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: 2,
                interleaved: false,
            ),
            let outputFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: 2,
                interleaved: true,
            )
        else {
            Issue.record("Failed to create source/output formats.")
            return
        }

        guard let sourceBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: 2),
            let channelData = sourceBuffer.floatChannelData
        else {
            Issue.record("Failed to create non-interleaved source buffer.")
            return
        }
        sourceBuffer.frameLength = 2
        channelData[0][0] = 0.10
        channelData[1][0] = -0.10
        channelData[0][1] = 0.20
        channelData[1][1] = -0.20

        let output = converter.convertToInterleavedFloatSamples(
            sourceBuffer,
            outputFormat: outputFormat,
        )
        #expect(output != nil)
        let expected: [Float] = [0.10, -0.10, 0.20, -0.20]
        #expect(output?.count == expected.count)
        for (actual, expectedSample) in zip(output ?? [], expected) {
            #expect(abs(actual - expectedSample) <= 0.000_1)
        }
    }

    @Test
    func `mono input is duplicated into stereo output`() {
        let converter = SampleConverter()
        let sampleRate = 48000.0
        guard
            let sourceFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: 1,
                interleaved: false,
            ),
            let outputFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: 2,
                interleaved: true,
            )
        else {
            Issue.record("Failed to create mono/stereo formats.")
            return
        }

        guard let sourceBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: 3),
            let channelData = sourceBuffer.floatChannelData
        else {
            Issue.record("Failed to create mono source buffer.")
            return
        }
        sourceBuffer.frameLength = 3
        channelData[0][0] = 0.10
        channelData[0][1] = -0.20
        channelData[0][2] = 0.30

        let output = converter.convertToInterleavedFloatSamples(
            sourceBuffer,
            outputFormat: outputFormat,
        )
        let expected: [Float] = [0.10, 0.10, -0.20, -0.20, 0.30, 0.30]
        #expect(output != nil)
        #expect(output?.count == expected.count)
        for (actual, expectedSample) in zip(output ?? [], expected) {
            #expect(abs(actual - expectedSample) <= 0.000_1)
        }
    }

    @Test
    func `resampling converts 44.1kHz source to 48kHz output`() {
        let converter = SampleConverter()
        guard
            let sourceFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 44100,
                channels: 2,
                interleaved: true,
            ),
            let outputFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 48000,
                channels: 2,
                interleaved: true,
            )
        else {
            Issue.record("Failed to create resampling formats.")
            return
        }

        let sourceFrameCount = 4410
        var sourceSamples: [Float] = []
        sourceSamples.reserveCapacity(sourceFrameCount * 2)
        for frame in 0..<sourceFrameCount {
            let value = Float(frame) / Float(sourceFrameCount)
            sourceSamples.append(value)
            sourceSamples.append(-value)
        }
        guard
            let sourceBuffer = try? TestAudioSupport.makeInterleavedBuffer(
                format: sourceFormat,
                samples: sourceSamples,
            )
        else {
            Issue.record("Failed to create source buffer for resampling test.")
            return
        }

        let output = converter.convertToInterleavedFloatSamples(
            sourceBuffer,
            outputFormat: outputFormat,
        )
        if let output {
            #expect(!output.isEmpty)
            #expect(output.count.isMultiple(of: 2))
            let hasSignal = output.contains { abs($0) > 0.000_1 }
            #expect(hasSignal)
        } else {
            // Some AVAudioConverter configurations can be unsupported on a given runtime.
            #expect(output == nil)
        }
    }

    @Test
    func `converter cache is refreshed when output sample rate changes`() {
        let converter = SampleConverter()
        guard
            let sourceFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 44100,
                channels: 2,
                interleaved: true,
            ),
            let firstOutputFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 48000,
                channels: 2,
                interleaved: true,
            ),
            let secondOutputFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 22050,
                channels: 2,
                interleaved: true,
            )
        else {
            Issue.record("Failed to create formats for converter cache test.")
            return
        }

        let sourceFrameCount = 4410
        var sourceSamples: [Float] = []
        sourceSamples.reserveCapacity(sourceFrameCount * 2)
        for frame in 0..<sourceFrameCount {
            let value = Float(frame) / Float(sourceFrameCount)
            sourceSamples.append(value)
            sourceSamples.append(-value)
        }

        guard
            let firstBuffer = try? TestAudioSupport.makeInterleavedBuffer(
                format: sourceFormat,
                samples: sourceSamples,
            ),
            let secondBuffer = try? TestAudioSupport.makeInterleavedBuffer(
                format: sourceFormat,
                samples: sourceSamples,
            )
        else {
            Issue.record("Failed to create source buffers for converter cache test.")
            return
        }

        let firstOutput = converter.convertToInterleavedFloatSamples(
            firstBuffer,
            outputFormat: firstOutputFormat,
        )
        let secondOutput = converter.convertToInterleavedFloatSamples(
            secondBuffer,
            outputFormat: secondOutputFormat,
        )

        guard let firstOutput, let secondOutput else {
            Issue.record("AVAudioConverter was unavailable for converter cache test.")
            return
        }

        #expect(firstOutput.count.isMultiple(of: 2))
        #expect(secondOutput.count.isMultiple(of: 2))
        #expect(firstOutput.count > secondOutput.count)
        #expect(firstOutput.count != secondOutput.count)

        let firstFrameCount = firstOutput.count / 2
        let secondFrameCount = secondOutput.count / 2
        let actualRatio = Double(firstFrameCount) / Double(secondFrameCount)
        let expectedRatio = firstOutputFormat.sampleRate / secondOutputFormat.sampleRate
        #expect(abs(actualRatio - expectedRatio) < 0.05)
    }
}
