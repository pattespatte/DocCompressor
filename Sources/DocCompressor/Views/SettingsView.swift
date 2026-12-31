import SwiftUI
import AppKit

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "slider.horizontal.3") }
            DependenciesSettingsView()
                .tabItem { Label("Dependencies", systemImage: "shippingbox") }
        }
        .frame(width: 450, height: 520)
    }
}

/// The compression settings form.
private struct GeneralSettingsView: View {
    @AppStorage("maxWidth") private var maxWidth: Double = Double(CompressionSettings.default.maxWidth)
    @AppStorage("maxHeight") private var maxHeight: Double = Double(CompressionSettings.default.maxHeight)
    @AppStorage("jpegQuality") private var jpegQuality: Double = Double(CompressionSettings.default.jpegQuality)
    @AppStorage("convertPngToJpg") private var convertPngToJpg: Bool = CompressionSettings.default.convertPngToJpg
    @AppStorage("removeUnusedMedia") private var removeUnusedMedia: Bool = CompressionSettings.default.removeUnusedMedia
    @AppStorage("removeFonts") private var removeFonts: Bool = CompressionSettings.default.removeFonts
    @AppStorage("removeOleObjects") private var removeOleObjects: Bool = CompressionSettings.default.removeOleObjects
    @AppStorage("stripMetadata") private var stripMetadata: Bool = CompressionSettings.default.stripMetadata
    @AppStorage("compressThumbnail") private var compressThumbnail: Bool = CompressionSettings.default.compressThumbnail
    @AppStorage("outputMode") private var outputModeRaw: String = OutputMode.replaceSource.rawValue

    var body: some View {
        Form {
            Section("Image Dimensions") {
                HStack {
                    Text("Max Width")
                    Slider(value: $maxWidth, in: 256...4096, step: 128)
                    Text("\(Int(maxWidth)) px")
                        .monospacedDigit()
                        .frame(width: 60, alignment: .trailing)
                }
                HStack {
                    Text("Max Height")
                    Slider(value: $maxHeight, in: 256...4096, step: 128)
                    Text("\(Int(maxHeight)) px")
                        .monospacedDigit()
                        .frame(width: 60, alignment: .trailing)
                }
            }

            Section("JPEG Quality") {
                HStack {
                    Slider(value: $jpegQuality, in: 10...100, step: 5)
                    Text("\(Int(jpegQuality))%")
                        .monospacedDigit()
                        .frame(width: 40, alignment: .trailing)
                }
            }

            Section("Optimizations") {
                Toggle("Convert PNG photos to JPEG", isOn: $convertPngToJpg)
                Toggle("Remove unused media files", isOn: $removeUnusedMedia)
                Toggle("Remove embedded fonts (DOCX/PPTX)", isOn: $removeFonts)
                Toggle("Remove OLE objects (DOCX/PPTX)", isOn: $removeOleObjects)
                Toggle("Strip image metadata (EXIF)", isOn: $stripMetadata)
                Toggle("Compress document thumbnail", isOn: $compressThumbnail)
            }

            Section("Output") {
                Picker("When applying", selection: $outputModeRaw) {
                    ForEach(OutputMode.allCases, id: \.self) { mode in
                        switch mode {
                        case .replaceSource:
                            Text("Replace source file").tag(mode.rawValue)
                        case .writeOptimized:
                            Text("Write --optimized file").tag(mode.rawValue)
                        }
                    }
                }
            }

            Section {
                Button("Reset to Defaults") {
                    maxWidth = Double(CompressionSettings.default.maxWidth)
                    maxHeight = Double(CompressionSettings.default.maxHeight)
                    jpegQuality = Double(CompressionSettings.default.jpegQuality)
                    convertPngToJpg = CompressionSettings.default.convertPngToJpg
                    removeUnusedMedia = CompressionSettings.default.removeUnusedMedia
                    removeFonts = CompressionSettings.default.removeFonts
                    removeOleObjects = CompressionSettings.default.removeOleObjects
                    stripMetadata = CompressionSettings.default.stripMetadata
                    compressThumbnail = CompressionSettings.default.compressThumbnail
                    outputModeRaw = OutputMode.replaceSource.rawValue
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Status of every external tool, with install instructions for the missing ones.
private struct DependenciesSettingsView: View {
    @State private var paths: [ExternalTool: String?] = [:]

    var body: some View {
        Form {
            Section("External tools") {
                ForEach(ExternalTool.allCases) { tool in
                    toolRow(tool)
                }
            }

            Section("Homebrew") {
                HStack {
                    if let brew = ExternalTool.homebrewPath() {
                        Label("Installed: \(brew)", systemImage: "checkmark.circle.fill")
                            .foregroundColor(.green)
                    } else {
                        Label("Not installed — optional tools come from Homebrew", systemImage: "xmark.circle.fill")
                            .foregroundColor(.red)
                        Spacer()
                        Button("Open brew.sh") {
                            if let url = URL(string: "https://brew.sh") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            Section {
                Button("Re-check") { reload() }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: reload)
    }

    private func reload() {
        ToolLocator.shared.refresh()
        for tool in ExternalTool.allCases {
            paths[tool] = ToolLocator.shared.path(for: tool)
        }
    }

    @ViewBuilder
    private func toolRow(_ tool: ExternalTool) -> some View {
        let path = paths[tool] ?? nil
        HStack(spacing: 10) {
            Image(systemName: path != nil ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundColor(path != nil ? .green : .red)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(tool.name)
                        .fontWeight(.semibold)
                        .fontDesign(.monospaced)
                    Text(tool.isRequired ? "Required" : "Optional")
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                }
                Text(tool.purpose)
                    .font(.caption)
                    .foregroundColor(.secondary)
                if let path {
                    Text(path)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else if let cmd = tool.installCommand {
                    HStack(spacing: 6) {
                        Text("`\(cmd)`")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(cmd, forType: .string)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }

            Spacer()
        }
        .padding(.vertical, 2)
    }
}
