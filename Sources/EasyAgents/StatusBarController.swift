import AppKit
import Combine
import QueueCore
import SwiftUI

/// The menu bar icon: how many sessions wait on you and, if turned on, the 5-hour usage
/// ("2 · 72%"). A click opens or closes the queue.
@MainActor
final class StatusBarController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let store: QueueStore
    private let settings: AppSettings
    private let panel: QueuePanelController
    private var cancellables: Set<AnyCancellable> = []

    init(store: QueueStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
        self.panel = QueuePanelController(store: store, settings: settings)
        super.init()
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePanel)
            button.imagePosition = .imageLeading
        }
        updateButton()
        for publisher in [store.objectWillChange.eraseToAnyPublisher(), settings.objectWillChange.eraseToAnyPublisher()] {
            publisher.sink { [weak self] _ in
                Task { @MainActor in self?.updateButton() }
            }
            .store(in: &cancellables)
        }
    }

    @objc func togglePanel() {
        panel.toggle()
    }

    private func updateButton() {
        guard let button = statusItem.button else { return }
        let t = settings.t
        let waiting = store.waitingCount
        let image = NSImage(systemSymbolName: waiting > 0 ? "square.stack.3d.up.fill" : "square.stack.3d.up",
                            accessibilityDescription: t("Agent queue", "Fila de agentes"))
        image?.isTemplate = true
        button.image = image

        var parts: [String] = []
        if waiting > 0 { parts.append("\(waiting)") }
        let five = store.usage?.fiveHour
        if settings.showUsageInMenuBar, let five = five {
            parts.append("\(Int(five.usedPercentage.rounded()))%")
        }
        button.title = parts.joined(separator: " · ")

        var tip = waiting > 0 ? t("\(waiting) waiting on you", "\(waiting) esperando você") : t("Agent queue", "Fila de agentes")
        if let five = five {
            tip += t(" · 5-hour limit at \(Int(five.usedPercentage.rounded()))%",
                     " · limite de 5 horas em \(Int(five.usedPercentage.rounded()))%")
        }
        button.toolTip = tip
    }
}

/// The queue panel: a column of widgets in the top-right corner of the screen,
/// just under the menu bar. Closes on a click outside, on Esc, or after "Open".
@MainActor
final class QueuePanelController {
    private let store: QueueStore
    private let settings: AppSettings
    private var panel: PopupPanel?
    private var hosting: NSHostingView<QueuePanel>?
    private var outsideClickMonitor: Any?
    private var keyMonitor: Any?
    private var cancellables: Set<AnyCancellable> = []
    private(set) var isOpen = false

    /// Room around the widgets so their shadows are not cut (the view pads itself by this much).
    static let shadowMargin: CGFloat = 10

    init(store: QueueStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
        for publisher in [store.objectWillChange.eraseToAnyPublisher(), settings.objectWillChange.eraseToAnyPublisher()] {
            publisher.sink { [weak self] _ in
                Task { @MainActor in self?.layout() }
            }
            .store(in: &cancellables)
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
        let root = QueuePanel(store: store, settings: settings, onResize: { [weak self] in self?.layout() })
        let hosting = NSHostingView(rootView: root)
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
