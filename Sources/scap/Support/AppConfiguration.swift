import Foundation
import Synchronization

struct AppConfiguration: Codable, Equatable {
    var outputDirectory: String?
}

enum AppConfigurationStore {
    private static let configFileLocation = ConfigFileLocation()

    static func load() throws -> AppConfiguration {
        do {
            let data = try Data(contentsOf: configFileURL)
            do {
                return try JSONDecoder().decode(AppConfiguration.self, from: data)
            } catch {
                throw RuntimeError(
                    "Failed to parse config file at \(configFileURL.path): \(error)",
                    source: "AppConfigurationStore",
                )
            }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return AppConfiguration(outputDirectory: nil)
        } catch {
            throw RuntimeError(
                "Failed to read config file at \(configFileURL.path): \(error)",
                source: "AppConfigurationStore",
            )
        }
    }

    static func save(_ configuration: AppConfiguration) throws {
        try FileManager.default.createDirectory(
            at: configDirectoryURL,
            withIntermediateDirectories: true,
        )
        let data = try JSONEncoder.prettyPrinted.encode(configuration)
        try data.write(to: configFileURL, options: .atomic)
    }

    static func unsetOutputDirectory() throws {
        var configuration = try load()
        configuration.outputDirectory = nil

        if configuration.isEmpty {
            try removeConfigFileIfPresent()
            return
        }

        try save(configuration)
    }

    static var outputDirectoryURL: URL? {
        get throws {
            guard let outputDirectory = try load().outputDirectory, !outputDirectory.isEmpty else {
                return nil
            }
            let expandedPath = NSString(string: outputDirectory).expandingTildeInPath
            return URL(fileURLWithPath: expandedPath).standardizedFileURL
        }
    }

    static var defaultOutputDirectoryURL: URL {
        get throws {
            if let configured = try outputDirectoryURL {
                return configured
            }
            return FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Desktop", isDirectory: true)
                .standardizedFileURL
        }
    }

    static var configFileURL: URL {
        configFileLocation.value
    }

    #if DEBUG
        static func setConfigFileURLForTesting(_ url: URL) {
            configFileLocation.set(url)
        }

        static func resetConfigFileURLForTesting() {
            configFileLocation.reset()
        }
    #endif

    private static var configDirectoryURL: URL {
        configFileURL.deletingLastPathComponent()
    }

    private static func removeConfigFileIfPresent() throws {
        do {
            try FileManager.default.removeItem(at: configFileURL)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        }
    }
}

private final class ConfigFileLocation: Sendable {
    private let overrideURL = Mutex(URL?.none)

    var value: URL {
        overrideURL.withLock { $0 ?? defaultConfigFileURL }
    }

    func reset() {
        overrideURL.withLock { $0 = nil }
    }

    func set(_ url: URL) {
        overrideURL.withLock { $0 = url }
    }

    private var defaultConfigFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("scap", isDirectory: true)
            .appendingPathComponent("config.json")
    }
}

extension AppConfiguration {
    fileprivate var isEmpty: Bool {
        self == AppConfiguration()
    }
}

extension JSONEncoder {
    fileprivate static var prettyPrinted: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}
