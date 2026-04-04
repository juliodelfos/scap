import Foundation
import Synchronization

@testable import scap

let appConfigurationStoreTestLock = Mutex(())

func withTestConfigFileURL(
    _ configFileURL: URL,
    perform operation: () throws -> Void,
) throws {
    try appConfigurationStoreTestLock.withLock { _ in
        AppConfigurationStore.setConfigFileURLForTesting(configFileURL)
        defer { AppConfigurationStore.resetConfigFileURLForTesting() }
        try operation()
    }
}

final class Locked<Value: Sendable>: Sendable {
    private let storage: Mutex<Value>

    init(_ initialValue: Value) {
        storage = Mutex(initialValue)
    }

    var value: Value {
        storage.withLock { $0 }
    }

    func set(_ newValue: Value) {
        storage.withLock { $0 = newValue }
    }

    func withLock<Result>(_ body: (inout sending Value) -> sending Result) -> Result {
        storage.withLock(body)
    }
}
