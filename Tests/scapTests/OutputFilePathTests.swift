import Foundation
import Testing

@testable import scap

struct OutputFilePathTests {
    @Test
    func `uses default output filename when path is missing`() throws {
        let paths = try makeTestPaths()
        let outputURL = OutputFilePath.makeURL(
            from: nil,
            currentDirectoryURL: paths.currentDirectoryURL,
            defaultOutputDirectory: paths.defaultOutputDirectory,
            now: fixedDate,
        )
        let filename = outputURL.lastPathComponent
        #expect(outputURL.deletingLastPathComponent().path == paths.defaultOutputDirectory.path)
        #expect(filename.hasPrefix("scap-"))
        #expect(outputURL.pathExtension == "m4a")
        #expect(filename.wholeMatch(of: /^scap-\d{8}-\d{6}\.m4a$/) != nil)
        #expect(filename == "scap-20260320-123456.m4a")
    }

    @Test
    func `adds m4a extension when missing`() throws {
        let paths = try makeTestPaths()
        let outputURL = OutputFilePath.makeURL(
            from: "capture",
            currentDirectoryURL: paths.currentDirectoryURL,
            defaultOutputDirectory: paths.defaultOutputDirectory,
            now: fixedDate,
        )
        #expect(outputURL.lastPathComponent == "capture.m4a")
    }

    @Test
    func `normalizes non-m4a extensions to m4a`() throws {
        let paths = try makeTestPaths()
        let outputURL = OutputFilePath.makeURL(
            from: "capture.wav",
            currentDirectoryURL: paths.currentDirectoryURL,
            defaultOutputDirectory: paths.defaultOutputDirectory,
            now: fixedDate,
        )
        #expect(outputURL.lastPathComponent == "capture.m4a")
    }

    @Test
    func `uses default filename when output path is an existing directory`() throws {
        let paths = try makeTestPaths()
        let outputURL = OutputFilePath.makeURL(
            from: ".",
            currentDirectoryURL: paths.currentDirectoryURL,
            defaultOutputDirectory: paths.defaultOutputDirectory,
            now: fixedDate,
        )

        #expect(outputURL.deletingLastPathComponent().path == paths.currentDirectoryURL.path)
        #expect(outputURL.lastPathComponent == "scap-20260320-123456.m4a")
    }

    @Test
    func `uses configured output-dir when output path is missing`() throws {
        let paths = try makeTestPaths()
        let configuredOutputDirectory = paths.currentDirectoryURL
            .appendingPathComponent("configured-output", isDirectory: true)
            .standardizedFileURL
        let outputURL = OutputFilePath.makeURL(
            from: nil,
            currentDirectoryURL: paths.currentDirectoryURL,
            defaultOutputDirectory: configuredOutputDirectory,
            now: fixedDate,
        )

        #expect(outputURL.deletingLastPathComponent() == configuredOutputDirectory)
        #expect(outputURL.lastPathComponent == "scap-20260320-123456.m4a")
        #expect(outputURL.pathExtension == "m4a")
    }

    @Test
    func `empty path is treated the same as a missing path`() throws {
        let paths = try makeTestPaths()
        let outputURL = OutputFilePath.makeURL(
            from: "",
            currentDirectoryURL: paths.currentDirectoryURL,
            defaultOutputDirectory: paths.defaultOutputDirectory,
            now: fixedDate,
        )

        #expect(outputURL.deletingLastPathComponent().path == paths.defaultOutputDirectory.path)
        #expect(outputURL.lastPathComponent == "scap-20260320-123456.m4a")
    }

    @Test
    func `expands a tilde path before normalizing the extension`() throws {
        let paths = try makeTestPaths()
        let relativeDirectoryName = "scap-output-\(UUID().uuidString)"
        let outputURL = OutputFilePath.makeURL(
            from: "~/\(relativeDirectoryName)/capture.wav",
            currentDirectoryURL: paths.currentDirectoryURL,
            defaultOutputDirectory: paths.defaultOutputDirectory,
            now: fixedDate,
        )

        let expectedURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(relativeDirectoryName, isDirectory: true)
            .appendingPathComponent("capture.m4a")
            .standardizedFileURL
        #expect(outputURL == expectedURL)
    }

    @Test
    func `keeps an uppercase m4a extension`() throws {
        let paths = try makeTestPaths()
        let outputURL = OutputFilePath.makeURL(
            from: "capture.M4A",
            currentDirectoryURL: paths.currentDirectoryURL,
            defaultOutputDirectory: paths.defaultOutputDirectory,
            now: fixedDate,
        )

        #expect(outputURL.lastPathComponent == "capture.M4A")
    }

    @Test
    func `relative subpaths resolve from the current directory`() throws {
        let paths = try makeTestPaths()
        let outputURL = OutputFilePath.makeURL(
            from: "subdir/out.wav",
            currentDirectoryURL: paths.currentDirectoryURL,
            defaultOutputDirectory: paths.defaultOutputDirectory,
            now: fixedDate,
        )

        let expectedURL = paths.currentDirectoryURL
            .appendingPathComponent("subdir", isDirectory: true)
            .appendingPathComponent("out.m4a")
            .standardizedFileURL
        #expect(outputURL == expectedURL)
    }
}

private let fixedDate = Calendar.current.date(
    from: DateComponents(
        year: 2026,
        month: 3,
        day: 20,
        hour: 12,
        minute: 34,
        second: 56,
    ),
)!

private func makeTestPaths() throws -> (currentDirectoryURL: URL, defaultOutputDirectory: URL) {
    let rootURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("scap-output-path-tests-\(UUID().uuidString)", isDirectory: true)
    let currentDirectoryURL = rootURL.appendingPathComponent("current", isDirectory: true)
    let defaultOutputDirectory = rootURL.appendingPathComponent("Desktop", isDirectory: true)

    try FileManager.default.createDirectory(
        at: currentDirectoryURL,
        withIntermediateDirectories: true,
    )
    try FileManager.default.createDirectory(
        at: defaultOutputDirectory,
        withIntermediateDirectories: true,
    )

    return (currentDirectoryURL, defaultOutputDirectory)
}
