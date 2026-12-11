// @preconcurrency suppresses Sendable warnings from AVAudioConverter's
// input-block API, which predates Swift Concurrency annotations in AVFoundation.
@preconcurrency import AVFoundation
import Foundation
import Synchronization

final class SampleConverter {
    private final class InputState: Sendable {
    let provided = Mutex(false)
    }
    
    private struct FormatKey: Equatable {
        let sampleRate: Double
        let channels: UInt32
        let formatID: UInt32
        let formatFlags: UInt32
        let bitsPerChannel: UInt32
        let bytesPerFrame: UInt32
        let framesPerPacket: UInt32
    }

    private struct ConversionKey: Equatable {
        let source: FormatKey
        let destination: FormatKey
    }

    private struct ConverterState {
        let conversionKey: ConversionKey
        let converter: AVAudioConverter
    }

    private let stateLock = Mutex(ConverterState?.none)

    func convertToInterleavedFloatSamples(
        _ sourceBuffer: AVAudioPCMBuffer,
        outputFormat: AVAudioFormat,
    ) -> [Float]? {
        let sourceFormat = sourceBuffer.format
        if sourceFormat.hasSameStreamDescription(as: outputFormat),
            sourceFormat.commonFormat == .pcmFormatFloat32
        {
            return sourceBuffer.interleavedFloatSamples()
        }

        if sourceFormat.commonFormat == .pcmFormatFloat32,
            sourceFormat.sampleRate == outputFormat.sampleRate
        {
            let sourceSamples = sourceBuffer.interleavedFloatSamples()
            guard !sourceSamples.isEmpty else { return nil }
            return remapChannels(
                in: sourceSamples,
                sourceChannelCount: Int(sourceFormat.channelCount),
                outputChannelCount: Int(outputFormat.channelCount),
            )
        }

        guard
            let conversionFormat = makeConversionFormat(
                sourceFormat: sourceFormat,
                outputFormat: outputFormat,
            )
        else {
            ConsoleOutput.writeStderr("Failed to create conversion format.")
            return nil
        }

        let conversionKey = ConversionKey(
            source: makeFormatKey(from: sourceFormat),
            destination: makeFormatKey(from: conversionFormat),
        )
        guard
            let converter = converter(
                conversionKey: conversionKey,
                sourceFormat: sourceFormat,
                conversionFormat: conversionFormat,
            )
        else {
            return nil
        }

        let outputFrameCapacity = max(
            1,
            AVAudioFrameCount(
                ceil(
                    Double(sourceBuffer.frameLength) * conversionFormat.sampleRate
                        / sourceFormat.sampleRate,
                ),
            ),
        )
        guard
            let outputBuffer = AVAudioPCMBuffer(
                pcmFormat: conversionFormat,
                frameCapacity: outputFrameCapacity,
            )
        else {
            return nil
        }

        let didProvideInput = InputState()
        var conversionError: NSError?
        let status = converter.convert(to: outputBuffer, error: &conversionError) {
            _, outputStatus in
            let shouldProvideInput = didProvideInput.provided.withLock { state in
                guard !state else { return false }
                state = true
                return true
            }
            outputStatus.pointee = shouldProvideInput ? .haveData : .noDataNow
            return shouldProvideInput ? sourceBuffer : nil
        }

        guard status != .error else {
            if let conversionError {
                ConsoleOutput.writeStderr("Audio conversion error: \(conversionError)")
            }
            return nil
        }
        guard outputBuffer.frameLength > 0 else { return nil }
        let convertedSamples = outputBuffer.interleavedFloatSamples()
        guard !convertedSamples.isEmpty else { return nil }

        return remapChannels(
            in: convertedSamples,
            sourceChannelCount: Int(conversionFormat.channelCount),
            outputChannelCount: Int(outputFormat.channelCount),
        )
    }

    func reset() {
        stateLock.withLock { $0 = nil }
    }

    private func converter(
        conversionKey: ConversionKey,
        sourceFormat: AVAudioFormat,
        conversionFormat: AVAudioFormat,
    ) -> AVAudioConverter? {
        stateLock.withLock { converterState in
            if let converterState, converterState.conversionKey == conversionKey {
                return converterState.converter
            }

            guard let newConverter = AVAudioConverter(from: sourceFormat, to: conversionFormat)
            else {
                ConsoleOutput.writeStderr("Failed to create converter.")
                return nil
            }

            let newState = ConverterState(conversionKey: conversionKey, converter: newConverter)
            converterState = newState
            return newConverter
        }
    }

    private func makeConversionFormat(
        sourceFormat: AVAudioFormat,
        outputFormat: AVAudioFormat,
    ) -> AVAudioFormat? {
        AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: outputFormat.sampleRate,
            channels: sourceFormat.channelCount,
            interleaved: true,
        )
    }

    private func remapChannels(
        in samples: [Float],
        sourceChannelCount: Int,
        outputChannelCount: Int,
    ) -> [Float] {
        let safeSourceChannelCount = max(1, sourceChannelCount)
        let safeOutputChannelCount = max(1, outputChannelCount)
        guard !samples.isEmpty else { return [] }
        guard samples.count.isMultiple(of: safeSourceChannelCount) else { return samples }
        guard safeSourceChannelCount != safeOutputChannelCount else { return samples }

        let frameCount = samples.count / safeSourceChannelCount
        var remapped: [Float] = []
        remapped.reserveCapacity(frameCount * safeOutputChannelCount)

        for frame in 0..<frameCount {
            let frameStart = frame * safeSourceChannelCount
            if safeSourceChannelCount == 1 {
                let monoSample = samples[frameStart]
                remapped.append(
                    contentsOf: repeatElement(monoSample, count: safeOutputChannelCount),
                )
                continue
            }

            if safeOutputChannelCount == 1 {
                let sum = (0..<safeSourceChannelCount).reduce(Float.zero) {
                    partialResult, channel in
                    partialResult + samples[frameStart + channel]
                }
                remapped.append(sum / Float(safeSourceChannelCount))
                continue
            }

            let sharedChannelCount = min(safeSourceChannelCount, safeOutputChannelCount)
            for channel in 0..<sharedChannelCount {
                remapped.append(samples[frameStart + channel])
            }
            if safeOutputChannelCount > safeSourceChannelCount {
                let fillSample = samples[frameStart]
                remapped.append(
                    contentsOf: repeatElement(
                        fillSample,
                        count: safeOutputChannelCount - safeSourceChannelCount,
                    ),
                )
            }
        }

        return remapped
    }

    private func makeFormatKey(from format: AVAudioFormat) -> FormatKey {
        let desc = format.streamDescription.pointee
        return FormatKey(
            sampleRate: desc.mSampleRate,
            channels: desc.mChannelsPerFrame,
            formatID: desc.mFormatID,
            formatFlags: desc.mFormatFlags,
            bitsPerChannel: desc.mBitsPerChannel,
            bytesPerFrame: desc.mBytesPerFrame,
            framesPerPacket: desc.mFramesPerPacket,
        )
    }
}
