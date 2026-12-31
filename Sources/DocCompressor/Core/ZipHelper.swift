import Foundation

/// Helper for extracting and repacking ZIP (ZIP) files using the system's
/// built-in /usr/bin/zip and /usr/bin/unzip tools.  No Homebrew needed.
enum ZipHelper {

    // MARK: - Extract

    /// Extract a ZIP file to a temporary directory.
    /// - Parameters:
    ///   - zipPath: Path to the office document file.
    ///   - verbose: Pass `-q` or not.
    /// - Returns: URL of the temporary directory containing extracted contents.
    static func extract(zipPath: String, verbose: Bool = false) throws -> URL {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("doc-compressor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        var extractArgs = ["-o", zipPath, "-d", tmpDir.path]
        if !verbose { extractArgs.insert("-q", at: 0) }
        process.arguments = extractArgs

        let pipe = Pipe()
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()

        if process.terminationStatus != 0 {
            let errorData = pipe.fileHandleForReading.readDataToEndOfFile()
            let errorMessage = String(data: errorData, encoding: .utf8) ?? "unknown unzip error"
            throw ZipError.extractFailed(errorMessage)
        }

        return tmpDir
    }

    // MARK: - Repack

    /// Repack a directory into a ZIP (office document) file.
    /// - Parameters:
    ///   - sourceDir: The extracted ZIP directory.
    ///   - outputPath: Where to write the new office document.
    ///   - verbose: Pass `-q` or not.
    static func repack(sourceDir: URL, outputPath: String, verbose: Bool = false) throws {
        // Use zip with maximum compression (-9), recurse (-r), no directory entries (-D),
        // and skip extra file attributes (-X) for optimal ZIP output.
        // -D avoids storing empty directory entries which bloat the file.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = sourceDir
        var packArgs = ["-9", "-r", "-D", "-X", outputPath, "."]
        if !verbose { packArgs.insert("-q", at: 0) }
        process.arguments = packArgs

        let pipe = Pipe()
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()

        if process.terminationStatus != 0 {
            let errorData = pipe.fileHandleForReading.readDataToEndOfFile()
            let errorMessage = String(data: errorData, encoding: .utf8) ?? "unknown zip error"
            throw ZipError.repackFailed(errorMessage)
        }
    }

    // MARK: - Errors

    enum ZipError: LocalizedError {
        case extractFailed(String)
        case repackFailed(String)

        var errorDescription: String? {
            switch self {
            case .extractFailed(let msg): return "Failed to extract ZIP: \(msg)"
            case .repackFailed(let msg): return "Failed to repack ZIP: \(msg)"
            }
        }
    }
}
