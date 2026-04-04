import AVFoundation
import CoreAudio
import Foundation

extension AVAudioFormat {
    func hasSameStreamDescription(as other: AVAudioFormat) -> Bool {
        withUnsafePointer(to: streamDescription.pointee) { lhs in
            withUnsafePointer(to: other.streamDescription.pointee) { rhs in
                memcmp(lhs, rhs, MemoryLayout<AudioStreamBasicDescription>.size) == 0
            }
        }
    }

    var shortDescription: String {
        let commonFormatDescription =
            switch commonFormat {
            case .pcmFormatFloat32:
                "float32"
            case .pcmFormatFloat64:
                "float64"
            case .pcmFormatInt16:
                "int16"
            case .pcmFormatInt32:
                "int32"
            case .otherFormat:
                "other"
            @unknown default:
                "unknown"
            }
        let layout = isInterleaved ? "interleaved" : "noninterleaved"
        return "\(Int(channelCount))ch @ \(sampleRate)Hz \(commonFormatDescription) \(layout)"
    }

    func framesAvailable(in inputData: UnsafePointer<AudioBufferList>) -> Int {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
        guard !buffers.isEmpty else { return 0 }

        let bytesPerFrame = max(1, Int(streamDescription.pointee.mBytesPerFrame))
        if isInterleaved {
            return Int(buffers[0].mDataByteSize) / bytesPerFrame
        }

        var iterator = buffers.makeIterator()
        guard let firstBuffer = iterator.next() else { return 0 }

        var minFrames = Int(firstBuffer.mDataByteSize) / bytesPerFrame
        while let buffer = iterator.next() {
            let frames = Int(buffer.mDataByteSize) / bytesPerFrame
            minFrames = min(minFrames, frames)
        }
        return minFrames
    }
}

extension AVAudioPCMBuffer {
    func interleavedFloatSamples() -> [Float] {
        let channels = Int(format.channelCount)
        let frames = Int(frameLength)
        guard channels > 0, frames > 0 else { return [] }

        if format.isInterleaved {
            let audioBuffer = audioBufferList.pointee.mBuffers
            guard let rawData = audioBuffer.mData else { return [] }
            let sampleCount = frames * channels
            let pointer = rawData.assumingMemoryBound(to: Float.self)
            return Array(UnsafeBufferPointer(start: pointer, count: sampleCount))
        }

        guard let channelData = floatChannelData else { return [] }
        var result = [Float](repeating: 0, count: frames * channels)
        for frame in 0..<frames {
            for channel in 0..<channels {
                result[frame * channels + channel] = channelData[channel][frame]
            }
        }
        return result
    }
}

extension UnsafeMutableAudioBufferListPointer {
    func copyInterleavedAudio(to destination: UnsafeMutableAudioBufferListPointer) {
        guard !isEmpty, !destination.isEmpty else { return }
        guard let src = self[0].mData, let dst = destination[0].mData else { return }
        let copyByteCount = Swift.min(Int(self[0].mDataByteSize), Int(destination[0].mDataByteSize))
        guard copyByteCount > 0 else { return }
        memcpy(dst, src, copyByteCount)
        destination[0].mDataByteSize = UInt32(copyByteCount)
    }

    func copyNonInterleavedAudio(to destination: UnsafeMutableAudioBufferListPointer) {
        let bufferCount = Swift.min(count, destination.count)
        guard bufferCount > 0 else { return }

        for index in 0..<bufferCount {
            guard let src = self[index].mData, let dst = destination[index].mData else { continue }
            let copyByteCount = Swift.min(
                Int(self[index].mDataByteSize), Int(destination[index].mDataByteSize),
            )
            guard copyByteCount > 0 else { continue }
            memcpy(dst, src, copyByteCount)
            destination[index].mDataByteSize = UInt32(copyByteCount)
        }
    }
}
