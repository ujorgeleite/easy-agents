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

/// The widget that pops up by itself in the top-right corner when a session starts
/// waiting on you or finishes, or when usage crosses 80% or 95%. Hides after a few
/// seconds unless the mouse is over it or you are typing in it; the session stays
/// in the queue either way.
@MainActor
final class PopupController {
    static let visibleSeconds: Double = 12
    static let maxItems = 3

    private var panel: PopupPanel?
    private var hideTask: Task<Void, Never>?
    private var screenObserver: NSObjectProtocol?

    init() {
        // Follow the main display when it changes (System Settings, a monitor plugged in or out,
        // the lid closed), also while the pop-up is on screen.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self = self, let panel = self.panel, panel.isVisible else { return }
                self.place(panel, size: panel.frame.size)
            }
        }
    }
    private var current: [QueueItem] = []
    private var currentAlert: UsageAlert?
    private var editing = false

    func show(_ newItems: [QueueItem], usageAlert: UsageAlert?, store: QueueStore) {
        // Newest events first, keep what is still on screen, waiting before ready.
        let kept = current.filter { old in !newItems.contains { $0.id == old.id } }
        var merged = Array((newItems + kept).prefix(PopupController.maxItems))
        merged.sort { ($0.group == .waiting ? 0 : 1) < ($1.group == .waiting ? 0 : 1) }
        current = merged
        if let alert = usageAlert { currentAlert = alert }

        let root = PopupView(
            items: merged,
            usageAlert: currentAlert,
            store: store,
            settings: store.settings,
            onClose: { [weak self] in self?.hide() },
            onHover: { [weak self] hovering in
                if hovering { self?.cancelHide() } else { self?.scheduleHide() }
            },
            onEditing: { [weak self] editing in
                self?.editing = editing
                if editing { self?.cancelHide() } else { self?.scheduleHide() }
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
        currentAlert = nil
        editing = false
        panel?.orderOut(nil)
        // Let the view go, so Meu querido stops animating while nobody sees him.
        panel?.contentView = nil
    }

    func cancelHide() {
        hideTask?.cancel()
        hideTask = nil
    }

    func scheduleHide() {
        guard !editing else { return }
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
        guard let frame = MainDisplay.visibleFrame else { return }
        let origin = NSPoint(x: frame.maxX - size.width - 12, y: frame.maxY - size.height - 10)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }
}

struct PopupView: View {
    let items: [QueueItem]
    let usageAlert: UsageAlert?
    @ObservedObject var store: QueueStore
    @ObservedObject var settings: AppSettings
    let onClose: @MainActor () -> Void
    let onHover: @MainActor (Bool) -> Void
    let onEditing: @MainActor (Bool) -> Void

    private var t: L10n { settings.t }
    private var hasWaiting: Bool { items.contains { $0.group == .waiting } }

    private var accent: Color {
        if hasWaiting { return .orange }
        if items.isEmpty, let alert = usageAlert { return UsageBar.color(for: alert.window.usedPercentage) }
        return .green
    }

    private var title: String {
        if hasWaiting { return t("Needs you", "Precisa de você") }
        if items.isEmpty { return t("Plan usage", "Uso do plano") }
        return items.count == 1 ? t("Ready", "Ficou pronto") : t("Ready", "Ficaram prontos")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Mascot(mood: hasWaiting ? .alert : (items.isEmpty ? .calm : .happy))
                    .frame(width: 34, height: 34)
                    .padding(.vertical, -6)
                Text(title).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
                Spacer()
                Button { onClose() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help(t("Close", "Fechar"))
            }
            if let alert = usageAlert {
                UsageAlertRow(alert: alert, pace: alert.kind == .fiveHour ? store.pace : nil)
                if !items.isEmpty { Divider().opacity(0.5) }
            }
            ForEach(items) { item in
                ItemRow(item: item, store: store, afterAction: { onClose() }, onEditing: onEditing)
                if item.id != items.last?.id {
                    Divider().opacity(0.5)
                }
            }
            Text(items.isEmpty
                 ? t("Hides by itself in a few seconds.", "Some sozinho em alguns segundos.")
                 : t("Hides by itself in a few seconds and stays in the queue.",
                     "Some sozinho em alguns segundos e continua na fila."))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 360)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(accent.opacity(0.55), lineWidth: 1)
        )
        .environmentObject(settings)
        .onHover { hovering in onHover(hovering) }
    }
}

/// "5-hour limit at 82% · resets 14:40 (in 1 h 05)", plus the pace when it gets there first.
struct UsageAlertRow: View {
    let alert: UsageAlert
    let pace: UsagePace?
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        let t = settings.t
        let percent = Int(alert.window.usedPercentage.rounded())
        let name = alert.kind == .fiveHour ? t("5-hour limit", "Limite de 5 horas") : t("Weekly limit", "Limite semanal")
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "gauge.with.dots.needle.67percent")
                .font(.system(size: 18))
                .foregroundStyle(UsageBar.color(for: alert.window.usedPercentage))
            VStack(alignment: .leading, spacing: 2) {
                Text(t("\(name) at \(percent)%", "\(name) em \(percent)%"))
                    .font(.system(size: 13, weight: .semibold))
                if let reset = alert.window.resetDate {
                    let when = alert.kind == .fiveHour ? t.clock(reset) : t.dayAndTime(reset)
                    Text(t("Resets \(when) (\(t.inTime(reset)))", "Renova \(when) (\(t.inTime(reset)))"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let pace = pace, pace.beforeReset {
                    Text(t("At this pace it reaches 100% at \(t.clock(pace.reachesFull)).",
                           "Nesse ritmo chega a 100% às \(t.clock(pace.reachesFull))."))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }
}
