import SwiftUI
import UniformTypeIdentifiers

// ────────────────────────────────────────────────────────────
// DocCompressor — native macOS Office document compressor
//
// Dual-mode: GUI when launched as .app, CLI when run with
// file arguments from the terminal.
// Supports DOCX, PPTX, XLSX — auto-detects format.
// ────────────────────────────────────────────────────────────

@main
struct DocCompressorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var processorState = ProcessorState()

    var body: some Scene {
        // Main window — single instance
        WindowGroup {
            MainView(processorState: processorState, appDelegate: appDelegate)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 550, height: 500)
        // Route external events ("Open With") to the existing window instead
        // of leaving them unrouted, which kept the launch window hidden
        .handlesExternalEvents(matching: ["*"])
        .commands {
            CommandGroup(after: .newItem) {
                Button("Open Document...") {
                    openFilePicker()
                }
                .keyboardShortcut("o")
            }
        }

        // Settings window
        Settings {
            SettingsView()
        }
    }

    // MARK: - File picker

    private func openFilePicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = FormatDetector.supportedUTTypes.compactMap { $0 }

        if panel.runModal() == .OK {
            let paths = panel.urls.map(\.path)
            if !paths.isEmpty {
                processorState.process(files: paths)
            }
        }
    }
}

// MARK: - CLI mode

enum CLI {

    private static func printUsage(to output: UnsafeMutablePointer<FILE>) {
        fputs("Usage: DocCompressor <file.docx|file.pptx|file.xlsx> [options]\n", output)
        fputs("\n", output)
        fputs("Options:\n", output)
        fputs("  --replace          Replace original file\n", output)
        fputs("  --max-width N      Max image width (default: 1920)\n", output)
        fputs("  --max-height N     Max image height (default: 1920)\n", output)
        fputs("  --quality N        JPEG quality 1-100 (default: 85)\n", output)
        fputs("  --no-png-convert   Keep PNG as PNG\n", output)
        fputs("  --keep-unused      Keep unused media\n", output)
        fputs("  --keep-fonts       Keep embedded fonts\n", output)
        fputs("  --keep-ole         Keep OLE objects\n", output)
        fputs("  --no-strip-meta    Keep image metadata\n", output)
        fputs("  --keep-thumbnail   Keep thumbnail uncompressed\n", output)
        fputs("  --verbose          Print detailed progress\n", output)
        fputs("  --check-deps       Check external tools and exit\n", output)
        fputs("  --help             Show help\n", output)
    }

    /// True when the process was launched with DocCompressor's own CLI arguments.
    ///
    /// macOS launches GUI apps with Apple's own arguments (e.g.
    /// `-ApplePersistenceIgnoreState YES`, `-NSDocumentRevisionsDebugMode YES`);
    /// those must not trigger CLI mode, and their value token must not be
    /// mistaken for a file argument either. DocCompressor's own short flags are
    /// only `-v`/`-h` — everything else starting with a single dash is treated
    /// as an Apple argument and skipped together with its value.
    static func isCLILaunch(_ args: [String]) -> Bool {
        var iterator = args.makeIterator()
        while let arg = iterator.next() {
            if arg.hasPrefix("--") { return true }
            if arg == "-v" || arg == "-h" { return true }
            guard arg.hasPrefix("-") else { return true } // a bare path — file argument
            _ = iterator.next() // Apple arguments carry a value; skip it
        }
        return false
    }

    /// Print a dependency report for every external tool.
    /// Returns the process exit code: 0 when all required tools are present,
    /// 1 when a required tool is missing.
    @discardableResult
    static func checkDependencies(
        to output: UnsafeMutablePointer<FILE> = stdout,
        using locator: ToolLocator = .shared
    ) -> Int {
        fputs("DocCompressor dependency check\n\n", output)
        var missingRequired = 0
        for tool in ExternalTool.allCases {
            let name = tool.rawValue.padding(toLength: 11, withPad: " ", startingAt: 0)
            if let path = locator.path(for: tool) {
                fputs("✅ \(name) \(path)\n", output)
            } else {
                fputs("❌ \(name) missing — \(tool.purpose)\n", output)
                if let cmd = tool.installCommand {
                    fputs("               fix: \(cmd)\n", output)
                } else {
                    fputs("               system tool — macOS provides it at /usr/bin\n", output)
                }
                if tool.isRequired { missingRequired += 1 }
            }
        }
        if let brew = ExternalTool.homebrewPath() {
            fputs("\nHomebrew: \(brew)\n", output)
        } else {
            fputs("\nHomebrew: not installed — https://brew.sh\n", output)
        }
        fputs(missingRequired == 0
            ? "\nAll required tools present.\n"
            : "\n\(missingRequired) required tool(s) missing — compression cannot run.\n", output)
        return missingRequired == 0 ? 0 : 1
    }

    static func run() -> Never {
        let args = CommandLine.arguments.dropFirst()

        if args.isEmpty {
            printUsage(to: stderr)
            exit(1)
        }

        var settings = CompressionSettings.default
        var files: [String] = []
        var replaceOriginal = false
        var verbose = false

        var i = args.makeIterator()
        while let arg = i.next() {
            switch arg {
            case "--replace":    replaceOriginal = true
            case "--max-width":
                guard let val = i.next(), let n = Int(val) else {
                    fputs("Error: --max-width requires a number\n", stderr); exit(1)
                }
                settings.maxWidth = n
            case "--max-height":
                guard let val = i.next(), let n = Int(val) else {
                    fputs("Error: --max-height requires a number\n", stderr); exit(1)
                }
                settings.maxHeight = n
            case "--quality":
                guard let val = i.next(), let n = Int(val) else {
                    fputs("Error: --quality requires a number\n", stderr); exit(1)
                }
                settings.jpegQuality = n
            case "--no-png-convert": settings.convertPngToJpg = false
            case "--keep-unused":    settings.removeUnusedMedia = false
            case "--keep-fonts":     settings.removeFonts = false
            case "--keep-ole":       settings.removeOleObjects = false
            case "--no-strip-meta":  settings.stripMetadata = false
            case "--keep-thumbnail": settings.compressThumbnail = false
            case "--verbose", "-v":  verbose = true
            case "--check-deps":
                exit(Int32(checkDependencies()))
            case "--help", "-h":
                printUsage(to: stdout); exit(0)
            default:
                if arg.hasPrefix("-") {
                    fputs("Unknown option: \(arg)\n", stderr); exit(1)
                }
                files.append(arg)
            }
        }

        guard !files.isEmpty else {
            fputs("Error: no input files specified\n", stderr); exit(1)
        }

        // Expand directories into individual files
        var expandedFiles: [(String, DocumentFormat)] = []
        for filePath in files {
            let resolvedPath = NSString(string: filePath).standardizingPath
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: resolvedPath, isDirectory: &isDir)

            if isDir.boolValue {
                let found = FormatDetector.scanDirectory(resolvedPath)
                if found.isEmpty {
                    fputs("No compressible files found in \(resolvedPath)\n", stderr)
                } else {
                    if verbose { fputs("Found \(found.count) file(s) in \(resolvedPath)\n", stderr) }
                    expandedFiles.append(contentsOf: found)
                }
            } else if let format = FormatDetector.detect(filePath: resolvedPath) {
                expandedFiles.append((resolvedPath, format))
            } else {
                fputs("\n❌ Unsupported format: \(URL(fileURLWithPath: resolvedPath).lastPathComponent) (supported: .docx, .pptx, .xlsx)\n", stderr)
            }
        }

        guard !expandedFiles.isEmpty else {
            fputs("Error: no compressible files found\n", stderr); exit(1)
        }

        // Advisory for every optional tool that would improve compression
        for tool in ExternalTool.missing() where !tool.isRequired {
            if let cmd = tool.installCommand {
                fputs("Note: \(tool.purpose) — \(cmd)\n", stderr)
            }
        }

        if expandedFiles.count > 1 {
            fputs("\nProcessing \(expandedFiles.count) file(s)...\n", stderr)
        }

        var hadError = false
        var totalSaved: Int64 = 0

        for (filePath, format) in expandedFiles {
            let url = URL(fileURLWithPath: filePath)

            fputs("\nProcessing [\(format.displayName)]: \(url.lastPathComponent)\n", stderr)

            let processor: CompressionPipeline = {
                switch format {
                case .docx: return DocxProcessor(settings: settings)
                case .pptx: return PptxProcessor(settings: settings)
                case .xlsx: return XlsxProcessor(settings: settings)
                }
            }()

            let result = processor.process(inputPath: filePath, replaceOriginal: replaceOriginal, verbose: verbose, outputPathOverride: nil)

            if result.isSuccess {
                fputs("✅ \(result.summary)\n", stderr)
                totalSaved += result.savedBytes
            } else {
                fputs("❌ \(result.error ?? "Unknown error")\n", stderr)
                hadError = true
            }
        }

        // Batch summary
        if expandedFiles.count > 1 {
            fputs("\nDone: \(expandedFiles.count) file(s), saved \(CompressionResult.formatSize(totalSaved)) total\n", stderr)
        }

        exit(hadError ? 1 : 0)
    }
}
