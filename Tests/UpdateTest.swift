// Replaces main.swift only in Tests/updates.sh's temporary copy.
import AppKit
import Sparkle

@MainActor final class UpdateTest: NSObject, NSApplicationDelegate {
    let updates = Updates()
    private weak var updater: SPUUpdater?
    let folder = Bundle.main.bundleURL.deletingLastPathComponent()
    let quit = CommandLine.arguments.contains("quit")
    var staged: Bool { quit || CommandLine.arguments.contains("staged") }
    var opened = false
    var deferred = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let id = Bundle.main.bundleIdentifier!
        precondition(id.hasPrefix("local.cloche.update-test."))
        let defaults = UserDefaults.standard
        if Info.version == "2.0" {
            // Record every launch, including an unexpected one after "Install on Quit".
            let result = defaults.bool(forKey: "sound") ? "ok" : "missing preference"
            defaults.removePersistentDomain(forName: id)
            try! Data(result.utf8).write(to: folder.appendingPathComponent("relaunched"), options: .atomic)
            NSApp.terminate(nil)
            return
        }
        let timer = Timer(timeInterval: 0.2, repeats: true) { _ in MainActor.assumeIsolated { self.choose() } }
        RunLoop.main.add(timer, forMode: .modalPanel)
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { fatalError("Update timed out") }
        NotificationCenter.default.addObserver(self, selector: #selector(found), name: .SUUpdaterDidFindValidUpdate, object: nil)
        updates.start()
        if CommandLine.arguments.contains("invalid") {
            precondition(updates.startupError != nil && !updates.canCheck)
            updates.setAutomatic(true)
            updates.setInstallOnQuit(true)
            precondition(!updates.automatic && !defaults.bool(forKey: "SUEnableAutomaticChecks"))
            precondition(!defaults.bool(forKey: "SUAutomaticallyUpdate"))
            NSApp.terminate(nil)
            return
        }
        precondition(!updates.automatic && !defaults.bool(forKey: "SUAutomaticallyUpdate"))
        precondition(updates.canCheck && updates.title == L("Check for Updates…"))
        updates.setAutomatic(true)
        if staged {
            updates.setInstallOnQuit(true)
            updates.setAutomatic(false)
            precondition(defaults.bool(forKey: "SUAutomaticallyUpdate"))
            updates.setAutomatic(true)
        }
        Task {
            while updates.notice == nil || !updates.canCheck { try? await Task.sleep(for: .milliseconds(100)) }
            precondition(updates.notice == (staged ? .ready("2.0") : .available("2.0")))
            precondition(updates.title.contains("2.0"))
            if CommandLine.arguments.contains("retry") {
                await checkReminder()
                NSApp.terminate(nil)
                return
            }
            if !staged { updates.setAutomatic(false) }
            opened = true
            updates.check()
        }
    }

    @objc private func found(_ note: Notification) { updater = note.object as? SPUUpdater }

    private func checkReminder() async {
        guard let updater else { fatalError("Missing Sparkle updater") }
        func recheck() async {
            updater.checkForUpdatesInBackground()
            precondition(updater.sessionInProgress)
            while updater.sessionInProgress { try? await Task.sleep(for: .milliseconds(50)) }
        }
        let offline = folder.appendingPathComponent("offline")
        try! Data().write(to: offline)
        await recheck()
        precondition(updates.notice == .available("2.0"), "A temporary failure erased the reminder")
        try! FileManager.default.removeItem(at: offline)
        try! Data().write(to: folder.appendingPathComponent("current"))
        await recheck()
        precondition(updates.notice == nil && updates.canCheck, "A withdrawn update is still offered")
    }

    private func choose() {
        func children(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(children) }
        guard let view = NSApp.modalWindow?.contentView else { return }
        precondition(opened, "Startup and background checks must not interrupt the user")
        let views = children(view)
        precondition(views.contains { ($0 as? NSTextView)?.string.contains("Test release notes") == true })
        let accept = staged ? L("Relaunch Now") : L("Install and Relaunch")
        let postpone = staged ? L("Install on Quit") : L("Later")
        let title = deferred ? accept : postpone
        let button = views.compactMap { $0 as? NSButton }.first { $0.title == title }!
        // A relaunch after "Later" must fail the test, even if the update itself works.
        if deferred { UserDefaults.standard.set(true, forKey: "sound") }
        button.performClick(nil)
        if !deferred {
            deferred = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                precondition(self.updates.canCheck)
                precondition(self.updates.notice == (self.staged ? .ready("2.0") : .available("2.0")))
                if self.quit { NSApp.terminate(nil); return }
                self.updates.check()
            }
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared, test = UpdateTest()
    app.setActivationPolicy(.accessory)
    app.delegate = test
    withExtendedLifetime(test) { app.run() }
}
