import Foundation
import Testing

struct ScapCLITests {
    @Test
    func `help from the compiled CLI exits zero and prints usage`() throws {
        let result = try runCLI(arguments: ["--help"])

        #expect(result.terminationStatus == 0)
        #expect(result.stderr.isEmpty)
        #expect(result.stdout.contains("Usage:"))
        #expect(result.stdout.contains("scap --help"))
    }

    @Test
    func `version from the compiled CLI exits zero and prints the version`() throws {
        let result = try runCLI(arguments: ["--version"])

        #expect(result.terminationStatus == 0)
        #expect(result.stderr.isEmpty)
        let version = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(version.wholeMatch(of: /\d+\.\d+\.\d+/) != nil)
    }

    @Test
    func `usage errors from the compiled CLI exit non-zero and print help`() throws {
        let result = try runCLI(arguments: ["--help", "extra"])

        #expect(result.terminationStatus == 1)
        #expect(result.stderr.contains("Error: `--help` does not accept additional arguments."))
        #expect(result.stdout.contains("Usage:"))
        #expect(result.stdout.contains("scap --help"))
    }

    @Test
    func `unknown option from the compiled CLI exits non-zero and prints help`() throws {
        let result = try runCLI(arguments: ["--bogus"])

        #expect(result.terminationStatus == 1)
        #expect(result.stderr.contains("Error: Unknown option `--bogus`."))
        #expect(result.stdout.contains("Usage:"))
        #expect(result.stdout.contains("scap --help"))
    }

    @Test
    func `config get output-dir from the compiled CLI prints a directory`() throws {
        let isolatedHomeDirectory = try makeIsolatedHomeDirectory()
        let result = try runCLI(
            arguments: ["config", "get", "output-dir"],
            environment: [
                "HOME": isolatedHomeDirectory.path,
                "CFFIXED_USER_HOME": isolatedHomeDirectory.path,
            ],
        )

        #expect(result.terminationStatus == 0)
        #expect(result.stderr.isEmpty)
        #expect(
            result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                == isolatedHomeDirectory.appendingPathComponent("Desktop").path,
        )
    }

    private func builtScapExecutableURL() throws -> URL {
        let packageRootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let buildDirectoryURL = packageRootURL.appendingPathComponent(".build", isDirectory: true)
        let fileManager = FileManager.default

        let debugDirectoryCandidates = try fileManager.contentsOfDirectory(
            at: buildDirectoryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles],
        )

        let debugArtifactCandidates =
            debugDirectoryCandidates
            .map {
                $0.appendingPathComponent("debug", isDirectory: true).appendingPathComponent("scap")
            }
            .filter { fileManager.isExecutableFile(atPath: $0.path) }

        if let debugBuildArtifact = try debugArtifactCandidates.max(
            by: mostRecentlyModifiedArtifactOrder,
        ) {
            return debugBuildArtifact
        }

        throw TestError(
            "Could not find built debug scap executable under \(buildDirectoryURL.path).",
        )
    }

    private func runCLI(arguments: [String], environment: [String: String]? = nil) throws
        -> CLIResult
    {
        let process = Process()
        process.executableURL = try builtScapExecutableURL()
        process.arguments = arguments
        if let environment {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) {
                _, new in new
            }
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()
        process.waitUntilExit()

        return try CLIResult(
            terminationStatus: process.terminationStatus,
            stdout: readAll(from: stdoutPipe),
            stderr: readAll(from: stderrPipe),
        )
    }

    private func mostRecentlyModifiedArtifactOrder(_ lhs: URL, _ rhs: URL) throws -> Bool {
        let lhsValues = try lhs.resourceValues(forKeys: [.contentModificationDateKey])
        let rhsValues = try rhs.resourceValues(forKeys: [.contentModificationDateKey])
        let lhsDate = lhsValues.contentModificationDate ?? .distantPast
        let rhsDate = rhsValues.contentModificationDate ?? .distantPast

        if lhsDate != rhsDate {
            return lhsDate < rhsDate
        }

        return lhs.path < rhs.path
    }

    private func readAll(from pipe: Pipe) throws -> String {
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let string = String(data: data, encoding: .utf8) else {
            throw TestError("Failed to decode process output as UTF-8.")
        }
        return string
    }

    private func makeIsolatedHomeDirectory() throws -> URL {
        let homeDirectoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("scap-cli-home-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: homeDirectoryURL, withIntermediateDirectories: true,
        )
        return homeDirectoryURL
    }
}

private struct CLIResult {
    let terminationStatus: Int32
    let stdout: String
    let stderr: String
}

private struct TestError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? {
        message
    }
}
