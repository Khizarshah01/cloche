import AppKit
import Observation
#if SPARKLE
import Sparkle
#endif

@Observable @MainActor
final class Updates: NSObject {
    enum Notice: Equatable { case available(String), ready(String) }
    private(set) var notice: Notice?
    var title: String {
        switch notice {
        case .available(let version): L("Update to %@…", version)
        case .ready(let version): L("Relaunch to Install %@…", version)
        case nil: L("Check for Updates…")
        }
    }

    #if SPARKLE
    @ObservationIgnored private var updater: SPUUpdater?
    @ObservationIgnored private var observation: NSKeyValueObservation?
    private(set) var startupError: String?
    private(set) var canCheck = false
    private(set) var automatic = false

    func start() {
        let driver = UpdateDriver(hostBundle: .main, delegate: self)
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: self)
        do {
            try updater.start()
            automatic = updater.automaticallyChecksForUpdates
            self.updater = updater
            observation = updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
                MainActor.assumeIsolated { self?.canCheck = updater.canCheckForUpdates }
            }
        } catch {
            // Keep setup usable even if this build can't start Sparkle.
            startupError = error.localizedDescription
        }
    }

    func setAutomatic(_ enabled: Bool) {
        guard let updater else { return }
        updater.automaticallyChecksForUpdates = enabled
        automatic = updater.automaticallyChecksForUpdates
    }

    func setInstallOnQuit(_ enabled: Bool) {
        updater?.automaticallyDownloadsUpdates = enabled
    }

    func check() {
        guard canCheck else { return }
        updater?.checkForUpdates()
    }
    #elseif DEMO || VERIFY
    let canCheck = false
    func check() {}
    #else
    // A source build has no publisher's key. It can read releases, never install them.
    private(set) var canCheck = Info.page != nil
    private struct Release: Decodable { let tag_name: String; let body: String? }

    func check() {
        guard canCheck, let page = Info.page else { return }
        canCheck = false
        Task {
            defer { canCheck = true }
            do {
                guard page.host == "github.com", let url = URL(string: "https://api.github.com/repos" + page.path) else { throw URLError(.badURL) }
                var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
                request.httpShouldHandleCookies = false
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let release = try JSONDecoder().decode(Release.self, from: data)
                guard let match = release.tag_name.wholeMatch(of: #/v?([0-9]+(?:\.[0-9]+)*)/#) else { throw URLError(.cannotParseResponse) }
                let version = String(match.1)
                if Info.version.compare(version, options: .numeric) == .orderedAscending {
                    if Self.offer(version, notes: release.body ?? "", action: L("View Release")) { NSWorkspace.shared.open(page) }
                } else {
                    let alert = NSAlert()
                    alert.messageText = L("Cloche %@ is up to date.", Info.version)
                    Self.present(alert)
                }
            } catch {
                let alert = NSAlert()
                alert.messageText = L("Couldn’t check for updates")
                alert.informativeText = error.localizedDescription
                Self.present(alert)
            }
        }
    }
    #endif

    @discardableResult
    private static func present(_ alert: NSAlert) -> NSApplication.ModalResponse {
        // The user may have switched apps or Spaces while the check was in flight.
        alert.window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        alert.window.level = .modalPanel
        NSApp.activate()
        return alert.runModal()
    }

    fileprivate static func offer(_ version: String, notes: String, action: String, onQuit: Bool = false) -> Bool {
        let alert = NSAlert()
        alert.messageText = onQuit ? L("Cloche %@ is ready to install", version) : L("Cloche %@ is available", version)
        alert.informativeText = onQuit
            ? L("You have Cloche %@. The update will install when you quit.", Info.version)
            : L("You have Cloche %@.", Info.version)
        if !notes.isEmpty {
            let scroll = NSTextView.scrollableTextView()
            scroll.frame.size = NSSize(width: 360, height: 160)
            if let text = scroll.documentView as? NSTextView {
                text.isEditable = false
                text.font = .systemFont(ofSize: 13)
                text.textContainerInset = NSSize(width: 6, height: 6)
                text.string = notes
            }
            alert.accessoryView = scroll
        }
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: onQuit ? L("Install on Quit") : L("Later")).keyEquivalent = "\u{1b}"
        return present(alert) == .alertFirstButtonReturn
    }
}

#if SPARKLE
extension Updates: SPUStandardUserDriverDelegate, SPUUpdaterDelegate {
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock: @escaping () -> Void) -> Bool {
        notice = .ready(item.displayVersionString)
        return false // Let Sparkle handle quitting and resume the installer on a manual check.
    }

    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice,
                 forUpdate item: SUAppcastItem, state: SPUUserUpdateState) {
        guard choice == .dismiss, !item.isInformationOnlyUpdate else { notice = nil; return }
        notice = state.stage == .installing ? .ready(item.displayVersionString) : .available(item.displayVersionString)
    }

    // A failed check says nothing about the last known version or a pending install.
    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        if case .available = notice { notice = nil }
    }
}

/// Keep Sparkle's progress, cancellation, error and recovery UI. For our signed,
/// plain-text releases, one explicit choice covers both download and relaunch.
@MainActor private final class UpdateDriver: SPUStandardUserDriver {
    private var relaunch = false

    override func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        relaunch = false
        guard item.signingValidationStatus == .succeeded, !item.isInformationOnlyUpdate, !item.isMajorUpgrade,
              !item.isCriticalUpdate, item.itemDescriptionFormat == "plain-text", let notes = item.itemDescription else {
            return super.showUpdateFound(with: item, state: state, reply: reply)
        }
        // Leave a reminder in the menu and Settings without interrupting the user.
        guard state.userInitiated else { return reply(.dismiss) }
        super.dismissUpdateInstallation()
        let onQuit = state.stage == .installing
        relaunch = Updates.offer(item.displayVersionString, notes: notes,
                                 action: onQuit ? L("Relaunch Now") : L("Install and Relaunch"), onQuit: onQuit)
        reply(relaunch ? .install : .dismiss)
    }

    override func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard relaunch else { return super.showReady(toInstallAndRelaunch: reply) }
        relaunch = false
        reply(.install)
    }

    override func dismissUpdateInstallation() {
        relaunch = false
        super.dismissUpdateInstallation()
    }
}
#endif
