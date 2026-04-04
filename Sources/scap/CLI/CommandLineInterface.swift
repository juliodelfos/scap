import Foundation

enum ScapCommand {
    case help
    case version
    case capture(String?)
    case config(ConfigCommand)
    case uninstall
}

enum ConfigCommand {
    case getOutputDir
    case setOutputDir(String)
    case unsetOutputDir
}

struct CommandLineUsageError: LocalizedError {
    let message: String

    var errorDescription: String? {
        message
    }
}

enum CommandLineInterface {
    static let version = "1.0.1"

    static func parse(arguments: [String]) throws -> ScapCommand {
        guard let firstArgument = arguments.first else {
            return .capture(nil)
        }

        switch firstArgument {
        case "-h", "--help":
            guard arguments.count == 1 else {
                throw CommandLineUsageError(
                    message: "`--help` does not accept additional arguments.",
                )
            }
            return .help
        case "-v", "--version":
            guard arguments.count == 1 else {
                throw CommandLineUsageError(
                    message: "`--version` does not accept additional arguments.",
                )
            }
            return .version
        case "--":
            let remainingArguments = Array(arguments.dropFirst())
            switch remainingArguments.count {
            case 0:
                return .capture(nil)
            case 1:
                return .capture(remainingArguments[0])
            default:
                throw CommandLineUsageError(
                    message: "Only one optional output path may be provided.",
                )
            }
        case "config":
            return try parseConfigCommand(Array(arguments.dropFirst()))
        case "uninstall":
            guard arguments.count == 1 else {
                throw CommandLineUsageError(
                    message: "`uninstall` does not accept additional arguments.",
                )
            }
            return .uninstall
        default:
            if firstArgument.hasPrefix("-"), firstArgument != "-" {
                throw CommandLineUsageError(
                    message:
                        "Unknown option `\(firstArgument)`. Use `--help` for usage information.",
                )
            }
            guard arguments.count == 1 else {
                throw CommandLineUsageError(
                    message: "Only one optional output path may be provided.",
                )
            }
            return .capture(firstArgument)
        }
    }

    private static func parseConfigCommand(_ arguments: [String]) throws -> ScapCommand {
        guard let action = arguments.first else {
            throw CommandLineUsageError(
                message: "`config` requires a subcommand: `get`, `set`, or `unset`.",
            )
        }

        switch action {
        case "get":
            guard arguments.count == 2, arguments[1] == "output-dir" else {
                throw CommandLineUsageError(message: "Usage: `scap config get output-dir`.")
            }
            return .config(.getOutputDir)
        case "set":
            guard arguments.count == 3, arguments[1] == "output-dir" else {
                throw CommandLineUsageError(message: "Usage: `scap config set output-dir <path>`.")
            }
            return .config(.setOutputDir(arguments[2]))
        case "unset":
            guard arguments.count == 2, arguments[1] == "output-dir" else {
                throw CommandLineUsageError(message: "Usage: `scap config unset output-dir`.")
            }
            return .config(.unsetOutputDir)
        default:
            throw CommandLineUsageError(
                message: "Unknown config subcommand `\(action)`. Use `get`, `set`, or `unset`.",
            )
        }
    }

    static func printHelp() {
        let helpText = """
            scap \(version)

            A command-line tool for recording system audio on macOS.

            Usage:
              scap [output-path]
              scap config get output-dir
              scap config set output-dir <path>
              scap config unset output-dir
              scap uninstall
              scap --help
              scap --version

            Arguments:
              output-path    Optional destination file path or existing directory.
                             The `.m4a` extension is enforced; other extensions are
                             replaced. Use `-` to write raw interleaved f32le PCM
                             to stdout.

            Commands:
              uninstall      Remove the scap binary and its config directory.

            Options:
              -h, --help     Show this help message and exit.
              -v, --version  Show the current version and exit.

            Notes:
              - Without an output path, recordings are saved to `~/Desktop` by default.
              - `scap -` writes raw interleaved f32le PCM to stdout at 48kHz stereo.
              - `output-dir` accepts a directory path such as `~/Music/scap`.
              - Config is saved to `~/.config/scap/config.json`.
              - Press Ctrl+C to stop recording.
              - On the first recording attempt, macOS may show a dialog to grant system audio recording permission.
              - If access is denied, enable `System Audio Recording` for your
                terminal app in `System Settings > Privacy & Security`.
            """
        print(helpText)
    }

    static func printVersion() {
        print(version)
    }
}
