import AppKit

/// macOS keeps a per-app "Allow in the Menu Bar" switch (System Settings › Menu Bar).
/// Cloche hides an icon by turning that switch off, and puts it back when it lets go.
///
/// The value is a binary plist array alternating keys and entries:
///   [ {bundle:{_0:"com.example.app"}}, {isAllowed:Bool, menuItemLocations:[{bundle:{_0:…}}], …}, … ]
/// `isAllowed` is all that normally changes, and only on entries that already exist. One exception, `mended`:
/// macOS sometimes ties an app's switch to a stray copy of it (a developer's test build), so it does nothing for the
/// installed app. Then the app itself is added to the places the switch covers; nothing is removed.
struct SwitchDocument {
    struct Entry: Equatable { let owner: String; let allowed: Bool; let covers: Set<String> }
    private let raw: [Any]
    let entries: [Entry]

    init?(_ data: Data) {
        guard let list = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [Any],
              list.count.isMultiple(of: 2) else { return nil }
        var found: [Entry] = []
        for i in stride(from: 0, to: list.count, by: 2) {
            guard let owner = Self.bundleID(list[i]) else { continue }
            guard let value = list[i + 1] as? [String: Any], let flag = value["isAllowed"] as? NSNumber,
                  CFGetTypeID(flag) == CFBooleanGetTypeID() else { return nil }
            let covers = (value["menuItemLocations"] as? [Any] ?? []).compactMap(Self.bundleID)
            found.append(Entry(owner: owner, allowed: flag.boolValue, covers: Set(covers).union([owner])))
        }
        guard Set(found.map(\.owner)).count == found.count else { return nil }
        raw = list; entries = found
    }

    #if VERIFY
    /// Entries macOS keys by something other than a bundle ID.
    var oddities: [String] { stride(from: 0, to: raw.count, by: 2).filter { Self.bundleID(raw[$0]) == nil }.map { i in
        let v = raw[i + 1] as? [String: Any]; return "\(raw[i]) allowed=\(v?["isAllowed"] ?? "?") covers=\(v?["menuItemLocations"] ?? "?")".replacingOccurrences(of: "\n", with: " ") } }
    #endif

    func owner(of bundleID: String) -> String? {
        if entries.contains(where: { $0.owner == bundleID }) { return bundleID }
        let hits = entries.filter { $0.covers.contains(bundleID) }
        return hits.count == 1 ? hits[0].owner : nil
    }

    func mended(_ owner: String) -> (data: Data, original: [Any])? {
        var out = raw
        for i in stride(from: 0, to: raw.count, by: 2) where Self.bundleID(raw[i]) == owner {
            guard var value = raw[i + 1] as? [String: Any], let places = value["menuItemLocations"] as? [Any],
                  !places.isEmpty, !places.contains(where: { Self.bundleID($0) == owner }) else { return nil }
            value["menuItemLocations"] = places + [["bundle": ["_0": owner]]]
            out[i + 1] = value
            guard let data = try? PropertyListSerialization.data(fromPropertyList: out, format: .binary, options: 0) else { return nil }
            return (data, places)
        }
        return nil
    }

    /// A switch for something macOS has no entry for yet, turned on. nil if there is one already.
    func adding(_ owner: String) -> Data? {
        guard !raw.isEmpty, !entries.contains(where: { $0.owner == owner }) else { return nil }
        let id = ["bundle": ["_0": owner]]
        return try? PropertyListSerialization.data(fromPropertyList: raw + [id, ["isAllowed": true, "location": id, "menuItemLocations": [id]] as [String: Any]], format: .binary, options: 0)
    }

    /// Undo only our own additions. Leave other keys and locations added since then alone.
    func setting(_ changes: [String: Bool], undoing additions: [String: [Any]] = [:]) -> Data? {
        var out = raw
        for i in stride(from: 0, to: raw.count, by: 2).reversed() {
            guard let owner = Self.bundleID(raw[i]), var value = raw[i + 1] as? [String: Any] else { continue }
            if let on = changes[owner] { value["isAllowed"] = on }
            if let before = additions[owner] {
                let id = ["bundle": ["_0": owner]]
                if owner == Pill.agent {
                    // If macOS has repurposed this entry, restore visibility but keep its new data.
                    let original: NSDictionary = ["isAllowed": true, "location": id, "menuItemLocations": [id]]
                    if original.isEqual(to: value), (raw[i] as? NSDictionary)?.isEqual(to: id) == true {
                        out.removeSubrange(i...i + 1)
                        continue
                    }
                } else if var places = value["menuItemLocations"] as? [Any], !before.isEmpty,
                          places.count > before.count,
                          (Array(places.prefix(before.count)) as NSArray).isEqual(to: before),
                          (places[before.count] as? NSDictionary)?.isEqual(to: id) == true {
                    // Only the location we appended after the original list. A replacement may use the same ID.
                    places.remove(at: before.count)
                    value["menuItemLocations"] = places
                }
            }
            out[i + 1] = value
        }
        return try? PropertyListSerialization.data(fromPropertyList: out, format: .binary, options: 0)
    }

    func matches(_ data: Data) -> Bool {
        guard let expected = SwitchDocument(data) else { return false }
        return (raw as NSArray).isEqual(to: expected.raw)
    }

    private static func bundleID(_ any: Any) -> String? {
        guard let d = any as? [String: Any], d.count == 1, let b = d["bundle"] as? [String: Any],
              let id = b["_0"] as? String, !id.isEmpty else { return nil }
        return id
    }
}

@MainActor
final class SwitchList {
    static let folder = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Group Containers/group.com.apple.controlcenter/Library/Preferences")
    private static let file = folder.appendingPathComponent("group.com.apple.controlcenter.plist")
    #if DEMO
    static let domain = "com.khizar.cloche.switches.\(getpid())" as CFString
    #else
    private static let domain = file.deletingPathExtension().path as CFString
    #endif
    private static let key = "trackedApplications" as CFString
    private let defaults = UserDefaults.standard
    private var scoped: URL?

    /// Entries Cloche itself switched off. Written before the system list changes, so a crash can always be undone.
    private(set) var ledger: Set<String> {
        get { Set(defaults.stringArray(forKey: "ledger") ?? []) }
        set { defaults.set(newValue.sorted(), forKey: "ledger"); defaults.synchronize() }
    }

    /// Keep the original locations for each mend. Only our synthetic switch has no prior locations.
    private var additions: [String: [Any]] {
        get { defaults.dictionary(forKey: "switchAdditions") as? [String: [Any]] ?? [:] }
        set { defaults.set(newValue, forKey: "switchAdditions"); defaults.synchronize() }
    }

    init() {
        guard let data = defaults.data(forKey: "folderBookmark") else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale),
              url.standardizedFileURL.path == Self.folder.standardizedFileURL.path else { return }
        if url.startAccessingSecurityScopedResource() { scoped = url }
        if stale { save(url) }
    }

    /// Cloche asks for the folder itself rather than probing it, so macOS never shows a surprise prompt.
    var hasFolder: Bool { defaults.data(forKey: "folderBookmark") != nil && read() != nil }

    func requestFolder(_ done: @escaping (Bool) -> Void) {
        let panel = NSOpenPanel()
        panel.directoryURL = Self.folder
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = false
        panel.message = L("This folder is already the right one. Just click Allow.")
        panel.prompt = L("Allow")
        panel.collectionBehavior.insert([.moveToActiveSpace, .fullScreenAuxiliary])
        NSApp.activate()
        panel.begin { [self] reply in
            guard reply == .OK, let url = panel.url, url.standardizedFileURL.path == Self.folder.standardizedFileURL.path else { return done(false) }
            save(url)
            if url.startAccessingSecurityScopedResource() { scoped = url }
            done(read() != nil)
        }
        panel.orderFrontRegardless()
    }

    private func save(_ url: URL) {
        if let d = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            defaults.set(d, forKey: "folderBookmark")
        }
    }

    func read() -> SwitchDocument? {
        guard CFPreferencesSynchronize(Self.domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost),
              let v = CFPreferencesCopyValue(Self.key, Self.domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? Data
        else { return nil }
        return SwitchDocument(v)
    }

    private func write(_ changes: [String: Bool], in doc: SwitchDocument, undoing undo: [String: [Any]] = [:]) -> Bool {
        guard !changes.isEmpty || !undo.isEmpty else { return true }
        guard let data = doc.setting(changes, undoing: undo) else { return false }
        if changes.isEmpty && doc.matches(data) { return true }
        CFPreferencesSetValue(Self.key, data as CFData, Self.domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard CFPreferencesSynchronize(Self.domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost), let after = read() else { return false }
        return after.matches(data)
    }

    /// Makes the system list match: every bundle ID in `hidden` off, everything else Cloche had switched off back on.
    /// Switches the user turned off themselves are not in the ledger and are never touched.
    @discardableResult
    func apply(hidden: Set<String>) -> Bool {
        guard let doc = read() else { return false }
        let me = Bundle.main.bundleIdentifier ?? ""
        let want = Set(hidden.compactMap(doc.owner(of:))).filter { (!$0.hasPrefix("com.apple.") || $0 == Pill.agent) && $0 != me }
        let state = Dictionary(uniqueKeysWithValues: doc.entries.map { ($0.owner, $0.allowed) })
        let mine = ledger
        var changes: [String: Bool] = [:]
        for o in want where state[o] == true { changes[o] = false }
        for o in mine.subtracting(want) where state[o] == false { changes[o] = true }
        let off = changes.filter { !$0.value }.map(\.key)
        ledger = mine.union(off)
        // Forget a missing app's old location even if a different switch fails to restore.
        // Its visibility record must survive until we can actually turn the icon back on.
        var recorded = additions
        let missing = recorded.keys.filter { $0 != Pill.agent && state[$0] == nil }
        if !missing.isEmpty {
            for owner in missing { recorded.removeValue(forKey: owner) }
            additions = recorded
        }
        let undo = recorded.filter { !want.contains($0.key) }
        guard write(changes, in: doc, undoing: undo) else { return false }
        // Only a switch we created ourselves is fully restored by its absence.
        let removingOwnSwitch = undo[Pill.agent] != nil
        ledger = ledger.filter { owner in
            if want.contains(owner) { return true }
            if owner == Pill.agent && removingOwnSwitch { return false }
            return state[owner] == nil
        }
        if !undo.isEmpty { additions = recorded.filter { want.contains($0.key) } }
        return true
    }

    @discardableResult func restoreAll() -> Bool {
        if ledger.isEmpty && additions.isEmpty { return true }
        // A deleted app took its switch along, so there is nothing left to turn on. Its record stays in case the app returns.
        return apply(hidden: []) && additions.isEmpty && ledger.allSatisfy { !Installed.isHere($0) }
    }

    /// macOS keeps no switch for the small icon that stands in for the capsule. Give it one, so it can be turned off.
    @discardableResult
    func adoptPill() -> Bool {
        guard let data = read()?.adding(Pill.agent) else { return false }
        additions[Pill.agent] = []
        CFPreferencesSetValue(Self.key, data as CFData, Self.domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        return CFPreferencesSynchronize(Self.domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    /// Points an app's switch at the app itself when macOS has it on some other copy.
    @discardableResult
    func mend(_ bundleID: String) -> Bool {
        guard !bundleID.hasPrefix("com.apple."), let doc = read(), let o = doc.owner(of: bundleID), o == bundleID, ledger.contains(o),
              let repair = doc.mended(o) else { return false }
        additions[o] = repair.original
        CFPreferencesSetValue(Self.key, repair.data as CFData, Self.domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        return CFPreferencesSynchronize(Self.domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    /// Shows one hidden icon for a moment so its window can open under it.
    func lend(_ bundleID: String, _ on: Bool) -> Bool {
        guard let doc = read(), let o = doc.owner(of: bundleID), ledger.contains(o) else { return false }
        return write([o: on], in: doc)
    }

    /// Switched off by the user in System Settings, not by Cloche.
    func isUserHidden(_ bundleID: String, in doc: SwitchDocument?) -> Bool {
        guard let doc, let o = doc.owner(of: bundleID), let e = doc.entries.first(where: { $0.owner == o }) else { return false }
        return !e.allowed && !ledger.contains(o)
    }
}
