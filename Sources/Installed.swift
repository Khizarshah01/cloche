import AppKit

/// What macOS knows about an app that may not be open. Copies in the Trash don't count.
@MainActor enum Installed {
    static var find: (String) -> URL? = { id in
        NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id).first { !Home.left($0.path) }
    }
    static func isOpen(_ id: String) -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty }
    static func isHere(_ id: String) -> Bool { id.hasPrefix("com.apple.") || find(id) != nil || isOpen(id) }

    static func name(_ app: URL) -> String {
        let n = FileManager.default.displayName(atPath: app.path)
        return n.hasSuffix(".app") ? String(n.dropLast(4)) : n
    }
}
