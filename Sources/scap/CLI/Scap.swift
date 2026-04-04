import AVFoundation
import Darwin
import Foundation

@main
struct Scap {
    private static let stdoutPCMMarker = "-"
    private static let stdoutPCMSampleRate = 48000.0
    private static let stdoutPCMChannels: AVAudioChannelCount = 2

    static func main() async {
        do {
            try await run(arguments: Array(CommandLine.arguments.dropFirst()))
        } catch {
            handleTopLevelError(error)
        }
    }

    struct RunDependencies {
        var helpHandler: @Sendable () -> Void = CommandLineInterface.printHelp
        var versionHandler: @Sendable () -> Void = CommandLineInterface.printVersion
        var configHandler: @Sendable (ConfigCommand) throws -> Void = Scap.handleConfigCommand
        var uninstallHandler: @Sendable () throws -> Void = Scap.handleUninstallCommand

        var stdoutPCMRunner: @Sendable () async throws -> Void = runStdoutPCMCapture
        var captureRunner: @Sendable (String?) async throws -> Void = runCaptureCommand
    }

    static func run(
        arguments: [String],
        dependencies: RunDependencies = RunDependencies(),
    ) async throws {
        switch try CommandLineInterface.parse(arguments: arguments) {
        case .help:
            dependencies.helpHandler()
        case .version:
            dependencies.versionHandler()
        case .config(let configCommand):
            try dependencies.configHandler(configCommand)
        case .uninstall:
            try dependencies.uninstallHandler()
        case .capture(let requestedPath):
            if requestedPath == stdoutPCMMarker {
                try await dependencies.stdoutPCMRunner()
            } else {
                try await dependencies.captureRunner(requestedPath)
            }
        }
    }

    static func handleConfigCommand(
        _ command: ConfigCommand,
    ) throws {
        try handleConfigCommand(
            command,
            stdout: ConsoleOutput.writeStdout,
            stderr: ConsoleOutput.writeStderr,
        )
    }

    static func handleConfigCommand(
        _ command: ConfigCommand,
        stdout: @escaping @Sendable (String) -> Void = ConsoleOutput.writeStdout,
        stderr: @escaping @Sendable (String) -> Void = ConsoleOutput.writeStderr,
    ) throws {
        switch command {
        case .getOutputDir:
            try stdout(defaultOutputDirectoryPath())
        case .setOutputDir(let path):
            let expandedPath = NSString(string: path).expandingTildeInPath
            let normalizedURL = URL(fileURLWithPath: expandedPath).standardizedFileURL
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: normalizedURL.path, isDirectory: &isDirectory)
            {
                guard isDirectory.boolValue else {
                    throw CommandLineUsageError(
                        message: "'\(normalizedURL.path)' is not a directory.",
                    )
                }
            }
            try AppConfigurationStore.save(AppConfiguration(outputDirectory: normalizedURL.path))
            stdout(normalizedURL.path)
        case .unsetOutputDir:
            try AppConfigurationStore.unsetOutputDirectory()
            try stderr("Unset output-dir. Using \(defaultOutputDirectoryPath()) by default.")
        }
    }

    static func handleUninstallCommand() throws {
        guard let executableURL = Bundle.main.executableURL else {
            throw RuntimeError("Could not determine executable path.", source: "Scap")
        }
        try handleUninstallCommand(
            executableURL: executableURL.standardizedFileURL,
            stderr: ConsoleOutput.writeStderr,
        )
    }

    static func handleUninstallCommand(
        executableURL: URL,
        stderr: @escaping @Sendable (String) -> Void = ConsoleOutput.writeStderr,
    ) throws {
        do {
            try FileManager.default.removeItem(at: executableURL)
            stderr("Uninstalled scap from \(abbreviatingWithTilde(executableURL.path))")
        } catch {
            throw RuntimeError(
                "Failed to remove binary at \(executableURL.path): \(error)",
                source: "Scap",
            )
        }

        let configDirURL = AppConfigurationStore.configFileURL.deletingLastPathComponent()
        do {
            try FileManager.default.removeItem(at: configDirURL)
            stderr("Removed \(abbreviatingWithTilde(configDirURL.path))")
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            // Config directory doesn't exist; nothing to remove.
        } catch {
            throw RuntimeError(
                "Failed to remove config directory at \(configDirURL.path): \(error)",
                source: "Scap",
            )
        }
    }

    private static func abbreviatingWithTilde(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }

    private static func runStdoutPCMCapture() async throws {
        try ensureStdoutIsNotInteractiveTerminal()
        signal(SIGPIPE, SIG_IGN)
        try await CaptureCommand(
            recorderFactory: {
                SystemAudioRecorder(
                    outputURL: FileManager.default.temporaryDirectory,
                    writerFactory: { _, _ in
                        StdoutPCMWriter(
                            failureHandler: { _ in
                                kill(getpid(), SIGTERM)
                            },
                        )
                    },
                    outputFormatFactory: { _ in
                        try makeStdoutPCMFormat()
                    },
                )
            },
            statusLineFactory: { _ in nil },
            completionHandler: nil,
        ).run()
    }

    private static func makeStdoutPCMFormat() throws -> AVAudioFormat {
        guard
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: stdoutPCMSampleRate,
                channels: stdoutPCMChannels,
                interleaved: true,
            )
        else {
            throw RuntimeError("Failed to create stdout PCM format.", source: "Scap")
        }
        return format
    }

    private static func runCaptureCommand(requestedPath: String?) async throws {
        let outputURL = try OutputFilePath.makeURL(from: requestedPath)
        try await CaptureCommand(
            outputURL: outputURL,
            recorderFactory: { SystemAudioRecorder(outputURL: outputURL) },
        ).run()
    }

    private static func defaultOutputDirectoryPath() throws -> String {
        try AppConfigurationStore.defaultOutputDirectoryURL.path
    }

    static func handleTopLevelError(
        _ error: Error,
        errorWriter: @escaping @Sendable (String) -> Void = ConsoleOutput.writeErrorStderr,
        helpHandler: @escaping @Sendable () -> Void = CommandLineInterface.printHelp,
        exitHandler: @escaping @Sendable (Int32) -> Void = { code in exit(code) },
    ) {
        errorWriter("Error: \(ConsoleOutput.userFacingErrorDescription(error))")
        if error is CommandLineUsageError {
            helpHandler()
        }
        exitHandler(1)
    }

    static func ensureStdoutIsNotInteractiveTerminal(
        isInteractiveTerminal: @escaping @Sendable () -> Bool = { isatty(STDOUT_FILENO) != 0 },
    ) throws {
        guard !isInteractiveTerminal() else {
            throw RuntimeError(
                "Refusing to write raw PCM to an interactive terminal. Pipe or redirect stdout.",
                source: "Scap",
            )
        }
    }
}
