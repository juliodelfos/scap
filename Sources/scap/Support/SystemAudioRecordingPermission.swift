import Darwin
import Foundation

enum SystemAudioRecordingPermissionStatus: Equatable {
    case unknown
    case denied
    case authorized
}

protocol SystemAudioRecordingPermissionChecking {
    func preflightStatus() -> SystemAudioRecordingPermissionStatus
}

struct SystemAudioRecordingPermissionChecker: SystemAudioRecordingPermissionChecking {
    private typealias TCCPreflight = @convention(c) (CFString, CFDictionary?) -> Int32

    func preflightStatus() -> SystemAudioRecordingPermissionStatus {
        guard let preflight = Self.preflight else {
            return .unknown
        }

        let result = preflight("kTCCServiceAudioCapture" as CFString, nil)
        switch result {
        case 0:
            return .authorized
        case 1:
            return .denied
        default:
            return .unknown
        }
    }

    private static let preflight: TCCPreflight? = {
        let frameworkPath = "/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC"
        guard let handle = dlopen(frameworkPath, RTLD_NOW) else {
            return nil
        }

        guard let symbol = dlsym(handle, "TCCAccessPreflight") else {
            return nil
        }

        return unsafeBitCast(symbol, to: TCCPreflight.self)
    }()
}
