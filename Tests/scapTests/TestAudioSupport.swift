import AVFoundation
import Foundation

@testable import scap

enum TestAudioSupport {
    struct AudioAnalysis {
        let sampleCount: Int
        let peak: Float
        let rms: Float
        let nonSilentSampleCount: Int
    }

    static func makeInterleavedStereoFormat(sampleRate: Double) throws -> AVAudioFormat {
        guard
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: 2,
                interleaved: true,
            )
        else {
            throw RuntimeError("Failed to create interleaved stereo format for test.")
        }
        return format
    }

    static func makeInterleavedBuffer(
        format: AVAudioFormat,
        samples: [Float],
    ) throws -> AVAudioPCMBuffer {
        let channels = Int(format.channelCount)
        guard channels > 0, samples.count.isMultiple(of: channels) else {
            throw RuntimeError("Invalid sample count for interleaved test buffer.")
        }

        let frameCount = samples.count / channels
        guard
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format,
                frameCapacity: AVAudioFrameCount(frameCount),
            )
        else {
            throw RuntimeError("Failed to allocate interleaved test buffer.")
        }
        buffer.frameLength = AVAudioFrameCount(frameCount)

        let audioBuffer = buffer.audioBufferList.pointee.mBuffers
        guard let destination = audioBuffer.mData else {
            throw RuntimeError("Failed to access interleaved test buffer memory.")
        }
        let destinationPointer = destination.assumingMemoryBound(to: Float.self)
        for (index, sample) in samples.enumerated() {
            destinationPointer[index] = sample
        }
        return buffer
    }

    static func temporaryOutputURL(_ name: String, pathExtension: String = "m4a") -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("scapTests-\(name)-\(UUID().uuidString)")
            .appendingPathExtension(pathExtension)
    }

    static func makeStereoSineSamples(
        sampleRate: Double,
        frameCount: Int,
        frequency: Double,
        leftAmplitude: Float,
        rightAmplitude: Float,
    ) -> [Float] {
        guard frameCount > 0 else { return [] }

        var samples: [Float] = []
        samples.reserveCapacity(frameCount * 2)

        for frame in 0..<frameCount {
            let phase = 2 * Double.pi * frequency * Double(frame) / sampleRate
            let sample = Float(sin(phase))
            samples.append(sample * leftAmplitude)
            samples.append(sample * rightAmplitude)
        }

        return samples
    }

    static func analyzeAudioFile(
        at url: URL,
        silenceThreshold: Float = 0.001,
    ) throws -> AudioAnalysis {
        let audioFile = try AVAudioFile(forReading: url)
        let processingFormat = audioFile.processingFormat
        let frameCount = AVAudioFrameCount(audioFile.length)

        guard
            let buffer = AVAudioPCMBuffer(
                pcmFormat: processingFormat,
                frameCapacity: max(frameCount, 1),
            )
        else {
            throw RuntimeError("Failed to allocate decode buffer for test audio analysis.")
        }

        try audioFile.read(into: buffer)
        let samples = buffer.interleavedFloatSamples()
        guard !samples.isEmpty else {
            return AudioAnalysis(sampleCount: 0, peak: 0, rms: 0, nonSilentSampleCount: 0)
        }

        var peak: Float = 0
        var energy: Double = 0
        var nonSilentSampleCount = 0

        for sample in samples {
            let magnitude = abs(sample)
            peak = max(peak, magnitude)
            energy += Double(sample * sample)
            if magnitude >= silenceThreshold {
                nonSilentSampleCount += 1
            }
        }

        let rms = Float(sqrt(energy / Double(samples.count)))
        return AudioAnalysis(
            sampleCount: samples.count,
            peak: peak,
            rms: rms,
            nonSilentSampleCount: nonSilentSampleCount,
        )
    }
}
