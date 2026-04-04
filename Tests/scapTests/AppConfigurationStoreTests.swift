import Foundation
import Testing

@testable import scap

struct AppConfigurationStoreTests {
    @Test
    func `load returns an empty configuration when config file is missing`() throws {
        let paths = try makeConfigStoreTestPaths()

        try withTestConfigFileURL(paths.configFileURL) {
            let configuration = try AppConfigurationStore.load()
            #expect(configuration.outputDirectory == nil)
            #expect(try AppConfigurationStore.outputDirectoryURL == nil)
        }
    }

    @Test
    func `save and load preserve output-dir`() throws {
        let paths = try makeConfigStoreTestPaths()
        let outputDirectory = paths.rootURL.appendingPathComponent("captures", isDirectory: true)

        try withTestConfigFileURL(paths.configFileURL) {
            try AppConfigurationStore.save(AppConfiguration(outputDirectory: outputDirectory.path))

            let configuration = try AppConfigurationStore.load()
            #expect(configuration.outputDirectory == outputDirectory.path)
            #expect(
                try AppConfigurationStore.outputDirectoryURL?.path
                    == outputDirectory.standardizedFileURL.path,
            )

            let persistedData = try Data(contentsOf: paths.configFileURL)
            let persistedText = try #require(String(data: persistedData, encoding: .utf8))
            #expect(persistedText.contains("\"outputDirectory\""))
            #expect(persistedText.contains(outputDirectory.path))
        }
    }

    @Test
    func `outputDirectoryURL expands a tilde path`() throws {
        let paths = try makeConfigStoreTestPaths()
        let relativeDirectoryName = "scap-output-dir-\(UUID().uuidString)"
        let tildePath = "~/\(relativeDirectoryName)"
        let expectedURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(relativeDirectoryName, isDirectory: true)
            .standardizedFileURL

        try withTestConfigFileURL(paths.configFileURL) {
            try AppConfigurationStore.save(AppConfiguration(outputDirectory: tildePath))

            #expect(try AppConfigurationStore.outputDirectoryURL?.path == expectedURL.path)
        }
    }

    @Test
    func `unset removes the config file when output-dir is the only setting`() throws {
        let paths = try makeConfigStoreTestPaths()
        let outputDirectory = paths.rootURL.appendingPathComponent("captures", isDirectory: true)

        try withTestConfigFileURL(paths.configFileURL) {
            try AppConfigurationStore.save(AppConfiguration(outputDirectory: outputDirectory.path))
            #expect(FileManager.default.fileExists(atPath: paths.configFileURL.path))

            try AppConfigurationStore.unsetOutputDirectory()

            #expect(FileManager.default.fileExists(atPath: paths.configFileURL.path) == false)
            #expect(try AppConfigurationStore.outputDirectoryURL == nil)
        }
    }

    @Test
    func `load surfaces a parse error for malformed JSON`() throws {
        let paths = try makeConfigStoreTestPaths()
        try FileManager.default.createDirectory(
            at: paths.configFileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
        )
        try Data("{".utf8).write(to: paths.configFileURL, options: .atomic)

        try withTestConfigFileURL(paths.configFileURL) {
            #expect(throws: RuntimeError.self) {
                _ = try AppConfigurationStore.load()
            }
        }
    }

    @Test
    func `load surfaces a read error when the config path is not a file`() throws {
        let paths = try makeConfigStoreTestPaths()
        try FileManager.default.createDirectory(
            at: paths.configFileURL, withIntermediateDirectories: true,
        )

        try withTestConfigFileURL(paths.configFileURL) {
            #expect(throws: RuntimeError.self) {
                _ = try AppConfigurationStore.load()
            }
        }
    }

    @Test
    func `save fails when the config directory cannot be created`() throws {
        let paths = try makeConfigStoreTestPaths()
        let blockingDirectoryURL = paths.rootURL.appendingPathComponent("blocked")
        let configFileURL = blockingDirectoryURL.appendingPathComponent("config.json")
        FileManager.default.createFile(atPath: blockingDirectoryURL.path, contents: Data())

        try withTestConfigFileURL(configFileURL) {
            #expect(throws: Error.self) {
                try AppConfigurationStore.save(AppConfiguration(outputDirectory: "/tmp/out"))
            }
        }
    }
}

private func makeConfigStoreTestPaths() throws -> (rootURL: URL, configFileURL: URL) {
    let rootURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("scap-config-store-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
    let configDirectoryURL = rootURL.appendingPathComponent(".config/scap", isDirectory: true)
    let configFileURL = configDirectoryURL.appendingPathComponent("config.json")
    return (rootURL, configFileURL)
}
