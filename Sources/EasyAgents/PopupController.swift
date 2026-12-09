import AppKit
import QueueCore
import SwiftUI

/// Borderless panel that can still take clicks without stealing focus from your app.
final class PopupPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    /// Transparent, borderless, above other windows, on every Space, never steals focus.
    static func makeFloating() -> PopupPanel {
        let panel = PopupPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        return panel
    }
}

/// The widget that pops up by itself in the top-right corner when a session
/// starts waiting on you or finishes. Hides after a few seconds unless the
/// mouse is over it; the session stays in the queue either way.
@MainActor
final class PopupController {
    static let visibleSeconds: Double = 12
    static let maxItems = 3

    private var panel: PopupPanel?
    private var hideTask: Task<Void, Never>?
    private var current: [QueueItem] = []

    func show(_ newItems: [QueueItem], store: QueueStore) {
        // Newest events first, keep what is still on screen, waiting before ready.
        let kept = current.filter { old in !newItems.contains { $0.id == old.id } }
        var merged = Array((newItems + kept).prefix(PopupController.maxItems))
        merged.sort { ($0.group == .waiting ? 0 : 1) < ($1.group == .waiting ? 0 : 1) }
        current = merged

        let root = PopupView(
            items: merged,
            store: store,
            onClose: { [weak self] in self?.hide() },
            onHover: { [weak self] hovering in
                if hovering { self?.cancelHide() } else { self?.scheduleHide() }
            }
        )
        let hosting = NSHostingView(rootView: root)
        let size = hosting.fittingSize
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]

        // Real macOS vibrancy behind the widget, with rounded corners.
        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 20
        effect.layer?.masksToBounds = true
        effect.addSubview(hosting)

        let isNew = panel?.isVisible != true
        let panel = self.panel ?? makePanel()
        panel.contentView = effect
        place(panel, size: size)
        if isNew {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                panel.animator().alphaValue = 1
            }
        } else {
            panel.orderFrontRegardless()
        }
        scheduleHide()
    }

    func hide() {
        cancelHide()
        current = []
        panel?.orderOut(nil)
    }

    func cancelHide() {
        hideTask?.cancel()
        hideTask = nil
    }

    func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(PopupController.visibleSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    private func makePanel() -> PopupPanel {
        let panel = PopupPanel.makeFloating()
        self.panel = panel
        return panel
    }

    /// Top-right corner of the screen with the menu bar, just under it.
    private func place(_ panel: NSPanel, size: NSSize) {
        guard let frame = (NSScreen.screens.first ?? NSScreen.main)?.visibleFrame else { return }
        let origin = NSPoint(x: frame.maxX - size.width - 12, y: frame.maxY - size.height - 10)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }
}

struct PopupView: View {
    let items: [QueueItem]
    @ObservedObject var store: QueueStore
    let onClose: @MainActor () -> Void
    let onHover: @MainActor (Bool) -> Void

    private var hasWaiting: Bool { items.contains { $0.group == .waiting } }
    private var accent: Color { hasWaiting ? .orange : .green }
    private var title: String {
        if hasWaiting { return "Precisa de você" }
        return items.count == 1 ? "Ficou pronto" : "Ficaram prontos"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(accent).frame(width: 9, height: 9)
                Text(title).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button { onClose() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("Fechar")
            }
            ForEach(items) { item in
                ItemRow(item: item, store: store, afterAction: { onClose() })
                if item.id != items.last?.id {
                    Divider().opacity(0.5)
                }
            }
            Text("Some sozinho em alguns segundos e continua na fila.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 360)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(accent.opacity(0.55), lineWidth: 1)
        )
        .onHover { hovering in onHover(hovering) }
    }
}
