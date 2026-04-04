import Foundation
import Testing

@testable import scap

struct ConsoleOutputTests {
    @Test
    func `runtimeError is rendered as message only`() {
        let description = ConsoleOutput.userFacingErrorDescription(
            RuntimeError("Readable message", source: "InternalSource"),
        )

        #expect(description == "Readable message")
    }

    @Test
    func `localizedError uses its errorDescription`() {
        let description = ConsoleOutput.userFacingErrorDescription(
            CommandLineUsageError(message: "Bad flag"),
        )

        #expect(description == "Bad flag")
    }

    @Test
    func `terminal color helpers wrap text when ANSI output is enabled`() {
        #expect(
            ConsoleOutput.greenTerminalText("ok", emitsANSIColors: true)
                == "\u{001B}[32mok\u{001B}[0m",
        )
        #expect(
            ConsoleOutput.redTerminalText("fail", emitsANSIColors: true)
                == "\u{001B}[31mfail\u{001B}[0m",
        )
        #expect(
            ConsoleOutput.dimTerminalText("hint", emitsANSIColors: true)
                == "\u{001B}[2mhint\u{001B}[0m",
        )
    }

    @Test
    func `terminal color helpers return plain text when ANSI output is disabled`() {
        #expect(ConsoleOutput.greenTerminalText("ok", emitsANSIColors: false) == "ok")
        #expect(ConsoleOutput.redTerminalText("fail", emitsANSIColors: false) == "fail")
        #expect(ConsoleOutput.dimTerminalText("hint", emitsANSIColors: false) == "hint")
    }
}
