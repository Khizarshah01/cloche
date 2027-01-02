import AppKit
import ServiceManagement

/// Where this copy of Cloche lies on disk. If it goes to the Trash or is deleted while it runs, the hidden icons must come back first.
@MainActor final class Home {
    private var fd: Int32 = -1
    private var source: DispatchSourceFileSystemObject?

    init(_ url: URL = Bundle.main.bundleURL, _ gone: @escaping @MainActor () -> Void) {
        fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let fd = fd, s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.rename, .delete, .link], queue: .main)
        s.setEventHandler {
            // Moving it to another folder is fine; only the Trash or nowhere at all counts.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { if Self.left(Self.path(fd)) { gone() } } }
        }
        s.resume(); source = s
    }
    private static func path(_ fd: Int32) -> String? {
        var b = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &b) == 0 else { return nil }
        return String(cString: b)
    }
    static func left(_ path: String?) -> Bool {
        guard let path, FileManager.default.fileExists(atPath: path) else { return true }
        return path.contains("/.Trash/") || path.contains("/.Trashes/")
    }
}

enum Info {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    /// Set these two in Info.plist once there is a page and an address. Settings shows no link for an empty one.
    static let page = link("ClochePage"), contact = link("ClocheContact")
    private static func link(_ key: String) -> URL? { (Bundle.main.object(forInfoDictionaryKey: key) as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) } }
}

extension Cloche {
    /// Every icon back in the menu bar, macOS's own alert back, and nothing hidden again. False when macOS refused.
    func putBack() -> Bool {
        unfolded = true                     // from here on nothing gets hidden again
        panel.dismiss()
        return restoreSettings()
    }
    func restoreSettings() -> Bool {
        // Each step keeps its own recovery records on failure. Always try both.
        let icons = switches.restoreAll()
        let alerts = access.standDown()
        screens.restore()
        return icons && alerts
    }
    func askToRemove() {
        let a = NSAlert(); a.messageText = L("Remove Cloche from this Mac?")
        a.informativeText = L("Your icons go back to the menu bar, then Cloche moves itself to the Trash.")
        a.addButton(withTitle: L("Remove Cloche")); a.addButton(withTitle: L("Cancel"))
        if a.runModal() == .alertFirstButtonReturn { remove() }
    }
    func remove() {
        guard putBack() else {
            let a = NSAlert(); a.messageText = L("Cloche couldn’t restore all settings")
            a.informativeText = L("Try “Remove Cloche” again. If it still fails, restore hidden icons and access alerts in System Settings under Menu Bar and Privacy & Security before moving Cloche to the Trash."); a.runModal(); return
        }
        try? SMAppService.mainApp.unregister()
        home = nil
        NSWorkspace.shared.recycle([Bundle.main.bundleURL]) { put, error in
            #if VERIFY
            print("trashed to", put.values.first?.path ?? "nowhere", error?.localizedDescription ?? ""); fflush(stdout)
            #else
            _ = put
            #endif
            DispatchQueue.main.async { MainActor.assumeIsolated {
                if error == nil, let id = Bundle.main.bundleIdentifier { self.removed = true; UserDefaults.standard.removePersistentDomain(forName: id) }
                else { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                NSApp.terminate(nil)
            } }
        }
    }
}
