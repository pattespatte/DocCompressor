import AppKit

extension Notification.Name {
    /// Posted when files arrive via "Open With" — consumed by MainView.
    static let pendingURLsArrived = Notification.Name("DocCompressorPendingURLsArrived")
}

/// Handles CLI mode interception at launch and Finder "Open With" events.
final class AppDelegate: NSObject, NSApplicationDelegate {

    /// Files received via Finder "Open With" — consumed by MainView.
    var pendingURLs: [URL] = []

    /// Called before the SwiftUI window is created. Check for CLI mode here.
    func applicationWillFinishLaunching(_ notification: Notification) {
        seedDefaultsIfNeeded()

        if CLI.isCLILaunch(Array(CommandLine.arguments.dropFirst())) {
            // CLI mode — process and exit before any UI is shown
            CLI.run()
        }
    }

    // macOS no longer implicitly activates newly launched apps; without this
    // a cold launch leaves the window behind Finder
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
    }

    // Keep the app running even without windows (for Dock drops)
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            for window in sender.windows {
                if window.isMiniaturized { window.deminiaturize(nil) }
                window.makeKeyAndOrderFront(self)
            }
        }
        return true
    }

    // Finder "Open With" — receive file URLs, bring window to front.
    // macOS may deliver the event twice or with the URLs stripped (routed to
    // the SwiftUI scene via .onOpenURL instead), so the delegate treats any
    // open event as an "Open With" launch signal: store what arrived and make
    // sure the app comes forward either way.
    func application(_ application: NSApplication, open urls: [URL]) {
        let valid = urls.filter { FormatDetector.isSupported(url: $0) }
        pendingURLs.append(contentsOf: valid)
        DispatchQueue.main.async { self.bringAppToFront() }
    }

    // MARK: - Window raising

    /// Activation alone is unreliable: macOS may deny it for a newly launched
    /// app, and SwiftUI windows can stay unordered even when activation
    /// succeeds (NSWindow.isVisible reports true while the window server never
    /// composites it). So after the polite attempt, toggle the activation
    /// policy, which forces the window server to bring the app's windows
    /// forward. Only "Open With" launches take this path; plain launches are
    /// unaffected.
    private func bringAppToFront() {
        NSApp.activate(ignoringOtherApps: true)
        raiseAllWindows()
        NotificationCenter.default.post(name: .pendingURLsArrived, object: nil)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
            NSApp.setActivationPolicy(.accessory)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in
                NSApp.setActivationPolicy(.regular)
                NSApp.activate(ignoringOtherApps: true)
                raiseAllWindows()
                retryDrain(attempt: 0)

                // Last resort: bounce the Dock icon so the user notices
                if !NSApp.isActive {
                    NSApp.requestUserAttention(.criticalRequest)
                }
            }
        }
    }

    /// The open event can arrive before MainView exists to hear the
    /// notification — re-post until the pending files are consumed.
    private func retryDrain(attempt: Int) {
        guard attempt < 25, !pendingURLs.isEmpty else { return }
        NotificationCenter.default.post(name: .pendingURLsArrived, object: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.retryDrain(attempt: attempt + 1) }
    }

    private func raiseAllWindows() {
        for window in NSApp.windows where window.canBecomeKey {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.orderFrontRegardless()
        }
    }

    // MARK: - Defaults seeding

    private func seedDefaultsIfNeeded() {
        let defaults = UserDefaults.standard
        let key = "net.wastlund.DocCompressor.seeded"
        guard !defaults.bool(forKey: key) else { return }

        defaults.set(Double(CompressionSettings.default.maxWidth), forKey: "maxWidth")
        defaults.set(Double(CompressionSettings.default.maxHeight), forKey: "maxHeight")
        defaults.set(Double(CompressionSettings.default.jpegQuality), forKey: "jpegQuality")
        defaults.set(CompressionSettings.default.convertPngToJpg, forKey: "convertPngToJpg")
        defaults.set(CompressionSettings.default.removeUnusedMedia, forKey: "removeUnusedMedia")
        defaults.set(CompressionSettings.default.removeFonts, forKey: "removeFonts")
        defaults.set(CompressionSettings.default.removeOleObjects, forKey: "removeOleObjects")
        defaults.set(CompressionSettings.default.stripMetadata, forKey: "stripMetadata")
        defaults.set(CompressionSettings.default.compressThumbnail, forKey: "compressThumbnail")
        defaults.set(OutputMode.replaceSource.rawValue, forKey: "outputMode")
        defaults.set(true, forKey: key)
    }
}
