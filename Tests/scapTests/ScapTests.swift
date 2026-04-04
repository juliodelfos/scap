import Foundation
import Testing

@testable import scap

struct ScapTests {
    @Test
    func `help command invokes the help handler`() async throws {
        let helpCalls = Locked<Int>(0)

        try await Scap.run(
            arguments: ["--help"],
            dependencies: .init(
                helpHandler: {
                    helpCalls.withLock { $0 += 1 }
                },
                versionHandler: {
                    Issue.record("version handler should not run")
                },
                configHandler: { _ in
                    Issue.record("config handler should not run")
                },
                stdoutPCMRunner: {
                    Issue.record("stdout PCM runner should not run")
                },
                captureRunner: { _ in
                    Issue.record("capture runner should not run")
                },
            ),
        )

        #expect(helpCalls.value == 1)
    }

    @Test
    func `version command invokes the version handler`() async throws {
        let versionCalls = Locked<Int>(0)

        try await Scap.run(
            arguments: ["--version"],
            dependencies: .init(
                helpHandler: {
                    Issue.record("help handler should not run")
                },
                versionHandler: {
                    versionCalls.withLock { $0 += 1 }
                },
                configHandler: { _ in
                    Issue.record("config handler should not run")
                },
                stdoutPCMRunner: {
                    Issue.record("stdout PCM runner should not run")
                },
                captureRunner: { _ in
                    Issue.record("capture runner should not run")
                },
            ),
        )

        #expect(versionCalls.value == 1)
    }

    @Test
    func `capture command forwards an explicit output path`() async throws {
        let capturedPaths = Locked<String?>(nil)

        try await Scap.run(
            arguments: ["recordings/take-01"],
            dependencies: .init(
                helpHandler: {},
                versionHandler: {},
                configHandler: { _ in
                    Issue.record("config handler should not run")
                },
                stdoutPCMRunner: {
                    Issue.record("stdout PCM runner should not run")
                },
                captureRunner: { requestedPath in
                    capturedPaths.set(requestedPath)
                },
            ),
        )

        #expect(capturedPaths.value == "recordings/take-01")
    }

    @Test
    func `stdout PCM mode selects the stdout runner`() async throws {
        let stdoutCalls = Locked<Int>(0)

        try await Scap.run(
            arguments: ["-"],
            dependencies: .init(
                helpHandler: {},
                versionHandler: {},
                configHandler: { _ in
                    Issue.record("config handler should not run")
                },
                stdoutPCMRunner: {
                    stdoutCalls.withLock { $0 += 1 }
                },
                captureRunner: { _ in
                    Issue.record("capture runner should not run")
                },
            ),
        )

        #expect(stdoutCalls.value == 1)
    }

    @Test
    func `uninstall command invokes the uninstall handler`() async throws {
        let uninstallCalls = Locked<Int>(0)

        try await Scap.run(
            arguments: ["uninstall"],
            dependencies: .init(
                helpHandler: {},
                versionHandler: {},
                configHandler: { _ in
                    Issue.record("config handler should not run")
                },
                uninstallHandler: {
                    uninstallCalls.withLock { $0 += 1 }
                },
                stdoutPCMRunner: {
                    Issue.record("stdout PCM runner should not run")
                },
                captureRunner: { _ in
                    Issue.record("capture runner should not run")
                },
            ),
        )

        #expect(uninstallCalls.value == 1)
    }

    @Test
    func `handle uninstall removes binary and config directory`() throws {
        let paths = try makeScapConfigTestPaths()
        let binaryURL = paths.rootURL.appendingPathComponent("scap")
        try Data().write(to: binaryURL)

        let stderr = Locked<[String]>([])

        try withTestConfigFileURL(paths.configFileURL) {
            try FileManager.default.createDirectory(
                at: paths.configFileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true,
            )
            try Data().write(to: paths.configFileURL)

            try Scap.handleUninstallCommand(
                executableURL: binaryURL,
                stderr: { message in stderr.withLock { $0.append(message) } },
            )
        }

        #expect(!FileManager.default.fileExists(atPath: binaryURL.path))
        #expect(
            !FileManager.default.fileExists(
                atPath: paths.configFileURL.deletingLastPathComponent().path,
            ),
        )
        #expect(stderr.value.count == 2)
        #expect(stderr.value[0].contains("Uninstalled scap from "))
        #expect(stderr.value[1].contains("Removed "))
    }

    @Test
    func `handle uninstall with no config directory removes only binary`() throws {
        let paths = try makeScapConfigTestPaths()
        let binaryURL = paths.rootURL.appendingPathComponent("scap")
        try Data().write(to: binaryURL)

        let stderr = Locked<[String]>([])

        try withTestConfigFileURL(paths.configFileURL) {
            try Scap.handleUninstallCommand(
                executableURL: binaryURL,
                stderr: { message in stderr.withLock { $0.append(message) } },
            )
        }

        #expect(!FileManager.default.fileExists(atPath: binaryURL.path))
        #expect(stderr.value.count == 1)
        #expect(stderr.value[0].contains("Uninstalled scap from "))
    }

    @Test
    func `top-level usage errors print the error, show help, and exit non-zero`() {
        let stderr = Locked<[String]>([])
        let helpCalls = Locked<Int>(0)
        let exitCodes = Locked<[Int32]>([])

        Scap.handleTopLevelError(
            CommandLineUsageError(message: "Bad flag"),
            errorWriter: { message in stderr.withLock { $0.append(message) } },
            helpHandler: {
                helpCalls.withLock { $0 += 1 }
            },
            exitHandler: { code in exitCodes.withLock { $0.append(code) } },
        )

        #expect(stderr.value == ["Error: Bad flag"])
        #expect(helpCalls.value == 1)
        #expect(exitCodes.value == [1])
    }

    @Test
    func `top-level runtime errors print the error and exit without help`() {
        let stderr = Locked<[String]>([])
        let helpCalls = Locked<Int>(0)
        let exitCodes = Locked<[Int32]>([])

        Scap.handleTopLevelError(
            RuntimeError("Recorder failed", source: "Scap"),
            errorWriter: { message in stderr.withLock { $0.append(message) } },
            helpHandler: {
                helpCalls.withLock { $0 += 1 }
            },
            exitHandler: { code in exitCodes.withLock { $0.append(code) } },
        )

        #expect(stderr.value == ["Error: Recorder failed"])
        #expect(helpCalls.value == 0)
        #expect(exitCodes.value == [1])
    }

    @Test
    func `interactive terminals are rejected for stdout PCM mode`() {
        #expect(throws: RuntimeError.self) {
            try Scap.ensureStdoutIsNotInteractiveTerminal(isInteractiveTerminal: { true })
        }
    }

    @Test
    func `non-interactive stdout is allowed for stdout PCM mode`() throws {
        try Scap.ensureStdoutIsNotInteractiveTerminal(isInteractiveTerminal: { false })
    }

    @Test
    func `config command forwards to the config handler`() async throws {
        let capturedCommand = Locked<ConfigCommand?>(nil)

        try await Scap.run(
            arguments: ["config", "get", "output-dir"],
            dependencies: .init(
                helpHandler: {},
                versionHandler: {},
                configHandler: { command in
                    capturedCommand.set(command)
                },
                stdoutPCMRunner: {},
                captureRunner: { _ in },
            ),
        )

        switch capturedCommand.value {
        case .some(.getOutputDir):
            break
        default:
            Issue.record("expected config get output-dir command")
        }
    }

    @Test
    func `handle config set output-dir writes the normalized path`() throws {
        let paths = try makeScapConfigTestPaths()
        let stdout = Locked<[String]>([])
        let stderr = Locked<[String]>([])

        try withTestConfigFileURL(paths.configFileURL) {
            try Scap.handleConfigCommand(
                .setOutputDir(paths.rootURL.appendingPathComponent("captures").path),
                stdout: { message in stdout.withLock { $0.append(message) } },
                stderr: { message in stderr.withLock { $0.append(message) } },
            )
        }

        #expect(
            stdout.value == [
                paths.rootURL.appendingPathComponent("captures").standardizedFileURL.path
            ],
        )
        #expect(stderr.value.isEmpty)
    }

    @Test
    func `handle config get output-dir writes the configured directory`() throws {
        let paths = try makeScapConfigTestPaths()
        let configuredOutputDirectory = "~/scap-config-get-\(UUID().uuidString)"
        let stdout = Locked<[String]>([])

        try withTestConfigFileURL(paths.configFileURL) {
            try AppConfigurationStore.save(
                AppConfiguration(outputDirectory: configuredOutputDirectory),
            )
            try Scap.handleConfigCommand(
                .getOutputDir,
                stdout: { message in stdout.withLock { $0.append(message) } },
                stderr: { _ in },
            )
        }

        let expectedPath = URL(
            fileURLWithPath: NSString(string: configuredOutputDirectory).expandingTildeInPath,
        ).standardizedFileURL.path
        #expect(stdout.value == [expectedPath])
    }

    @Test
    func `handle config get output-dir writes the default directory when output-dir is unset`()
        throws
    {
        let paths = try makeScapConfigTestPaths()
        let stdout = Locked<[String]>([])
        let stderr = Locked<[String]>([])

        try withTestConfigFileURL(paths.configFileURL) {
            try Scap.handleConfigCommand(
                .getOutputDir,
                stdout: { message in stdout.withLock { $0.append(message) } },
                stderr: { message in stderr.withLock { $0.append(message) } },
            )
        }

        #expect(stdout.value.count == 1)
        #expect(stdout.value[0].contains("/Desktop"))
        #expect(stderr.value.isEmpty)
    }

    @Test
    func `handle config unset output-dir writes a status message to stderr`() throws {
        let paths = try makeScapConfigTestPaths()
        let stderr = Locked<[String]>([])

        try withTestConfigFileURL(paths.configFileURL) {
            try AppConfigurationStore.save(
                AppConfiguration(
                    outputDirectory: paths.rootURL.appendingPathComponent("captures").path,
                ),
            )
            try Scap.handleConfigCommand(
                .unsetOutputDir,
                stdout: { _ in },
                stderr: { message in stderr.withLock { $0.append(message) } },
            )
        }

        #expect(stderr.value.count == 1)
        #expect(stderr.value[0].contains("Unset output-dir."))
        #expect(stderr.value[0].contains("/Desktop"))
    }
}

private func makeScapConfigTestPaths() throws -> (rootURL: URL, configFileURL: URL) {
    let rootURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("scap-cli-config-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
    let configFileURL =
        rootURL
        .appendingPathComponent(".config/scap", isDirectory: true)
        .appendingPathComponent("config.json")
    return (rootURL, configFileURL)
}
