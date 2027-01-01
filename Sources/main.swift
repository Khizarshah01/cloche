import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let cloche = Cloche()
    app.delegate = cloche
    #if DEMO
    Demo.start(cloche)
    #endif
    #if VERIFY
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { Task { @MainActor in await cloche.verify() } }
    #endif
    withExtendedLifetime(cloche) { app.run() }
}
