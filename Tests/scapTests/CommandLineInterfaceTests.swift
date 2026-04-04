import Foundation
import Testing

@testable import scap

struct CommandLineInterfaceTests {
    @Test
    func `no arguments default to capture command`() throws {
        let command = try CommandLineInterface.parse(arguments: [])

        switch command {
        case .capture(let outputPath):
            #expect(outputPath == nil)
        default:
            Issue.record("Expected default capture command when no arguments are provided.")
        }
    }

    @Test
    func `short help option is parsed`() throws {
        let command = try CommandLineInterface.parse(arguments: ["-h"])

        switch command {
        case .help:
            break
        default:
            Issue.record("Expected help command for `-h`.")
        }
    }

    @Test
    func `short version option is parsed`() throws {
        let command = try CommandLineInterface.parse(arguments: ["-v"])

        switch command {
        case .version:
            break
        default:
            Issue.record("Expected version command for `-v`.")
        }
    }

    @Test
    func `unknown long option is rejected as a usage error`() {
        #expect(throws: CommandLineUsageError.self) {
            _ = try CommandLineInterface.parse(arguments: ["--bogus"])
        }
    }

    @Test
    func `unknown short option is rejected as a usage error`() {
        #expect(throws: CommandLineUsageError.self) {
            _ = try CommandLineInterface.parse(arguments: ["-x"])
        }
    }

    @Test
    func `version rejects additional arguments`() {
        #expect(throws: CommandLineUsageError.self) {
            _ = try CommandLineInterface.parse(arguments: ["--version", "extra"])
        }
    }

    @Test
    func `double dash allows a dashed output path`() throws {
        let command = try CommandLineInterface.parse(arguments: ["--", "--bogus"])

        switch command {
        case .capture(let outputPath):
            #expect(outputPath == "--bogus")
        default:
            Issue.record("Expected capture command for explicit output path after `--`.")
        }
    }

    @Test
    func `double dash without a path falls back to default capture destination`() throws {
        let command = try CommandLineInterface.parse(arguments: ["--"])

        switch command {
        case .capture(let outputPath):
            #expect(outputPath == nil)
        default:
            Issue.record("Expected capture command when only `--` is provided.")
        }
    }

    @Test
    func `double dash rejects more than one path`() {
        #expect(throws: CommandLineUsageError.self) {
            _ = try CommandLineInterface.parse(arguments: ["--", "one", "two"])
        }
    }

    @Test
    func `single dash selects stdout PCM capture mode`() throws {
        let command = try CommandLineInterface.parse(arguments: ["-"])

        switch command {
        case .capture(let outputPath):
            #expect(outputPath == "-")
        default:
            Issue.record("Expected capture command for stdout PCM mode.")
        }
    }

    @Test
    func `double dash allows single dash stdout PCM capture mode`() throws {
        let command = try CommandLineInterface.parse(arguments: ["--", "-"])

        switch command {
        case .capture(let outputPath):
            #expect(outputPath == "-")
        default:
            Issue.record("Expected capture command for stdout PCM mode after `--`.")
        }
    }

    @Test
    func `plain file path is parsed as a capture command`() throws {
        let command = try CommandLineInterface.parse(arguments: ["recordings/take-01"])

        switch command {
        case .capture(let outputPath):
            #expect(outputPath == "recordings/take-01")
        default:
            Issue.record("Expected capture command for a plain output path.")
        }
    }

    @Test
    func `multiple plain file paths are rejected`() {
        #expect(throws: CommandLineUsageError.self) {
            _ = try CommandLineInterface.parse(arguments: ["one", "two"])
        }
    }

    @Test
    func `config get output-dir is parsed`() throws {
        let command = try CommandLineInterface.parse(arguments: ["config", "get", "output-dir"])

        switch command {
        case .config(.getOutputDir):
            break
        default:
            Issue.record("Expected `config get output-dir` command.")
        }
    }

    @Test
    func `config set output-dir is parsed`() throws {
        let command = try CommandLineInterface.parse(arguments: [
            "config", "set", "output-dir", "~/Music/scap",
        ])

        switch command {
        case .config(.setOutputDir(let path)):
            #expect(path == "~/Music/scap")
        default:
            Issue.record("Expected `config set output-dir` command.")
        }
    }

    @Test
    func `config unset output-dir is parsed`() throws {
        let command = try CommandLineInterface.parse(arguments: ["config", "unset", "output-dir"])

        switch command {
        case .config(.unsetOutputDir):
            break
        default:
            Issue.record("Expected `config unset output-dir` command.")
        }
    }

    @Test
    func `uninstall is parsed`() throws {
        let command = try CommandLineInterface.parse(arguments: ["uninstall"])

        switch command {
        case .uninstall:
            break
        default:
            Issue.record("Expected uninstall command.")
        }
    }

    @Test
    func `uninstall rejects additional arguments`() {
        #expect(throws: CommandLineUsageError.self) {
            _ = try CommandLineInterface.parse(arguments: ["uninstall", "extra"])
        }
    }

    @Test
    func `config requires a supported subcommand`() {
        #expect(throws: CommandLineUsageError.self) {
            _ = try CommandLineInterface.parse(arguments: ["config", "list"])
        }
    }

    @Test
    func `config get output-dir rejects additional arguments`() {
        #expect(throws: CommandLineUsageError.self) {
            _ = try CommandLineInterface.parse(arguments: ["config", "get", "output-dir", "extra"])
        }
    }

    @Test
    func `config set output-dir requires a path`() {
        #expect(throws: CommandLineUsageError.self) {
            _ = try CommandLineInterface.parse(arguments: ["config", "set", "output-dir"])
        }
    }

    @Test
    func `config set output-dir rejects additional arguments`() {
        #expect(throws: CommandLineUsageError.self) {
            _ = try CommandLineInterface.parse(
                arguments: ["config", "set", "output-dir", "~/Music/scap", "extra"],
            )
        }
    }

    @Test
    func `config unset output-dir rejects additional arguments`() {
        #expect(throws: CommandLineUsageError.self) {
            _ = try CommandLineInterface.parse(arguments: [
                "config", "unset", "output-dir", "extra",
            ])
        }
    }
}
