import SwiftUI

@main
struct EasyAgentsPhoneApp: App {
    @StateObject private var connection = MacConnection()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(connection)
                .preferredColorScheme(.dark)
                .tint(.blue)
                // The iPhone Camera opens easyagents://pair… links here: confirm before pairing.
                .onOpenURL { url in connection.offer(url) }
                .alert(L("Pair with this Mac?", "Parear com este Mac?"),
                       isPresented: Binding(get: { connection.pendingPairing != nil },
                                            set: { if !$0 { connection.pendingPairing = nil } })) {
                    Button(L("Pair", "Parear")) { connection.confirmPendingPairing() }
                    Button(L("Cancel", "Cancelar"), role: .cancel) { connection.pendingPairing = nil }
                } message: {
                    Text(connection.pendingPairing.map { "\($0.macName) · \($0.host)" } ?? "")
                }
                .onChange(of: phase) { _, newPhase in connection.setActive(newPhase == .active) }
                .onAppear { connection.setActive(true) }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var connection: MacConnection

    var body: some View {
        if connection.pairing == nil {
            PairView()
        } else {
            NavigationStack {
                QueueView()
                    .navigationDestination(for: String.self) { id in SessionView(sessionId: id) }
            }
        }
    }
}
