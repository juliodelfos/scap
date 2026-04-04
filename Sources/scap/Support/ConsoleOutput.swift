import Darwin
import Foundation

enum ConsoleOutput {
    static let clearTerminalLine = "\r\u{001B}[2K"
    private static let greenOn = "\u{001B}[32m"
    private static let redOn = "\u{001B}[31m"
    private static let dimOn = "\u{001B}[2m"
    private static let resetStyle = "\u{001B}[0m"

    static func userFacingErrorDescription(_ error: Error) -> String {
        if let runtimeError = error as? RuntimeError {
            return runtimeError.message
        }

        if let localizedError = error as? LocalizedError,
            let description = localizedError.errorDescription,
            !description.isEmpty
        {
            return description
        }

        let nsError = error as NSError
        let nsErrorDescription = nsError.localizedDescription
        let isGenericCocoaError =
            nsError.domain == NSCocoaErrorDomain
            && nsError.localizedFailureReason == nil
            && nsError.localizedRecoverySuggestion == nil
        guard isGenericCocoaError else {
            return nsErrorDescription
        }

        return String(describing: error)
    }

    static func writeStdout(_ message: String) {
        Swift.print(message)
    }

    static func writeStderr(_ message: String) {
        fputs("\(message)\n", Darwin.stderr)
    }

    static func writeErrorStderr(_ message: String) {
        writeStderr(redTerminalText(message))
    }

    static func reportRecordingSaved(at outputURL: URL) {
        fputs("\(greenTerminalText("✓ Recording saved"))\n", Darwin.stderr)
        fflush(Darwin.stderr)
        fputs("\(outputURL.path)\n", stdout)
        fflush(stdout)
    }

    static func greenTerminalText(_ text: String, emitsANSIColors: Bool? = nil) -> String {
        terminalText(text, style: greenOn, emitsANSIColors: emitsANSIColors)
    }

    static func redTerminalText(_ text: String, emitsANSIColors: Bool? = nil) -> String {
        terminalText(text, style: redOn, emitsANSIColors: emitsANSIColors)
    }

    static func dimTerminalText(_ text: String, emitsANSIColors: Bool? = nil) -> String {
        terminalText(text, style: dimOn, emitsANSIColors: emitsANSIColors)
    }

    private static func terminalText(_ text: String, style: String, emitsANSIColors: Bool?)
        -> String
    {
        guard emitsANSIColors ?? shouldEmitANSIColors() else { return text }
        return "\(style)\(text)\(resetStyle)"
    }

    private static func shouldEmitANSIColors() -> Bool {
        isatty(STDERR_FILENO) != 0
    }
}
