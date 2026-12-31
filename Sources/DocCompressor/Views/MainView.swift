import SwiftUI
import UniformTypeIdentifiers

struct MainView: View {
    @ObservedObject var processorState: ProcessorState
    var appDelegate: AppDelegate
    @State private var isTargeted = false
    // Dismissal is stored per missing-tool set: installing a new tool (or
    // losing one) changes the set, which makes the banner reappear.
    @AppStorage("dependencyAdvisoryDismissedFor")
    private var advisoryDismissedForKey = ""
    @State private var dependencyCheckTick = 0

    var body: some View {
        ZStack {
            // Layer 1: Drop zone — only when idle
            if processorState.appState == .idle {
                dropZone
            }

            // Layer 2: Processing spinner overlay
            if processorState.appState == .processing {
                processingOverlay
            }

            // Layer 3: Preview panel
            if processorState.appState == .previewing {
                previewPanel
            }

            // Layer 4: Missing-dependency advisory floating at top
            if showDependencyAdvisory {
                VStack {
                    dependencyAdvisory
                    Spacer()
                }
            }

            // Layer 5: Results panel floating at bottom
            if !processorState.results.isEmpty {
                VStack {
                    Spacer()
                    resultsPanel
                        .frame(maxHeight: 180)
                }
            }
        }
        .frame(minWidth: 500, minHeight: 450)
        .onAppear { processPendingURLs() }
        .onOpenURL { url in
            // Finder "Open With" — SwiftUI routes the event into the view,
            // which guarantees the view (and window) exists at delivery time
            guard FormatDetector.isSupported(url: url) else { return }
            appDelegate.pendingURLs.append(url)
            processPendingURLs()
        }
        .onChange(of: processorState.appState) { state in
            // Snapshot hook for README screenshots on a headless/locked Mac:
            // render the window into a PNG and exit. Only active when the
            // DOCCOMPRESSOR_SNAPSHOT_PATH environment variable is set.
            if state == .previewing {
                writeSnapshotAndExit()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // The user may have installed a tool while we were in the background
            ToolLocator.shared.refresh()
            dependencyCheckTick += 1
            processPendingURLs()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pendingURLsArrived)) { _ in
            processPendingURLs()
        }
    }

    private var missingTools: [ExternalTool] {
        _ = dependencyCheckTick // re-evaluated after Re-check / activation
        return ExternalTool.missing()
    }

    private var missingRequiredTools: [ExternalTool] {
        missingTools.filter(\.isRequired)
    }

    private var dependencyAdvisoryKey: String {
        missingTools.map(\.rawValue).sorted().joined(separator: ",")
    }

    private var showDependencyAdvisory: Bool {
        !missingTools.isEmpty && advisoryDismissedForKey != dependencyAdvisoryKey
    }

    // MARK: - Drop Zone (fills entire window edge-to-edge)

    private var dropZone: some View {
        VStack(spacing: 12) {
            Spacer()

            Image(systemName: isTargeted ? "arrow.down.doc.fill" : "doc.text.magnifyingglass")
                .font(.system(size: 56))
                .foregroundColor(isTargeted ? .accentColor : .secondary)

            Text(isTargeted ? "Release to optimize" : "Drop .docx, .pptx, or .xlsx files here")
                .font(.title2)
                .fontWeight(.medium)
                .foregroundColor(isTargeted ? .accentColor : .primary)

            Text("or use File → Open Document… (⌘O)")
                .font(.caption)
                .foregroundColor(.secondary)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [10, 6]))
                .foregroundColor(isTargeted ? .accentColor : .secondary.opacity(0.3))
        )
        .background(
            isTargeted ? Color.accentColor.opacity(0.04) : Color.clear
        )
        .onDrop(of: [.item], isTargeted: $isTargeted) { providers in
            handleDrop(providers)
            return true
        }
    }

    // MARK: - Processing Overlay

    private var processingOverlay: some View {
        VStack(spacing: 12) {
            Spacer()

            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 56))
                .foregroundColor(.secondary)

            ProgressView()
                .scaleEffect(1.2)
                .padding(4)
            if let progress = processorState.currentProgress {
                Text("Processing image \(progress.currentImage)/\(progress.totalImages) — \(progress.fileName)")
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Text("Processing…")
                    .font(.callout)
                    .foregroundColor(.secondary)
            }
            Button("Cancel") {
                processorState.cancel()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .padding(.top, 4)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Preview Panel

    private var previewPanel: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Preview — estimated savings")
                    .font(.headline)
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 6)
                Spacer()
                Button("Discard All") {
                    processorState.discardAll()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.trailing, 12)
            }

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(processorState.previews) { item in
                            PreviewRow(item: item)
                                .id(item.id)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .onChange(of: processorState.previews.count) { _ in
                    if let last = processorState.previews.last {
                        proxy.scrollTo(last.id)
                    }
                }
            }
        }
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .padding(8)
    }

    // MARK: - Dependency Advisory Banner

    private var dependencyAdvisory: some View {
        HStack(spacing: 10) {
            Image(systemName: missingRequiredTools.isEmpty ? "arrow.down.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundColor(missingRequiredTools.isEmpty ? .orange : .red)

            VStack(alignment: .leading, spacing: 2) {
                Text(missingRequiredTools.isEmpty ? "Better compression available" : "Required tools missing")
                    .font(.caption)
                    .fontWeight(.semibold)
                ForEach(missingTools) { tool in
                    Text("\(tool.name): \(tool.purpose)\(installHint(tool))")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                if ExternalTool.homebrewPath() == nil {
                    Text("Homebrew is not installed — get it at brew.sh")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            if let cmd = ExternalTool.installCommand(for: missingTools) {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(cmd, forType: .string)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            if ExternalTool.homebrewPath() == nil {
                Button("Open") {
                    if let url = URL(string: "https://brew.sh") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Button("Re-check") {
                ToolLocator.shared.refresh()
                dependencyCheckTick += 1
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                advisoryDismissedForKey = dependencyAdvisoryKey
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 8)
        .padding(.top, 4)
    }

    /// ` — \`brew install x\`` suffix for installable tools.
    private func installHint(_ tool: ExternalTool) -> String {
        guard let cmd = tool.installCommand else { return "" }
        return " — `\(cmd)`"
    }

    // MARK: - Snapshot hook (offscreen README screenshot)

    /// When `DOCCOMPRESSOR_SNAPSHOT_PATH` is set, render the window's content
    /// into a PNG at that path and quit. Runs off the window server, so it
    /// works even when the screen is locked or the window is not composited.
    private func writeSnapshotAndExit() {
        guard let path = ProcessInfo.processInfo.environment["DOCCOMPRESSOR_SNAPSHOT_PATH"],
              !path.isEmpty else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard let window = NSApp.windows.first(where: { $0.canBecomeKey && !($0 is NSPanel) }),
                  let view = window.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                fputs("Snapshot failed: could not render the window\n", stderr)
                exit(1)
            }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else {
                fputs("Snapshot failed: could not encode PNG\n", stderr)
                exit(1)
            }
            do {
                try png.write(to: URL(fileURLWithPath: path))
                exit(0)
            } catch {
                fputs("Snapshot failed: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }
    }

    // MARK: - Results Panel

    private var resultsPanel: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(processorState.results) { result in
                        ResultRow(result: result)
                            .id(result.id)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .onChange(of: processorState.results.count) { _ in
                if let last = processorState.results.last {
                    proxy.scrollTo(last.id)
                }
            }
        }
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }

    // MARK: - Drop handling

    private func handleDrop(_ providers: [NSItemProvider]) {
        let group = DispatchGroup()
        var filePaths: [String] = []

        for provider in providers {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.item.identifier, options: nil) { data, error in
                defer { group.leave() }
                guard let url = data as? URL else { return }

                var isDir: ObjCBool = false
                FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)

                if isDir.boolValue {
                    // Folder — scan recursively
                    let found = FormatDetector.scanDirectory(url.path)
                    filePaths.append(contentsOf: found.map { $0.0 })
                } else if FormatDetector.isSupported(url: url) {
                    filePaths.append(url.path)
                }
            }
        }

        group.notify(queue: .main) {
            guard !filePaths.isEmpty else { return }
            processorState.process(files: filePaths)
        }
    }
}

// MARK: - "Open With" handling

extension MainView {
    fileprivate func processPendingURLs() {
        let urls = appDelegate.pendingURLs
        guard !urls.isEmpty else { return }
        appDelegate.pendingURLs = []
        let paths = urls.map(\.path)
        processorState.process(files: paths)
        NSApp.activate(ignoringOtherApps: true)
        for window in NSApp.windows where window.canBecomeKey {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.orderFrontRegardless()
        }
    }
}

// MARK: - Preview Row

struct PreviewRow: View {
    let item: PreviewItem

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.fill")
                .foregroundColor(.blue)
                .font(.body)

            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text(URL(fileURLWithPath: item.inputPath).lastPathComponent)
                        .font(.caption)
                        .fontWeight(.semibold)
                    Text("\(CompressionResult.formatSize(item.originalSize)) → \(CompressionResult.formatSize(item.compressedSize))")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Text("−\(String(format: "%.0f", item.savingsPercent))%")
                        .font(.caption2)
                        .foregroundColor(.green)
                        .fontWeight(.medium)
                }
            }

            Spacer()

            if item.isApplied {
                Label("Applied", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundColor(.green)
            } else if item.isDiscarded {
                Label("Discarded", systemImage: "trash")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                Button("Apply") {
                    NotificationCenter.default.post(name: .applyPreviewItem, object: item.id)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("Discard") {
                    NotificationCenter.default.post(name: .discardPreviewItem, object: item.id)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Notification names for preview actions

extension Notification.Name {
    static let applyPreviewItem = Notification.Name("applyPreviewItem")
    static let discardPreviewItem = Notification.Name("discardPreviewItem")
}

// MARK: - Result Row

struct ResultRow: View {
    let result: CompressionResult

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: result.isSuccess ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundColor(result.isSuccess ? .green : .red)
                .font(.body)

            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text(URL(fileURLWithPath: result.inputPath).lastPathComponent)
                        .font(.caption)
                        .fontWeight(.semibold)
                    if result.isSuccess {
                        Text("[\(result.format.displayName)] −\(result.savedFormatted) (\(String(format: "%.0f", result.savingsPercent))%)")
                            .font(.caption2)
                            .foregroundColor(.green)
                    }
                }
                if !result.isSuccess {
                    Text(result.error ?? "Unknown error")
                        .font(.caption2)
                        .foregroundColor(.red)
                }
            }

            Spacer()

            if result.isSuccess {
                Button {
                    NSWorkspace.shared.selectFile(result.outputPath, inFileViewerRootedAtPath: "")
                } label: {
                    Image(systemName: "folder")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Preview Item

@MainActor
final class PreviewItem: ObservableObject, Identifiable {
    let id = UUID()
    let inputPath: String
    let tempOutputPath: String
    let originalSize: Int64
    let compressedSize: Int64
    let originalModDate: Date?
    let format: DocumentFormat

    var savingsPercent: Double {
        guard originalSize > 0 else { return 0 }
        return Double(originalSize - compressedSize) / Double(originalSize) * 100
    }

    enum ItemState { case pending, applied, discarded }
    @Published var state: ItemState = .pending

    var isApplied: Bool { state == .applied }
    var isDiscarded: Bool { state == .discarded }

    init(inputPath: String, tempOutputPath: String, originalSize: Int64, compressedSize: Int64, originalModDate: Date? = nil, format: DocumentFormat) {
        self.inputPath = inputPath
        self.tempOutputPath = tempOutputPath
        self.originalSize = originalSize
        self.compressedSize = compressedSize
        self.originalModDate = originalModDate
        self.format = format
    }
}

// MARK: - Processor State

@MainActor
final class ProcessorState: ObservableObject {
    enum AppState: Equatable {
        case idle
        case processing
        case previewing
    }

    @Published var appState: AppState = .idle
    @Published var results: [CompressionResult] = []
    @Published var isProcessing = false
    @Published var currentProgress: ProgressReport?
    @Published var previews: [PreviewItem] = []

    private var currentTask: Task<Void, Never>?

    init() {
        NotificationCenter.default.addObserver(self, selector: #selector(handleApply(_:)), name: .applyPreviewItem, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleDiscard(_:)), name: .discardPreviewItem, object: nil)
    }

    func process(files: [String]) {
        appState = .processing
        isProcessing = true
        currentProgress = nil
        let settings = CompressionSettings.fromDefaults()

        currentTask = Task.detached { [weak self] in
            let fm = FileManager.default

            for filePath in files {
                guard !Task.isCancelled else { break }

                // Detect format
                guard let format = FormatDetector.detect(filePath: filePath) else { continue }

                // Create format-specific processor
                var processor: CompressionPipeline = {
                    switch format {
                    case .docx: return DocxProcessor(settings: settings)
                    case .pptx: return PptxProcessor(settings: settings)
                    case .xlsx: return XlsxProcessor(settings: settings)
                    }
                }()

                processor.onProgress = { report in
                    Task { @MainActor in
                        self?.currentProgress = report
                    }
                }

                // Get original metadata
                let inputAttrs = try? fm.attributesOfItem(atPath: filePath)
                let originalSize = (inputAttrs?[.size] as? Int64) ?? 0
                let originalModDate = inputAttrs?[.modificationDate] as? Date

                // Process to temp file
                let tempPath = fm.temporaryDirectory
                    .appendingPathComponent("doc-compressor-preview-\(UUID().uuidString).\(format.fileExtension)").path

                let result = processor.process(inputPath: filePath, replaceOriginal: false, verbose: true, outputPathOverride: tempPath)

                Task { @MainActor in
                    if result.isSuccess {
                        let item = PreviewItem(
                            inputPath: filePath,
                            tempOutputPath: tempPath,
                            originalSize: originalSize,
                            compressedSize: result.compressedSize,
                            originalModDate: originalModDate,
                            format: format
                        )
                        self?.previews.append(item)
                    } else {
                        self?.results.append(result)
                    }
                }
            }

            Task { @MainActor in
                self?.appState = .previewing
                self?.isProcessing = false
                self?.currentProgress = nil
                if self?.previews.isEmpty ?? true {
                    self?.appState = .idle
                }
            }
        }
    }

    func cancel() {
        currentTask?.cancel()
        currentTask = nil
        appState = .idle
        isProcessing = false
        currentProgress = nil
    }

    // MARK: - Apply / Discard

    @objc private func handleApply(_ notification: Notification) {
        guard let id = notification.object as? UUID else { return }
        apply(id: id)
    }

    @objc private func handleDiscard(_ notification: Notification) {
        guard let id = notification.object as? UUID else { return }
        discard(id: id)
    }

    func apply(id: UUID) {
        guard let index = previews.firstIndex(where: { $0.id == id }) else { return }
        let item = previews[index]
        guard !item.isApplied, !item.isDiscarded else { return }

        let fm = FileManager.default
        let settings = CompressionSettings.fromDefaults()
        let inputURL = URL(fileURLWithPath: item.inputPath)

        let finalPath: String
        switch settings.outputMode {
        case .replaceSource:
            finalPath = item.inputPath
        case .writeOptimized:
            let dir = inputURL.deletingLastPathComponent()
            let stem = inputURL.deletingPathExtension().lastPathComponent
            finalPath = dir.appendingPathComponent("\(stem)--optimized.\(item.format.fileExtension)").path
        }

        do {
            if fm.fileExists(atPath: finalPath) {
                try fm.removeItem(atPath: finalPath)
            }
            try fm.moveItem(atPath: item.tempOutputPath, toPath: finalPath)

            if let modDate = item.originalModDate {
                try? fm.setAttributes([.modificationDate: modDate], ofItemAtPath: finalPath)
            }

            item.state = .applied

            let result = CompressionResult(
                inputPath: item.inputPath,
                outputPath: finalPath,
                originalSize: item.originalSize,
                compressedSize: item.compressedSize,
                imagesProcessed: 0, imagesResized: 0, imagesConverted: 0,
                unusedFilesRemoved: 0, fontsRemoved: 0, oleObjectsRemoved: 0,
                thumbnailCompressed: false,
                format: item.format,
                error: nil
            )
            results.append(result)
        } catch {
            item.state = .discarded
            try? fm.removeItem(atPath: item.tempOutputPath)
        }

        checkAllResolved()
    }

    func discard(id: UUID) {
        guard let item = previews.first(where: { $0.id == id }) else { return }
        guard !item.isApplied, !item.isDiscarded else { return }

        try? FileManager.default.removeItem(atPath: item.tempOutputPath)
        item.state = .discarded

        checkAllResolved()
    }

    func discardAll() {
        let fm = FileManager.default
        for item in previews where !item.isApplied && !item.isDiscarded {
            try? fm.removeItem(atPath: item.tempOutputPath)
            item.state = .discarded
        }
        checkAllResolved()
    }

    private func checkAllResolved() {
        let allDone = previews.allSatisfy { $0.isApplied || $0.isDiscarded }
        if allDone {
            appState = .idle
            previews = []
        }
    }
}
