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
        let image = MenuBarGlyph.image(filled: waiting > 0)
        image.accessibilityDescription = t("Agent queue", "Fila de agentes")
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
        // Main display changed in System Settings, a monitor came or went, the lid closed:
        // move to the new main display right away.
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in Task { @MainActor in self?.layout() } }
            .store(in: &cancellables)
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
        guard let frame = MainDisplay.visibleFrame else { return }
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

/// Meu querido in the menu bar: his hard hat over two eyes, in one color so macOS can tint it.
/// With someone waiting, the face fills in.
enum MenuBarGlyph {
    static func image(filled: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { rect in
            let s = rect.width / 24
            NSColor.black.set()
            let dome = NSBezierPath()
            dome.move(to: NSPoint(x: 4.5 * s, y: 10 * s))
            dome.curve(to: NSPoint(x: 19.5 * s, y: 10 * s),
                       controlPoint1: NSPoint(x: 4.5 * s, y: 3.5 * s), controlPoint2: NSPoint(x: 19.5 * s, y: 3.5 * s))
            dome.close()
            dome.fill()
            NSBezierPath(roundedRect: NSRect(x: 2.5 * s, y: 9.5 * s, width: 19 * s, height: 2.6 * s),
                         xRadius: 1.3 * s, yRadius: 1.3 * s).fill()
            let face = NSBezierPath(roundedRect: NSRect(x: 5 * s, y: 12.8 * s, width: 14 * s, height: 8.6 * s),
                                    xRadius: 3.6 * s, yRadius: 3.6 * s)
            if filled {
                face.fill()
                NSGraphicsContext.current?.compositingOperation = .destinationOut
            } else {
                face.lineWidth = 1.8 * s
                face.stroke()
            }
            for x in [9.6, 14.4] {
                NSBezierPath(ovalIn: NSRect(x: (x - 1.4) * s, y: (16.6 - 1.4) * s, width: 2.8 * s, height: 2.8 * s)).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// The main display, the one marked as main in System Settings › Displays (with the menu bar).
/// The queue and the pop-ups always go there, whatever display has the focus.
enum MainDisplay {
    static var visibleFrame: NSRect? {
        // NSScreen.screens[0] is the main display; NSScreen.main is just the one with the focus.
        (NSScreen.screens.first ?? NSScreen.main)?.visibleFrame
    }
}
