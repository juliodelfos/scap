import AVFoundation
import CoreAudio
import Foundation

typealias AudioBufferInputHandler = (UnsafePointer<AudioBufferList>?) -> Void

protocol ProcessTapSession: AnyObject {
    func prepare(excludingProcessObjectID: AudioObjectID?) throws
    func readTapFormat() throws -> AVAudioFormat
    func start(
        callbackQueue: DispatchQueue,
        inputHandler: @escaping AudioBufferInputHandler,
    ) throws
    func stop() throws
    func teardown()
}

final class CoreAudioProcessTapSession: ProcessTapSession {
    private var processTapID: AudioObjectID = kAudioObjectUnknown
    private var aggregateDeviceID: AudioObjectID = kAudioObjectUnknown
    private var deviceProcID: AudioDeviceIOProcID?

    func prepare(excludingProcessObjectID: AudioObjectID?) throws {
        try? stop()
        teardown()

        let excludedProcesses = excludingProcessObjectID.map { [$0] } ?? []
        let tapDescription = CATapDescription(stereoGlobalTapButExcludeProcesses: excludedProcesses)
        tapDescription.uuid = UUID()
        tapDescription.isPrivate = true

        var tapID: AudioObjectID = kAudioObjectUnknown
        let createTapStatus = AudioHardwareCreateProcessTap(tapDescription, &tapID)
        guard createTapStatus == noErr else {
            throw RuntimeError(
                "Failed to create process tap: \(createTapStatus)",
                source: "CoreAudioProcessTapSession",
            )
        }
        guard tapID.isValid else {
            throw RuntimeError(
                "Process tap creation succeeded but returned no valid tap object.",
                source: "CoreAudioProcessTapSession",
            )
        }
        processTapID = tapID

        let aggregateDescription: [String: Any] = [
            kAudioAggregateDeviceNameKey: "scap-Tap",
            kAudioAggregateDeviceUIDKey: "scap.Tap.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapDescription.uuid.uuidString
                ]
            ],
        ]

        var aggregateID: AudioObjectID = kAudioObjectUnknown
        let createAggregateStatus = AudioHardwareCreateAggregateDevice(
            aggregateDescription as CFDictionary,
            &aggregateID,
        )
        guard createAggregateStatus == noErr else {
            throw RuntimeError(
                "Failed to create aggregate device: \(createAggregateStatus)",
                source: "CoreAudioProcessTapSession",
            )
        }
        guard aggregateID.isValid else {
            throw RuntimeError(
                "Aggregate device creation succeeded but returned no valid device object.",
                source: "CoreAudioProcessTapSession",
            )
        }
        aggregateDeviceID = aggregateID
    }

    func readTapFormat() throws -> AVAudioFormat {
        guard processTapID.isValid else {
            throw RuntimeError("Process tap is not prepared.", source: "CoreAudioProcessTapSession")
        }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain,
        )
        var streamDescription = AudioStreamBasicDescription()
        var propertySize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)

        let status = AudioObjectGetPropertyData(
            processTapID,
            &address,
            0,
            nil,
            &propertySize,
            &streamDescription,
        )
        guard status == noErr else {
            throw RuntimeError(
                "Failed to read tap format: \(status)",
                source: "CoreAudioProcessTapSession",
            )
        }
        guard let format = AVAudioFormat(streamDescription: &streamDescription) else {
            throw RuntimeError(
                "Failed to create AVAudioFormat from tap stream description.",
                source: "CoreAudioProcessTapSession",
            )
        }
        return format
    }

    func start(
        callbackQueue: DispatchQueue,
        inputHandler: @escaping AudioBufferInputHandler,
    ) throws {
        guard aggregateDeviceID.isValid else {
            throw RuntimeError(
                "Aggregate device is not prepared.", source: "CoreAudioProcessTapSession",
            )
        }

        var ioProcID: AudioDeviceIOProcID?
        let createProcStatus = AudioDeviceCreateIOProcIDWithBlock(
            &ioProcID,
            aggregateDeviceID,
            callbackQueue,
        ) { _, inInputData, _, _, _ in
            inputHandler(inInputData)
        }
        guard createProcStatus == noErr, let ioProcID else {
            throw RuntimeError(
                "Failed to create device I/O proc: \(createProcStatus)",
                source: "CoreAudioProcessTapSession",
            )
        }
        deviceProcID = ioProcID

        let startStatus = AudioDeviceStart(aggregateDeviceID, ioProcID)
        guard startStatus == noErr else {
            _ = AudioDeviceDestroyIOProcID(aggregateDeviceID, ioProcID)
            deviceProcID = nil
            throw RuntimeError(
                "Failed to start aggregate device: \(startStatus)",
                source: "CoreAudioProcessTapSession",
            )
        }
    }

    func stop() throws {
        var firstError: Error?

        if aggregateDeviceID.isValid {
            let stopStatus = AudioDeviceStop(aggregateDeviceID, deviceProcID)
            if stopStatus != noErr {
                firstError = RuntimeError(
                    "Failed to stop aggregate device: \(stopStatus)",
                    source: "CoreAudioProcessTapSession",
                )
            }
        }

        if let deviceProcID, aggregateDeviceID.isValid {
            let destroyProcStatus = AudioDeviceDestroyIOProcID(aggregateDeviceID, deviceProcID)
            if destroyProcStatus != noErr, firstError == nil {
                firstError = RuntimeError(
                    "Failed to destroy device I/O proc: \(destroyProcStatus)",
                    source: "CoreAudioProcessTapSession",
                )
            }
        }
        deviceProcID = nil

        if let firstError { throw firstError }
    }

    func teardown() {
        if let deviceProcID, aggregateDeviceID.isValid {
            _ = AudioDeviceDestroyIOProcID(aggregateDeviceID, deviceProcID)
        }
        deviceProcID = nil

        if aggregateDeviceID.isValid {
            _ = AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = kAudioObjectUnknown
        }

        if processTapID.isValid {
            _ = AudioHardwareDestroyProcessTap(processTapID)
            processTapID = kAudioObjectUnknown
        }
    }
}

extension AudioObjectID {
    var isValid: Bool {
        self != kAudioObjectUnknown
    }
}
