import Foundation

struct RuntimeError: LocalizedError {
    let message: String
    let source: String?

    init(_ message: String, source: String? = nil) {
        self.message = message
        self.source = source
    }

    var errorDescription: String? {
        message
    }
}
