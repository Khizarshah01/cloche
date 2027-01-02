// Replaces main.swift only in Tests/updates.sh's temporary copy.
import AppKit

@MainActor final class UpdateTest: NSObject, NSApplicationDelegate {
    let updates = Updates()
    let quit = CommandLine.arguments.contains("quit")
    var staged: Bool { quit || CommandLine.arguments.contains("staged") }
    var opened = false
    var deferred = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let id = Bundle.main.bundleIdentifier!
        precondition(id.hasPrefix("local.cloche.update-test."))
        let defaults = UserDefaults.standard
        if Info.version == "2.0" {
            precondition(defaults.bool(forKey: "sound"))
            defaults.removePersistentDomain(forName: id)
            let marker = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("relaunched")
            try! Data().write(to: marker)
            NSApp.terminate(nil)
            return
        }
        updates.start()
        precondition(!updates.automatic && !defaults.bool(forKey: "SUAutomaticallyUpdate"))
        precondition(updates.canCheck && updates.title == L("Check for Updates…"))
        let timer = Timer(timeInterval: 0.2, repeats: true) { _ in MainActor.assumeIsolated { self.choose() } }
        RunLoop.main.add(timer, forMode: .modalPanel)
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { fatalError("Update timed out") }
        updates.automatic = true
        if staged {
            updates.setInstallOnQuit(true)
            updates.automatic = false
            precondition(defaults.bool(forKey: "SUAutomaticallyUpdate"))
            updates.automatic = true
        }
        Task {
            while updates.notice == nil || !updates.canCheck { try? await Task.sleep(for: .milliseconds(100)) }
            precondition(updates.notice == (staged ? .ready("2.0") : .available("2.0")))
            precondition(updates.title.contains("2.0"))
            if !staged { updates.automatic = false }
            opened = true
            updates.check()
        }
    }

    private func choose() {
        func children(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(children) }
        guard let view = NSApp.modalWindow?.contentView else { return }
        precondition(opened, "A background check must not interrupt the user")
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
