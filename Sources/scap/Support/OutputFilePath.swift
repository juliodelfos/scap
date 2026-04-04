import Foundation

enum OutputFilePath {
    static func makeURL(from rawPath: String?) throws -> URL {
        let currentDirectoryURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        return try makeURL(
            from: rawPath,
            currentDirectoryURL: currentDirectoryURL,
            defaultOutputDirectory: normalizedRequestedPath(rawPath) == nil
                ? AppConfigurationStore.defaultOutputDirectoryURL : currentDirectoryURL,
            now: Date(),
        )
    }

    static func makeURL(
        from rawPath: String?,
        currentDirectoryURL: URL,
        defaultOutputDirectory: URL,
        now: Date,
    ) -> URL {
        let requestedPath = normalizedRequestedPath(rawPath)
        let outputURL: URL =
            if let requestedPath {
                resolveRequestedPath(
                    requestedPath,
                    currentDirectoryURL: currentDirectoryURL,
                    now: now,
                )
            } else {
                defaultOutputDirectory
                    .appendingPathComponent(defaultFileName(now: now))
                    .standardizedFileURL
            }

        if outputURL.pathExtension.lowercased() != "m4a" {
            var normalizedURL = outputURL
            normalizedURL.deletePathExtension()
            normalizedURL.appendPathExtension("m4a")
            return normalizedURL
        }
        return outputURL
    }

    private static func normalizedRequestedPath(_ rawPath: String?) -> String? {
        rawPath.flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func resolveRequestedPath(
        _ requestedPath: String,
        currentDirectoryURL: URL,
        now: Date,
    ) -> URL {
        let expandedPath = NSString(string: requestedPath).expandingTildeInPath
        let candidateURL = URL(fileURLWithPath: expandedPath, relativeTo: currentDirectoryURL)
            .standardizedFileURL

        var isDirectory: ObjCBool = false
        let pathExists = FileManager.default.fileExists(
            atPath: candidateURL.path,
            isDirectory: &isDirectory,
        )
        let shouldTreatAsDirectory = pathExists && isDirectory.boolValue

        if shouldTreatAsDirectory {
            return
                candidateURL
                .appendingPathComponent(defaultFileName(now: now))
                .standardizedFileURL
        }

        return candidateURL
    }

    private static let fileNameFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    private static func defaultFileName(now: Date) -> String {
        "scap-\(fileNameFormatter.string(from: now)).m4a"
    }
}
