import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private var statusItem: NSStatusItem!
    private var popover: NSPopover?
    /// Remembered across launches. The panel cannot be measured until it has been laid out, and
    /// it is not laid out until it is first shown — so on the first click of every launch there
    /// was nothing to size the popover with, and it opened at its natural height with its top
    /// off the screen. Last run's height is a far better opening guess than none.
    private var panelHeight: CGFloat = UserDefaults.standard.double(forKey: "panelHeight")
    /// Which page the popover is on. Back to the quota each time it closes: that is what the icon
    /// is clicked for.
    private let route = PanelRoute()
    /// The page has just been turned, so the next height is for the page and not for a new reading.
    private var turning = false
    private var routeWatch: AnyCancellable?
    private var panelInWindow: NSWindow?
    private let store = Store()
    private let updates = Updater.shared
    private var appearanceObserver: NSKeyValueObservation?
    private var outsideMonitor: Any?
    private var prefsWatch: AnyCancellable?
    private var localMonitor: Any?
    private var escapeMonitor: Any?

    func applicationDidFinishLaunching(_ n: Notification) {
        // Before the first view is built, or the first frame renders in the wrong language.
        Loc.language = Prefs.shared.language
        NSApp.setActivationPolicy(.accessory)   // menu bar only, no Dock icon

        buildStatusItem()
        buildMainMenu()

        Notifier.shared.start()
        // An app update ships a new hook script; the copy on disk is the one that actually runs.
        HookProvider.refreshScript(source: Self.bundledHook)
        Notifier.shared.onOpen = { [weak self] p in self?.activate(p) }

        store.onSnapshot = { [weak self] snap in
            self?.redraw(snap)
            self?.checkPrices()
        }
        store.start()

        // After the interface is up, never before it: an update check is a convenience, and a
        // convenience must not be on the path between launching and seeing a number.
        updates.start(consent: Prefs.shared.updateChecks)
        // Already a login item — preferences reset, or added by hand — is an answer too.
        if Prefs.shared.loginItemUnasked { Prefs.shared.syncLoginItem() }

        // `.old`/`.new`, and only when the name actually changed. Without that this is a loop:
        // `redraw` assigns `button.image`, assigning it makes AppKit re-resolve the button's
        // effective appearance, re-resolving fires this observer, and the observer redraws.
        // Measured at about 3,050 redraws a second — half a core on an app that is doing
        // nothing, and the reason the CPU climbed rather than settled.
        appearanceObserver = statusItem.button?.observe(\.effectiveAppearance,
                                                       options: [.old, .new]) { [weak self] _, change in
            guard change.oldValue?.name != change.newValue?.name else { return }
            Task { @MainActor in self?.redraw(self?.store.snapshot ?? Snapshot()) }
        }

        // The first launch on this Mac shows the panel once. An icon that landed behind the notch
        // looks exactly like an app that did not start.
        if Self.isFirstLaunch(.standard) { showPanelWindow() }

        // Density and the used/remaining convention both change what the glyph says. Without
        // this the settings window updates instantly and the menu bar keeps showing the old
        // reading for up to twenty seconds, which reads as the switch not having worked.
        prefsWatch = Prefs.shared.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.redraw(self.store.snapshot)
            }
        }
    }

    /// Opening an app that is already running asks it to show itself. This one had nothing to show:
    /// no Dock icon, no window, and an icon macOS may have hidden behind the notch.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showPanelWindow()
        return false
    }

    /// True once, and never for somebody who updated: `panelHeight` is written the first time the
    /// panel is laid out, by every version before this one too.
    static func isFirstLaunch(_ defaults: UserDefaults) -> Bool {
        guard defaults.object(forKey: "introduced") == nil else { return false }
        defaults.set(true, forKey: "introduced")
        return defaults.double(forKey: "panelHeight") <= 0
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// Rides on the sweep instead of keeping a timer: a sleeping Mac sweeps nothing, and a day
    /// is long enough that any sweep will do.
    private func checkPrices() {
        // A build without the updater is a development one, and those ask nobody for anything.
        let consent = Prefs.shared.updateChecks == true && Updater.isBuilt
        Task { @MainActor [weak self] in
            if await PriceFeed.shared.refreshIfDue(consent: consent) { self?.store.refresh() }
        }
    }

    // MARK: Status item

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(clicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        redraw(store.snapshot)
    }

    /// Redrawn only when a snapshot lands — every 20 s while you work, every 5 min when nothing
    /// is moving. No timer of its own, no animation: a menu bar that moves all day is an anxiety
    /// source, not an information source.
    /// The guard in `redraw` is not an optimisation — see `PaintedState`.
    private var painted = PaintedState()

    private func redraw(_ snap: Snapshot) {
        guard let button = statusItem?.button else { return }
        // The button's own appearance, never the app's. macOS darkens the menu bar to suit the
        // wallpaper independently of Light/Dark mode, so an app-level check paints black glyphs
        // onto a dark bar and the icon simply vanishes.
        let dark = button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let image = StatusIcon.render(snap, mode: Prefs.shared.menuBarMode, dark: dark, prefs: .shared)
        let sentence = snap.spoken(remaining: Prefs.shared.showRemaining)
        // Compared on what was actually drawn, not on a key naming the inputs. The glyph carries
        // a countdown, so a key would have to know about time — and a key that falls out of step
        // with the renderer freezes the menu bar, which is a worse bug than the one it fixes.
        guard painted.adopt(image.tiffRepresentation, sentence) else { return }
        button.image = image
        // A zero-size image would leave an invisible, unclickable item — say something instead.
        button.title = image.size.width > 1 ? "" : "AI"
        button.toolTip = sentence
        button.setAccessibilityLabel("PWE AI Bar")
        button.setAccessibilityValue(sentence)
        if ProcessInfo.processInfo.environment["PWEBAR_DEBUG"] != nil {
            FileHandle.standardError.write(Data("""
            [redraw] image=\(Int(image.size.width))x\(Int(image.size.height))             dark=\(dark) visible=\(statusItem.isVisible) len=\(statusItem.length)             windows=\(snap.windows.count) buttonWindow=\(button.window != nil)

            """.utf8))
        }
    }

    @objc private func clicked() {
        let rightClick = NSApp.currentEvent?.type == .rightMouseUp
            || NSApp.currentEvent?.modifierFlags.contains(.control) == true
        rightClick ? showMenu() : togglePopover()
    }

    // MARK: Panel

    /// Built on first open, then reused.
    ///
    /// Two things here. Building the SwiftUI graph at launch costs real memory for a panel most
    /// launches never show — deferring it is most of the difference between a menu-bar app that
    /// sits at ninety megabytes and one that sits well below. And it is built *once*: rebuilding
    /// the hosting controller on every open threw away SwiftUI's state each time and made the
    /// panel visibly slow to appear.
    ///
    /// `.applicationDefined` rather than `.transient` on purpose. A transient popover closes
    /// itself on any click outside — including the click on our own status item — and then our
    /// action fires and reopens it. The two cancel out and the icon reads as dead. Owning the
    /// dismissal means one click is one toggle.
    private func makePopover() -> NSPopover {
        if let popover { return popover }
        let p = NSPopover()
        p.behavior = .applicationDefined
        p.animates = false
        p.contentViewController = NSHostingController(rootView: panel)
        routeWatch = route.$page.dropFirst().sink { [weak self] _ in self?.turning = true }
        popover = p
        return p
    }

    private var panel: PanelRoot {
        makePanel(route: route, usableHeight: { [weak self] in
                  // The screen the status item is actually on. `NSScreen.main` is the screen
                  // holding the key window, which for a menu-bar app is whatever other app is
                  // frontmost — with a laptop plus an external display that is routinely the
                  // wrong one, and the panel would size against the wrong height.
                  self?.statusItem?.button?.window?.screen?.visibleFrame.height
              },
              onHeight: { [weak self] page, h in self?.resizePanel(to: h, for: page) })
    }

    private func makePanel(route: PanelRoute, usableHeight: @escaping () -> CGFloat?,
                           onHeight: @escaping (PanelPage, CGFloat) -> Void) -> PanelRoot {
        let quota = PanelView(store: store,
                  onTrophy: { route.page = .trophy },
                  onSettings: { [weak self] in self?.showSettings() },
                  onTools: { [weak self] in self?.showTools() },
                  onOpen: { [weak self] p in self?.activate(p) },
                  updates: updates,
                  usableHeight: usableHeight,
                  onHeight: { onHeight(.quota, $0) },
                  onOpenClaude: { [weak self] in self?.store.openClaudeCode() })
        return PanelRoot(quota: quota, store: store, route: route, usableHeight: usableHeight, onHeight: onHeight,
                         onChange: { [weak self] in self?.store.refresh() },
                         onSave: { [weak self] kind, data in
                             // The popover floats above other windows, the save dialog included.
                             self?.closePopover()
                             ShareExport.save(data, as: kind)
                         })
    }

    /// The panel in an ordinary window, for when the icon cannot be clicked because it cannot be
    /// seen. Below it, the one thing that usually brings the icon back.
    private func showPanelWindow() {
        closePopover()
        store.refresh()
        if let w = panelInWindow { present(w); return }
        let w = panelWindow(title: "PWE AI Bar", size: NSSize(width: Theme.panelWidth, height: 480))
        let hint = PanelWindow.hintHeight
        let view = makePanel(route: PanelRoute(), usableHeight: { [weak w] in w?.screen.map { $0.visibleFrame.height - hint } },
                         onHeight: { [weak w] _, h in w?.setContentHeight(h + hint, animate: false) })
        w.contentView = NSHostingView(rootView: PanelWindow(panel: view))
        panelInWindow = w
        present(w)
    }

    /// The panel says how tall it wants to be; this is what makes the popover that size.
    ///
    /// Left to constraint propagation alone this went wrong twice, in opposite directions — a
    /// popover stuck at 300 pt with the panel scrolling inside it, then a popover so tall its
    /// header sat above the menu bar. Setting `contentSize` outright is not a workaround for
    /// either; it is the size being stated once, by the half of the code that can measure it,
    /// to the half that owns the window.
    private func resizePanel(to height: CGFloat, for page: PanelPage) {
        // Turning a page is somebody asking for another height, so it is applied at once. The ones
        // that arrive with readings are not: see below.
        if turning || page != .quota, height > 0 {
            turning = false
            popover?.contentSize = NSSize(width: Theme.panelWidth, height: height)
        }
        guard page == .quota, height > 0, abs(height - panelHeight) > 0.5 else { return }
        panelHeight = height
        UserDefaults.standard.set(height, forKey: "panelHeight")
        // Deliberately not applied while the panel is open. Resizing a popover that is already
        // on screen makes AppKit re-anchor it, and on a status item that is how its top ends up
        // above the menu bar. A reading that arrives mid-view scrolls instead — the content
        // stays reachable — and the new height takes effect the next time it is opened.
        guard popover?.isShown != true else { return }
        popover?.contentSize = NSSize(width: Theme.panelWidth, height: height)
    }

    private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover?.isShown == true { closePopover(); return }

        store.refresh()
        let popover = makePopover()
        // Size it before it is shown. A popover that grows after it is on screen is re-anchored
        // by AppKit, and on a status item that is how its top ends up off the top of the screen.
        if panelHeight > 0 {
            popover.contentSize = NSSize(width: Theme.panelWidth, height: panelHeight)
        }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        // With keyboard navigation on, the first button would open with a ring round it, as if it
        // had been chosen. Tab still starts from there.
        popover.contentViewController?.view.window?.makeFirstResponder(nil)
        button.highlight(true)

        // Dismiss on the next click anywhere else — including in another app, which a local
        // monitor alone would miss.
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor in self?.closePopover() }
            }
        // Escape closes it. `.applicationDefined` means we own dismissal entirely, and a panel
        // you can open with the mouse but not close with the keyboard is a panel that traps you.
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard event.keyCode == 53 else { return event }   // Escape
            Task { @MainActor in self?.closePopover() }
            return nil
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                // A click inside the popover is not a dismissal; a click anywhere else is.
                if let self, !self.isPanel(event.window), event.window !== self.statusItem.button?.window {
                    Task { @MainActor in self.closePopover() }
                }
                return event
            }
    }

    /// The panel, or something hanging off it: the price is edited in a popover of its own.
    private func isPanel(_ window: NSWindow?) -> Bool {
        let panel = popover?.contentViewController?.view.window
        var w = window
        while let this = w {
            if this === panel { return true }
            w = this.parent
        }
        return false
    }

    private func closePopover() {
        popover?.performClose(nil)
        if route.page != .quota { route.page = .quota }
        statusItem.button?.highlight(false)
        if let m = outsideMonitor { NSEvent.removeMonitor(m); outsideMonitor = nil }
        if let m = localMonitor { NSEvent.removeMonitor(m); localMonitor = nil }
        if let m = escapeMonitor { NSEvent.removeMonitor(m); escapeMonitor = nil }
    }

    private func showMenu() {
        closePopover()
        let menu = NSMenu()
        let refresh = menu.addItem(withTitle: L("menu.refreshNow", "Refresh now"), action: #selector(refreshNow), keyEquivalent: "r")
        refresh.target = self
        let trophy = menu.addItem(withTitle: L("menu.trophy", "Trophy…"), action: #selector(showTrophy), keyEquivalent: "")
        trophy.target = self
        let settings = menu.addItem(withTitle: L("menu.settings", "Settings…"), action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        if updates.isRunning {
            // Asking by hand is its own consent for one check, whatever the switch says. A
            // version a scheduled check already found takes the item's place.
            let title = updates.pending.map { String(format: L("menu.updateTo", "Update to %@…"), $0) }
                ?? L("menu.checkForUpdates", "Check for Updates…")
            let check = menu.addItem(withTitle: title, action: #selector(checkForUpdates), keyEquivalent: "")
            check.target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: L("menu.quitNamed", "Quit PWE AI Bar"),
                     action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func refreshNow() { store.refresh(forceClaude: true, asked: true) }

    @objc private func checkForUpdates() { updates.checkNow() }

    // MARK: Windows

    @objc private func showTrophy() {
        if popover?.isShown != true { togglePopover() }
        route.page = .trophy
    }

    /// Built on first use: it holds nothing until it is shown, and nothing again once closed.
    private lazy var settings = SettingsWindow(
        prefs: .shared,
        model: { [weak self] in
            SettingsModel(actions: .init(
                installHooks: { self?.installHooks() ?? false },
                saveToken: { t in
                    guard let self else { return .failed(-1) }
                    return await self.store.saveToken(t)
                },
                refresh: { self?.store.refresh() },
                openClaude: { self?.store.openClaudeCode() }))
        },
        view: { [store, updates] model, onHeight in
            SettingsView(model: model, store: store, prefs: .shared, updates: updates, onHeight: onHeight)
        })

    @objc private func showSettings() { closePopover(); settings.show() }

    /// Where the panel sends somebody whose login or token needs putting right.
    private func showTools() { closePopover(); settings.show(.tools) }

    private func panelWindow(title: String, size: NSSize) -> NSWindow {
        let w = KeyableWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        w.title = title
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.center()
        return w
    }

    private func present(_ w: NSWindow) {
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    // MARK: Actions

    private static var bundledHook: URL? {
        Bundle.resources.url(forResource: "pwe-ai-bar-hook", withExtension: "sh")
    }

    private func installHooks() -> Bool {
        guard let src = Self.bundledHook else { return false }
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/pwe-ai-bar")
        let dst = dir.appendingPathComponent("pwe-ai-bar-hook.sh")
        return HookProvider.install(scriptPath: dst.path, source: src)
    }

    /// Bring the agent's own app forward. Falls back to its website when nothing is installed —
    /// clicking "go look" and having nothing happen is worse than opening the wrong thing.
    ///
    /// First the app the session is actually in. Somebody using Claude Code in a terminal was sent to
    /// the desktop app, where the question they had been told about was nowhere to be seen.
    private func activate(_ p: Provider) {
        for id in [store.snapshot.app(of: p)].compactMap({ $0 }) + p.bundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
                return
            }
        }
        if let u = p.fallbackURL { NSWorkspace.shared.open(u) }
    }

    /// An accessory app shows no menu bar, but a main menu is still what wires up ⌘C / ⌘V / ⌘W
    /// inside text fields and windows.
    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L("menu.settings", "Settings…"), action: #selector(showSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("menu.quit", "Quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let winItem = NSMenuItem()
        let win = NSMenu(title: "Window")
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winItem.submenu = win
        main.addItem(winItem)

        NSApp.mainMenu = main
    }
}

/// A titled window that can still take focus while the app runs as an accessory. The default
/// refuses key status for a non-activating app, which would leave the push-URL field uneditable.
final class KeyableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// The panel with a line under it about where the icon went.
private struct PanelWindow: View {
    static let hintHeight: CGFloat = 76
    let panel: PanelRoot
    @ObservedObject var prefs = Prefs.shared
    var body: some View {
        VStack(spacing: 0) {
            panel
            Theme.hairline.frame(height: 1)
            HStack(spacing: Theme.s3) {
                Text(L("window.panel.hint",
                       "This app lives in the menu bar, near the clock. With a full menu bar, macOS hides icons behind the notch."))
                    .font(Theme.sans(11)).foregroundStyle(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if prefs.menuBarMode == .full {
                    Button(L("window.panel.compact", "Make it narrower")) { prefs.menuBarMode = .compact }
                        .font(Theme.sans(11))
                }
            }
            .padding(.horizontal, Theme.s3)
            .frame(height: Self.hintHeight - 1)
        }
        .frame(width: Theme.panelWidth)
        .background(Theme.surface)
    }
}
