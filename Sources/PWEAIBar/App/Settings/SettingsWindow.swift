import AppKit
import Combine
import SwiftUI

/// The settings window: a toolbar with four pages, the way a Mac app's settings look.
///
/// The toolbar is AppKit's because this app has no SwiftUI `App` to hang a `Settings` scene on.
/// The page is one SwiftUI view, and the window takes the height that view measures.
@MainActor
final class SettingsWindow: NSObject, NSToolbarDelegate, NSWindowDelegate {
    private let make: (SettingsModel, @escaping (CGFloat) -> Void) -> SettingsView
    private let prefs: Prefs
    private let makeModel: () -> SettingsModel
    private var model: SettingsModel?
    private(set) var window: NSWindow?
    private var watch: Set<AnyCancellable> = []
    /// Where the reader last left it, for this run of the app.
    private var topLeft: NSPoint?
    /// The first height sizes the window before anybody has looked at it, and must not animate.
    private var sized = false

    init(prefs: Prefs, model: @escaping () -> SettingsModel,
         view: @escaping (SettingsModel, @escaping (CGFloat) -> Void) -> SettingsView) {
        self.prefs = prefs; makeModel = model; make = view
    }

    /// Nil opens the page it was last on.
    func show(_ tab: SettingsTab? = nil) {
        let w = window ?? build()
        if let tab { model?.tab = tab }
        model?.reload()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        // Nothing is picked until the reader picks it: a ring round the first switch reads as if it
        // had just been changed. Tab still starts from the top.
        w.makeFirstResponder(nil)
    }

    private func build() -> NSWindow {
        let model = makeModel()
        let w = KeyableWindow(contentRect: NSRect(x: 0, y: 0, width: SettingsView.width, height: 420),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.delegate = self
        let toolbar = NSToolbar(identifier: "settings")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        w.toolbar = toolbar
        w.toolbarStyle = .preference
        self.model = model
        window = w
        sized = false
        w.contentView = NSHostingView(rootView: make(model) { [weak self] in self?.fit($0) })
        // `receive(on:)`, because a published value is announced before it is set.
        model.$tab.receive(on: RunLoop.main).sink { [weak self] _ in self?.label() }.store(in: &watch)
        prefs.$language.dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.label() }.store(in: &watch)
        label()
        if let topLeft { w.setFrameTopLeftPoint(topLeft) } else { w.center() }
        return w
    }

    private func fit(_ height: CGFloat) {
        guard let window else { return }
        let animate = sized && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        window.setContentHeight(height, animate: animate)
        if !sized, topLeft == nil { window.center() }
        sized = true
    }

    /// The title is the page's name, and the picked page is the lit one.
    private func label() {
        guard let window, let model else { return }
        window.title = model.tab.title
        window.toolbar?.selectedItemIdentifier = .init(model.tab.rawValue)
        for item in window.toolbar?.items ?? [] {
            if let tab = SettingsTab(rawValue: item.itemIdentifier.rawValue) { item.label = tab.title }
        }
    }

    /// Closed, it is gone: a window kept around would go on redrawing its preview all day.
    func windowWillClose(_ n: Notification) {
        guard let w = window else { return }
        topLeft = NSPoint(x: w.frame.minX, y: w.frame.maxY)
        watch = []
        w.toolbar?.delegate = nil
        window = nil; model = nil
        // After the close has finished with it.
        DispatchQueue.main.async { w.contentView = nil }
    }

    /// Back from System Settings, perhaps with a different answer about notifications.
    func windowDidBecomeKey(_ n: Notification) { model?.reloadPermission() }

    // MARK: Toolbar

    private var identifiers: [NSToolbarItem.Identifier] { SettingsTab.allCases.map { .init($0.rawValue) } }
    func toolbarDefaultItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] { identifiers }
    func toolbarAllowedItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] { identifiers }
    func toolbarSelectableItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] { identifiers }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let tab = SettingsTab(rawValue: id.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = tab.title
        item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: nil)
        item.target = self
        item.action = #selector(pick)
        return item
    }

    @objc private func pick(_ item: NSToolbarItem) {
        if let tab = SettingsTab(rawValue: item.itemIdentifier.rawValue) { model?.tab = tab }
    }
}
