import AppKit
import Combine
import QueueCore
import SwiftUI

/// The menu bar icon, with the number of sessions waiting on you. A click opens or closes the queue.
@MainActor
final class StatusBarController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let store: QueueStore
    private let panel: QueuePanelController
    private var cancellable: AnyCancellable?

    init(store: QueueStore) {
        self.store = store
        self.panel = QueuePanelController(store: store)
        super.init()
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePanel)
            button.imagePosition = .imageLeading
        }
        updateButton()
        cancellable = store.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in self?.updateButton() }
        }
    }

    @objc func togglePanel() {
        panel.toggle()
    }

    private func updateButton() {
        guard let button = statusItem.button else { return }
        let waiting = store.waitingCount
        let image = NSImage(systemSymbolName: waiting > 0 ? "square.stack.3d.up.fill" : "square.stack.3d.up",
                            accessibilityDescription: "Fila de agentes")
        image?.isTemplate = true
        button.image = image
        button.title = waiting > 0 ? "\(waiting)" : ""
        button.toolTip = waiting > 0 ? "\(waiting) esperando você" : "Fila de agentes"
    }
}

/// The queue panel: a column of widgets in the top-right corner of the screen,
/// just under the menu bar. Closes on a click outside, on Esc, or after "Abrir".
@MainActor
final class QueuePanelController {
    private let store: QueueStore
    private var panel: PopupPanel?
    private var hosting: NSHostingView<QueuePanel>?
    private var outsideClickMonitor: Any?
    private var keyMonitor: Any?
    private var cancellable: AnyCancellable?
    private(set) var isOpen = false

    /// Room around the widgets so their shadows are not cut (the view pads itself by this much).
    static let shadowMargin: CGFloat = 10

    init(store: QueueStore) {
        self.store = store
        cancellable = store.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in self?.layout() }
        }
        store.onOpenSession = { [weak self] in self?.close() }
    }

    func toggle() {
        if isOpen { close() } else { open() }
    }

    func open() {
        if panel == nil { build() }
        guard let panel = panel else { return }
        store.panelIsOpen = true
        store.hidePopup()
        store.refresh(forceAgents: true)
        layout()
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 1
        }
        isOpen = true
        installMonitors()
    }

    func close() {
        guard isOpen else { return }
        panel?.orderOut(nil)
        isOpen = false
        store.panelIsOpen = false
        removeMonitors()
    }

    private func build() {
        let hosting = NSHostingView(rootView: QueuePanel(store: store))
        let panel = PopupPanel.makeFloating()
        panel.hasShadow = false // each widget draws its own shadow
        panel.contentView = hosting
        self.hosting = hosting
        self.panel = panel
    }

    /// Top-right corner of the screen with the menu bar, as in the design.
    private func layout() {
        guard let panel = panel, let hosting = hosting else { return }
        guard let frame = (NSScreen.screens.first ?? NSScreen.main)?.visibleFrame else { return }
        let fitting = hosting.fittingSize
        let size = NSSize(width: fitting.width, height: min(fitting.height, frame.height))
        let margin = QueuePanelController.shadowMargin
        let origin = NSPoint(x: frame.maxX - size.width - (12 - margin),
                             y: frame.maxY - size.height - (10 - margin))
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    private func installMonitors() {
        removeMonitors()
        // Clicks in other apps close the panel. Clicks on the menu bar icon toggle it instead.
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.close() }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event } // Esc
            Task { @MainActor in self?.close() }
            return nil
        }
    }

    private func removeMonitors() {
        if let monitor = outsideClickMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = keyMonitor { NSEvent.removeMonitor(monitor) }
        outsideClickMonitor = nil
        keyMonitor = nil
    }
}

/// Real macOS vibrancy (blurs what is behind the window), for each widget.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}
