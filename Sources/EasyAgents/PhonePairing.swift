import AppKit
import SwiftUI

/// "Pair iPhone…" in the gear menu: a small window with the QR code and the connection status.
@MainActor
enum PhonePairingWindow {
    static var bridge: PhoneBridge?
    private static var window: NSWindow?

    static func show(settings: AppSettings) {
        guard let bridge = bridge else { return }
        if window == nil {
            let view = PhonePairingView(bridge: bridge).environmentObject(settings)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = settings.t("Pair iPhone", "Parear iPhone")
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct PhonePairingView: View {
    @ObservedObject var bridge: PhoneBridge
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        let t = settings.t
        HStack(alignment: .top, spacing: 22) {
            VStack(spacing: 8) {
                Group {
                    if bridge.running, let image = bridge.qrImage {
                        Image(nsImage: image)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 200, height: 200)
                    } else {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.secondary.opacity(0.12))
                            .frame(width: 200, height: 200)
                            .overlay(Text(bridge.running ? t("No network address", "Sem endereço na rede")
                                                         : t("Turned off", "Desligado"))
                                .foregroundStyle(.secondary))
                    }
                }
                .padding(10)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                Button(t("New key", "Gerar nova chave")) { bridge.newKey() }
                    .controlSize(.small)
                    .help(t("The phone paired with the current key has to scan again",
                            "O celular pareado com a chave atual precisa ler de novo"))
            }

            VStack(alignment: .leading, spacing: 12) {
                Toggle(t("Let the iPhone connect", "Permitir que o iPhone se conecte"),
                       isOn: Binding(get: { settings.phoneEnabled }, set: { bridge.setEnabled($0) }))
                    .toggleStyle(.switch)

                VStack(alignment: .leading, spacing: 6) {
                    Text(t("1. Open EasyAgents on the iPhone.", "1. Abra o EasyAgents no iPhone."))
                    Text(t("2. Scan this code (or use the iPhone Camera).", "2. Leia este código (ou use a Câmera do iPhone)."))
                    Text(t("3. Allow local network access when asked.", "3. Permita o acesso à rede local quando pedir."))
                }
                .font(.callout)

                Divider()

                status

                if !settings.approveFromWidget {
                    Text(t("To allow or deny permissions from the phone, turn on \"Allow or deny permissions from the widget\".",
                           "Para permitir ou negar pelo celular, ligue \"Permitir ou negar permissões pelo widget\"."))
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(t("Local network only. The key in the code is the only access: pair on a network you trust.",
                       "Só na rede local. A chave do código é o único acesso: pareie numa rede de confiança."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 300)
        }
        .padding(22)
    }

    @ViewBuilder
    private var status: some View {
        let t = settings.t
        TimelineView(.periodic(from: .now, by: 2)) { context in
            HStack(spacing: 6) {
                let connected = bridge.lastSeen.map { context.date.timeIntervalSince($0) < 15 } ?? false
                Circle().fill(connected ? Color.green : (bridge.running ? Color.orange : Color.secondary))
                    .frame(width: 8, height: 8)
                if let error = bridge.error {
                    Text(error).foregroundStyle(.orange)
                } else if connected {
                    Text(t("Connected: \(bridge.deviceName ?? "iPhone")", "Conectado: \(bridge.deviceName ?? "iPhone")"))
                } else if let seen = bridge.lastSeen {
                    Text(t("\(bridge.deviceName ?? "iPhone") seen \(t.ago(seen, now: context.date))",
                           "\(bridge.deviceName ?? "iPhone") visto \(t.ago(seen, now: context.date))"))
                } else if bridge.running {
                    Text(t("Waiting for the iPhone…", "Aguardando o iPhone…"))
                } else {
                    Text(t("Off", "Desligado"))
                }
            }
            .font(.callout)
        }
    }
}
