import Foundation

/// An external command-line tool the compression pipeline can use.
///
/// `zip`/`unzip` are required — they extract and repack the Office archive.
/// `pngquant` and ImageMagick's `magick` are optional quality upgrades; the
/// pipeline falls back to built-in CoreImage encoders when they are missing.
enum ExternalTool: String, CaseIterable, Identifiable {

    case unzip
    case zip
    case pngquant
    case imagemagick

    var id: String { rawValue }

    /// Display name shown in dependency reports and the Settings UI.
    var name: String { rawValue }

    /// The binary name as found on disk. ImageMagick 7 installs as `magick`,
    /// while the formula (and everything user-facing) is "imagemagick".
    var binaryName: String {
        switch self {
        case .imagemagick: return "magick"
        default: return rawValue
        }
    }

    /// Required tools abort the pipeline when missing; optional tools fall
    /// back to built-in encoders and only reduce output quality.
    var isRequired: Bool {
        switch self {
        case .unzip, .zip: return true
        case .pngquant, .imagemagick: return false
        }
    }

    /// One-line explanation shown in dependency reports and the Settings UI.
    var purpose: String {
        switch self {
        case .unzip: return "Extracts Office files (ZIP archives)"
        case .zip: return "Repacks the compressed document"
        case .pngquant: return "Much smaller PNGs (256-colour quantisation)"
        case .imagemagick: return "Smaller JPEGs (libjpeg chroma subsampling)"
        }
    }

    /// Directories probed for the Homebrew-installed binaries before falling
    /// back to `which`.
    static let searchPaths = ["/opt/homebrew/bin", "/usr/local/bin"]

    /// Directories probed for this tool's binary before falling back to
    /// `which`. The system tools live at fixed paths, so they resolve
    /// independently of the (sometimes minimal) app launch environment.
    var searchPaths: [String] {
        switch self {
        case .unzip, .zip: return ["/usr/bin", "/bin"] + ExternalTool.searchPaths
        case .pngquant, .imagemagick: return ExternalTool.searchPaths
        }
    }

    /// The command that installs this tool, or nil for system-provided tools.
    var installCommand: String? {
        switch self {
        case .unzip, .zip: return nil
        case .pngquant: return "brew install pngquant"
        case .imagemagick: return "brew install imagemagick"
        }
    }

    /// Tools whose binary cannot be resolved, in `CaseIterable` order.
    static func missing(using locator: ToolLocator = .shared) -> [ExternalTool] {
        allCases.filter { locator.path(for: $0) == nil }
    }

    /// Combined install command for several tools, e.g.
    /// `brew install pngquant imagemagick`. Returns nil when none of the
    /// tools is installable (system-provided ones have no install command).
    static func installCommand(for tools: [ExternalTool]) -> String? {
        let formulas = tools.compactMap(\.installCommand).map {
            $0.replacingOccurrences(of: "brew install ", with: "")
        }
        guard !formulas.isEmpty else { return nil }
        return "brew install " + formulas.joined(separator: " ")
    }

    /// Path to the Homebrew binary itself, or nil when Homebrew is missing.
    static func homebrewPath() -> String? {
        ToolLocator.resolveBinary("brew", searchPaths: searchPaths)
    }
}

/// Refreshable cache of resolved binary paths for the external tools.
///
/// Resolution happens lazily on first use and is cached for the lifetime of
/// the locator; call `refresh()` after installing a tool so the next lookup
/// re-checks the filesystem.
final class ToolLocator {

    /// Shared locator used by the pipeline and the UI.
    static let shared = ToolLocator()

    private let searchPaths: [String]?
    private let whichPath: String
    // Value is `String?`: nil inside means "resolved, not found". The outer
    // optional of the dictionary subscript distinguishes cached from not yet
    // looked up.
    private var cache: [ExternalTool: String?] = [:]
    private let lock = NSLock()

    /// - Parameters:
    ///   - searchPaths: Overrides the per-tool probe directories when set.
    ///   - whichPath: Path to a `which`-style resolver used as fallback.
    init(searchPaths: [String]? = nil, whichPath: String = "/usr/bin/which") {
        self.searchPaths = searchPaths
        self.whichPath = whichPath
    }

    /// Resolved binary path for `tool`, or nil when it cannot be found.
    func path(for tool: ExternalTool) -> String? {
        lock.lock()
        if let cached = cache[tool] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let resolved = Self.resolveBinary(tool.binaryName, searchPaths: searchPaths ?? tool.searchPaths, whichPath: whichPath)

        lock.lock()
        cache[tool] = resolved
        lock.unlock()
        return resolved
    }

    /// Forget all cached resolutions so the next lookup re-checks the disk.
    func refresh() {
        lock.lock()
        cache.removeAll()
        lock.unlock()
    }

    /// Resolve a binary name against the search paths, then `which`.
    static func resolveBinary(_ name: String, searchPaths: [String], whichPath: String = "/usr/bin/which") -> String? {
        let fm = FileManager.default
        for dir in searchPaths {
            let candidate = (dir as NSString).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        // Check PATH via `which`
        if let resolved = (try? Process.runWithOutput(executable: whichPath, arguments: [name])).flatMap({ $0 }),
           !resolved.isEmpty {
            return resolved
        }
        return nil
    }
}

extension Process {
    /// Run a process and return its stdout as a string.
    static func runWithOutput(executable: String, arguments: [String]) throws -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (output?.isEmpty == true) ? nil : output
    }
}
