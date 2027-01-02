import SwiftUI
import ServiceManagement

struct SetupView: View {
    let cloche: Cloche
    @State private var deck: Deck
    @State private var glass: Deck
    @State private var dealt = false
    @AppStorage("sound") private var sound = false
    @AppStorage(Deck.livelyKey) private var lively = true
    #if SPARKLE
    // Sparkle remembers this choice even while checks are disabled.
    @AppStorage("SUAutomaticallyUpdate") private var installOnQuit = false
    #endif
    /// The choice made during setup. It counts once setup is finished.
    @State private var wantsLogin = true
    @State private var login = SMAppService.mainApp.status == .enabled

    init(cloche: Cloche) { self.cloche = cloche; _deck = State(initialValue: Deck(vitals: cloche.vitals, access: cloche.access)); _glass = State(initialValue: Deck(vitals: cloche.vitals, access: cloche.access)) }

    var body: some View {
        VStack(spacing: 0) {
            hero
            Group { if cloche.ready { settings } else { steps } }
                .padding(.horizontal, 26).padding(.top, 22).padding(.bottom, 24)
        }
        .frame(width: 520)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: cloche.ready) { was, now in if !was, now, wantsLogin { setLogin(true) } }
        .task { while !Task.isCancelled { cloche.checkAccess(); try? await Task.sleep(for: .seconds(1)) } }
    }

    private func setLogin(_ on: Bool) {
        #if !DEMO
        try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
        login = SMAppService.mainApp.status == .enabled
        #endif
    }

    // MARK: Your own deck, as it stands right now

    private var hero: some View {
        ZStack {
            Dawn()
            if cloche.style == .pane {
                PaneView(deck: glass, glass: false).frame(width: PaneMap.width, height: PaneMap.height(glass.pane.rows)).scaleEffect(0.66, anchor: .top)
                    .frame(height: 214, alignment: .top).offset(y: dealt ? 46 : 190).transition(.move(edge: .bottom).combined(with: .opacity))
            } else { ForEach(Suit.allCases) { s in
                let i = CGFloat(s.rawValue) - CGFloat(Suit.count - 1) / 2
                Face(card: deck[s], deck: deck)
                    .background { Sheet(suit: s) }
                    .scaleEffect(0.42)
                    .rotationEffect(.degrees(dealt ? i * 5 : 0))
                    .offset(x: dealt ? i * 74 : 0, y: dealt ? 40 + i * i * 6 : 190)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } }
        }
        .environment(\.colorScheme, .dark)
        .frame(width: 520, height: 214)
        .clipped()
        .animation(.spring(duration: 0.55, bounce: 0.25), value: cloche.style)
        .onAppear {
            glass.tray.pane = true; glass.tray.beads = cloche.previewBeads(); glass.tray.open(); glass.pane.rows = glass.tray.paneRows; glass.pane.pose()
            for i in glass.tray.beads.indices { glass.tray.beads[i].pos = glass.tray.beads[i].target; glass.tray.beads[i].scale = 1 }
            deck.tray.beads = Array(cloche.previewBeads().prefix(8)); deck.tray.open()
            for i in deck.tray.beads.indices { deck.tray.beads[i].pos = deck.tray.beads[i].target; deck.tray.beads[i].scale = 1 }
            deck.cards.forEach { $0.reveal = 1 }
            withAnimation(.spring(duration: 0.8, bounce: 0.3).delay(0.15)) { dealt = true }
        }
        .onChange(of: cloche.vitals.cores) { deck.gauges.settle(cloche.vitals) }
        .accessibilityHidden(true)
    }

    // MARK: First run

    private var steps: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text(L("Every menu bar icon, in one place")).font(.system(size: 22, weight: .bold))
                Text(L("macOS guards the menu bar, so Cloche needs your OK twice. Quit Cloche and every icon comes back."))
                    .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            step(done: cloche.trusted, next: true, title: L("Let Cloche open your icons"),
                 text: L("In the list that opens, click + and choose Cloche, then turn it on. macOS calls this Accessibility."),
                 button: L("Open Settings")) { Trust.request() }
            step(done: cloche.folder, next: cloche.trusted, title: L("Let Cloche tuck them away"),
                 text: L("Cloche flips the same switches as System Settings › Menu Bar. The right folder is already picked; click Allow."),
                 button: L("Choose Folder")) { cloche.askForFolder() }
            Toggle(L("Open Cloche when your Mac starts"), isOn: $wantsLogin).font(.system(size: 13)).padding(.leading, 37)
        }
    }

    private func step(done: Bool, next: Bool, title: String, text: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 13) {
            DomeMark(full: done).frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(text).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            if done { Text(L("Done")).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary).padding(.top, 3) }
            else if next { Button(button, action: action).buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large) }
            else { Button(button, action: action).buttonBorderShape(.capsule).controlSize(.large) }
        }
    }

    // MARK: Settings

    private var settings: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("Style")).font(.system(size: 17, weight: .bold))
                HStack(spacing: 12) { ForEach(Style.allCases) { s in StylePick(style: s, on: cloche.style == s) { cloche.style = s } } }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Kept in Cloche")).font(.system(size: 17, weight: .bold))
                Text(L("Turn one off to leave it in the menu bar."))
                    .font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(cloche.apps) { app in
                        HStack(spacing: 11) {
                            Image(nsImage: app.icon).resizable().frame(width: 24, height: 24)
                            Text(app.name).font(.system(size: 13)).lineLimit(1)
                            Spacer()
                            if !app.open { Text(L("Not open")).font(.system(size: 12)).foregroundStyle(.secondary) }
                            Toggle(app.name, isOn: Binding(get: { !cloche.isKept(app.id) }, set: { cloche.keep(app.id, !$0) }))
                                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                        }
                        .padding(.vertical, 7)
                        if app.id != cloche.apps.last?.id { Divider().padding(.leading, 35) }
                    }
                    if cloche.apps.isEmpty { Text(L("Apps show up here once they put an icon in the menu bar.")).font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.vertical, 20) }
                }
            }
            .frame(height: min(157, max(60, CGFloat(cloche.apps.count) * 39)))
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Toggle(L("Open at login"), isOn: $login)
                    .onChange(of: login) { _, on in
                        if on != (SMAppService.mainApp.status == .enabled) { setLogin(on) }
                    }
                Toggle(L("Animate opening and closing"), isOn: $lively)
                Toggle(L("Play a note as the pointer crosses each icon"), isOn: $sound)
                HStack {
                    Text(L("Open from anywhere")).foregroundStyle(.primary)
                    Spacer()
                    Text("⌃ ⌥ M").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
            }
            Divider()
            #if SPARKLE
            let updates = cloche.updates
            HStack {
                if let error = updates.startupError {
                    Label(L("Cloche couldn’t start the updater."), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary).help(error)
                    Spacer()
                    if let page = Info.page { Link(L("View Release"), destination: page) }
                } else {
                    Toggle(L("Automatically check for updates"), isOn: Binding(get: { updates.automatic }, set: updates.setAutomatic))
                    Spacer()
                    Toggle(L("Download and install on quit"), isOn: Binding(get: { installOnQuit }, set: updates.setInstallOnQuit))
                        .disabled(!updates.automatic)
                        .help(L("Download updates in the background and install them when you quit Cloche."))
                }
            }
            #endif
            HStack(spacing: 14) {
                Text(L("Cloche %@", Info.version)).foregroundStyle(.secondary)
                Button(cloche.updates.title, action: cloche.updates.check)
                    .buttonStyle(.link).disabled(!cloche.updates.canCheck)
                if let u = Info.contact { Link(L("Contact"), destination: u) }
                Spacer()
                Button(L("Remove Cloche…")) { cloche.askToRemove() }.controlSize(.small)
            }
            .font(.system(size: 12))
        }
        .font(.system(size: 13))
    }
}

/// A style, drawn small enough to choose at a glance.
private struct StylePick: View {
    let style: Style, on: Bool, action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 9) {
                ZStack { Dawn(bar: 9); if style == .deck { cards } else { pane } }
                    .frame(height: 104).clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(on ? Color.accentColor : .primary.opacity(over ? 0.25 : 0), lineWidth: 2.5).padding(-3.5) }
                HStack(spacing: 7) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Color.accentColor : .secondary).font(.system(size: 14))
                    Text(style.name).font(.system(size: 13, weight: .semibold))
                    Text(style.line).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }
        .accessibilityLabel("\(style.name). \(style.line)").accessibilityAddTraits(on ? .isSelected : [])
    }
    private var cards: some View {
        ZStack { ForEach(Array(Suit.allCases.reversed())) { s in let i = CGFloat(s.rawValue)
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Tone.fill(s)).frame(width: 52, height: 64).shadow(color: .black.opacity(0.25), radius: 3, y: 2)
                .rotationEffect(.degrees(Double(i) * (over ? 5 : 3))).offset(x: -14 + i * (over ? 12 : 7), y: 6 + i * 1.2) } }
            .animation(.spring(duration: 0.35, bounce: 0.35), value: over)
    }
    private var pane: some View {
        let t = RoundedRectangle(cornerRadius: 4, style: .continuous)
        return VStack(spacing: 3) {
            HStack(spacing: 4) { ForEach(0..<6, id: \.self) { _ in RoundedRectangle(cornerRadius: 2.2).fill(.white.opacity(0.9)).frame(width: 7, height: 7) } }.frame(width: 72, height: 13).background(t.fill(.white.opacity(0.2)))
            HStack(spacing: 3) {
                t.fill(.white.opacity(0.2)).overlay { Circle().strokeBorder(.white, style: .init(lineWidth: 3.4, dash: [1.6, 1.5])).padding(4) }.frame(width: 34.5, height: 34)
                VStack(spacing: 3) { t.fill(.white.opacity(0.2)); t.fill(.white.opacity(0.2)) }.frame(width: 34.5, height: 34)
            }
            t.fill(.white.opacity(0.2)).overlay { Capsule().fill(Tone.ember).frame(width: 30, height: 2.4) }.frame(width: 72, height: 13)
        }
        .padding(5).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.black.opacity(0.3)).strokeBorder(.white.opacity(0.35), lineWidth: 0.7))
        .scaleEffect(over ? 1.06 : 1).offset(y: 5).animation(.spring(duration: 0.35, bounce: 0.35), value: over)
    }
}

/// The menu bar bead, as a progress mark.
private struct DomeMark: View {
    let full: Bool
    var body: some View {
        ZStack {
            Dome().stroke(.primary.opacity(full ? 1 : 0.35), style: .init(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            Dome(inset: 3.2).fill(.primary).mask(alignment: .bottom) { Rectangle().frame(height: full ? 24 : 0) }
        }
        .animation(.spring(duration: 0.7, bounce: 0.35), value: full)
        .accessibilityHidden(true)
    }
}
/// A glass dome with its knob and plate, as in the menu bar.
private struct Dome: Shape {
    var inset: CGFloat = 0
    func path(in r: CGRect) -> Path {
        let w = r.width * 0.74 - inset * 2, x = r.midX - w / 2, floor = r.maxY - r.height * 0.2 - inset, top = r.minY + r.height * 0.17 + inset
        return Path { p in
            p.move(to: CGPoint(x: x, y: floor)); p.addLine(to: CGPoint(x: x, y: top + w / 2))
            p.addArc(center: CGPoint(x: r.midX, y: top + w / 2), radius: w / 2, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            p.addLine(to: CGPoint(x: x + w, y: floor)); p.closeSubpath()
            guard inset == 0 else { return }
            p.addEllipse(in: CGRect(x: r.midX - 1, y: top - 2.9, width: 2, height: 2))
            p.move(to: CGPoint(x: r.minX + 1, y: r.maxY - 1.6)); p.addLine(to: CGPoint(x: r.maxX - 1, y: r.maxY - 1.6))
        }
    }
}

/// First light over wet grass.
private struct Dawn: View {
    var bar: CGFloat = 34
    var body: some View {
        MeshGradient(width: 3, height: 3, points: [
            [0, 0], [0.5, 0], [1, 0], [0, 0.55], [0.62, 0.42], [1, 0.5], [0, 1], [0.45, 1], [1, 1],
        ], colors: [
            Color(red: 0.23, green: 0.36, blue: 0.42), Color(red: 0.47, green: 0.60, blue: 0.62), Color(red: 0.93, green: 0.80, blue: 0.62),
            Color(red: 0.10, green: 0.24, blue: 0.24), Color(red: 0.38, green: 0.55, blue: 0.48), Color(red: 0.80, green: 0.74, blue: 0.52),
            Color(red: 0.04, green: 0.13, blue: 0.12), Color(red: 0.10, green: 0.27, blue: 0.19), Color(red: 0.30, green: 0.44, blue: 0.26),
        ])
        .overlay(alignment: .top) { Rectangle().fill(.black.opacity(0.22)).frame(height: bar) }
    }
}
