import Foundation
import Testing
@testable import DocCompressor

/// Makes a minimal executable shell script at the given path.
private func makeExecutable(at url: URL) throws {
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
}

@Suite("ExternalTool resolution")
struct ExternalToolResolutionTests {

    @Test("Resolves a binary in the search paths")
    func resolvesFromSearchPath() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dc-tools-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        try makeExecutable(at: dir.appendingPathComponent("pngquant"))
        let locator = ToolLocator(searchPaths: [dir.path], whichPath: "/usr/bin/dc-nonexistent-which")

        #expect(locator.path(for: .pngquant) == dir.appendingPathComponent("pngquant").path)
    }

    @Test("ImageMagick resolves under its binary name `magick`")
    func imagemagickBinaryName() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dc-tools-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        try makeExecutable(at: dir.appendingPathComponent("magick"))
        let locator = ToolLocator(searchPaths: [dir.path], whichPath: "/usr/bin/dc-nonexistent-which")

        #expect(ExternalTool.imagemagick.binaryName == "magick")
        #expect(locator.path(for: .imagemagick) == dir.appendingPathComponent("magick").path)
    }

    @Test("Non-executable file is not resolved")
    func ignoresNonExecutable() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dc-tools-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        try Data("not executable".utf8).write(to: dir.appendingPathComponent("magick"))
        let locator = ToolLocator(searchPaths: [dir.path], whichPath: "/usr/bin/dc-nonexistent-which")

        #expect(locator.path(for: .imagemagick) == nil)
    }

    @Test("Missing tool resolves to nil")
    func missingToolIsNil() {
        let locator = ToolLocator(searchPaths: [], whichPath: "/usr/bin/dc-nonexistent-which")
        #expect(locator.path(for: .pngquant) == nil)
        #expect(locator.path(for: .unzip) == nil)
    }

    @Test("System tools resolve without touching PATH")
    func systemToolsResolveIndependently() {
        // zip/unzip are probed at their fixed /usr/bin (and /bin) locations,
        // so resolution does not depend on the launch environment's PATH.
        let locator = ToolLocator(whichPath: "/usr/bin/dc-nonexistent-which")
        #expect(locator.path(for: .zip) == "/usr/bin/zip")
        #expect(locator.path(for: .unzip) == "/usr/bin/unzip")
    }

    @Test("Refresh picks up a tool installed after the first lookup")
    func refreshFindsNewTool() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dc-tools-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let locator = ToolLocator(searchPaths: [dir.path], whichPath: "/usr/bin/dc-nonexistent-which")
        #expect(locator.path(for: .pngquant) == nil) // cached as missing

        try makeExecutable(at: dir.appendingPathComponent("pngquant"))
        locator.refresh()

        #expect(locator.path(for: .pngquant) != nil)
    }

    @Test("missing() keeps CaseIterable order")
    func missingKeepsOrder() throws {
        let empty = ToolLocator(searchPaths: [], whichPath: "/usr/bin/dc-nonexistent-which")
        #expect(ExternalTool.missing(using: empty) == [.unzip, .zip, .pngquant, .imagemagick])

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dc-tools-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try makeExecutable(at: dir.appendingPathComponent("unzip"))
        try makeExecutable(at: dir.appendingPathComponent("zip"))
        try makeExecutable(at: dir.appendingPathComponent("pngquant"))
        let partial = ToolLocator(searchPaths: [dir.path], whichPath: "/usr/bin/dc-nonexistent-which")
        #expect(ExternalTool.missing(using: partial) == [.imagemagick])
    }

    @Test("Required tools are the system zip pair")
    func requiredTools() {
        #expect(ExternalTool.unzip.isRequired)
        #expect(ExternalTool.zip.isRequired)
        #expect(!ExternalTool.pngquant.isRequired)
        #expect(!ExternalTool.imagemagick.isRequired)
    }
}

@Suite("ExternalTool install commands")
struct ExternalToolInstallCommandTests {

    @Test("Single install command text")
    func singleCommand() {
        #expect(ExternalTool.pngquant.installCommand == "brew install pngquant")
        #expect(ExternalTool.imagemagick.installCommand == "brew install imagemagick")
    }

    @Test("System tools have no install command")
    func systemToolsHaveNoCommand() {
        #expect(ExternalTool.zip.installCommand == nil)
        #expect(ExternalTool.unzip.installCommand == nil)
    }

    @Test("Combined install command lists all formulas")
    func combinedCommand() {
        #expect(ExternalTool.installCommand(for: [.pngquant, .imagemagick]) == "brew install pngquant imagemagick")
        #expect(ExternalTool.installCommand(for: [.pngquant]) == "brew install pngquant")
    }

    @Test("Combined command is nil when nothing is installable")
    func combinedCommandNil() {
        #expect(ExternalTool.installCommand(for: [.zip, .unzip]) == nil)
        #expect(ExternalTool.installCommand(for: []) == nil)
    }
}

@Suite("CLI launch detection")
struct CLILaunchDetectionTests {

    @Test("Empty arguments mean GUI launch")
    func emptyArgs() {
        #expect(!CLI.isCLILaunch([]))
    }

    @Test("File arguments mean CLI launch")
    func fileArgs() {
        #expect(CLI.isCLILaunch(["file.docx"]))
        #expect(CLI.isCLILaunch(["/tmp/a.pptx", "b.xlsx"]))
    }

    @Test("Any -- flag means CLI launch")
    func longFlags() {
        #expect(CLI.isCLILaunch(["--verbose"]))
        #expect(CLI.isCLILaunch(["--replace"]))
        #expect(CLI.isCLILaunch(["--check-deps"]))
    }

    @Test("Short flags -v and -h mean CLI launch")
    func shortFlags() {
        #expect(CLI.isCLILaunch(["-v"]))
        #expect(CLI.isCLILaunch(["-h"]))
    }

    @Test("Apple launch arguments and their value are skipped")
    func appleArgumentsSkipped() {
        #expect(!CLI.isCLILaunch(["-ApplePersistenceIgnoreState", "YES"]))
        #expect(!CLI.isCLILaunch(["-NSDocumentRevisionsDebugMode", "YES"]))
    }

    @Test("Apple launch arguments do not hide a following file argument")
    func appleArgumentsThenFile() {
        #expect(CLI.isCLILaunch(["-ApplePersistenceIgnoreState", "YES", "file.docx"]))
    }
}

@Suite("CLI checkDependencies")
struct CheckDependenciesTests {

    @Test("Report exits 1 when a required tool is missing")
    func missingRequiredExitsOne() throws {
        let locator = ToolLocator(searchPaths: [], whichPath: "/usr/bin/dc-nonexistent-which")
        let (code, report) = try runCheck(using: locator)
        #expect(code == 1)
        #expect(report.contains("unzip"))
        #expect(report.contains("zip"))
        #expect(report.contains("required tool(s) missing"))
    }

    @Test("Report exits 0 when all required tools exist")
    func allRequiredPresentExitsZero() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dc-tools-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try makeExecutable(at: dir.appendingPathComponent("unzip"))
        try makeExecutable(at: dir.appendingPathComponent("zip"))

        let locator = ToolLocator(searchPaths: [dir.path], whichPath: "/usr/bin/dc-nonexistent-which")
        let (code, report) = try runCheck(using: locator)
        #expect(code == 0)
        #expect(report.contains("All required tools present."))
        #expect(report.contains("brew install")) // optional tools get install hints
    }

    /// Runs `CLI.checkDependencies` with output captured to a temp file.
    private func runCheck(using locator: ToolLocator) throws -> (Int, String) {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("dc-checkdeps-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: fileURL) }

        guard let handle = fopen(fileURL.path, "w+") else {
            throw CocoaError(.fileNoSuchFile)
        }
        defer { fclose(handle) }
        let code = CLI.checkDependencies(to: handle, using: locator)

        fflush(handle)
        let report = try String(contentsOf: fileURL, encoding: .utf8)
        return (code, report)
    }
}

@Suite("check-deps through the built binary")
struct CheckDepsBinaryTests {

    /// Package root (the directory containing Package.swift), found by
    /// walking up from the working directory or the test runner location.
    private static func packageRoot() -> URL? {
        let bases = [
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
            Bundle.main.bundleURL,
        ]
        let fm = FileManager.default
        for base in bases {
            var dir = base
            for _ in 0..<8 {
                if fm.fileExists(atPath: dir.appendingPathComponent("Package.swift").path) {
                    return dir
                }
                dir.deleteLastPathComponent()
            }
        }
        return nil
    }

    @Test("--check-deps exits 0 on a healthy system")
    func binaryCheckDeps() throws {
        // `swift test` builds the executable target too; its binary sits in
        // .build/debug/ (a symlink into the platform build folder).
        let root = try #require(Self.packageRoot(), "could not locate the package root")
        let binary = root.appendingPathComponent(".build/debug/DocCompressor")
        try #require(FileManager.default.isExecutableFile(atPath: binary.path), "app binary not built at \(binary.path)")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary.path)
        process.arguments = ["--check-deps"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        try process.run()
        process.waitUntilExit()

        #expect(process.terminationStatus == 0)
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        #expect(output.contains("DocCompressor dependency check"))
        #expect(output.contains("All required tools present."))
    }
}
