import SwiftUI
import VisionKit

/// First screen: scan the QR code shown in EasyAgents on the Mac, or paste its link.
struct PairView: View {
    @EnvironmentObject var connection: MacConnection
    @State private var scanning = false
    @State private var link = ""
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Mascot(mood: .calm)
                    .frame(width: 120, height: 120)
                    .padding(.top, 40)

                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Pair with your Mac", "Parear com o seu Mac"))
                        .font(.largeTitle.bold())
                    Text(L("On the Mac, open EasyAgents › gear › Pair iPhone… and scan the code.",
                           "No Mac, abra o EasyAgents › engrenagem › Parear iPhone… e leia o código."))
                        .foregroundStyle(.secondary)
                }

                if DataScannerViewController.isSupported {
                    Button {
                        scanning = true
                    } label: {
                        Label(L("Scan the QR code", "Ler o QR code"), systemImage: "qrcode.viewfinder")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Or paste the pairing link", "Ou cole o link de pareamento"))
                        .font(.subheadline.weight(.semibold))
                    TextField("easyagents://pair?…", text: $link)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(12)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    Button(L("Pair", "Parear")) {
                        failed = !(URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines))
                            .map { connection.pair(with: $0) } ?? false)
                    }
                    .disabled(link.isEmpty)
                    if failed {
                        Text(L("That is not a pairing link.", "Isso não é um link de pareamento."))
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }

                Text(L("The iPhone Camera also reads the code and opens this app.",
                       "A Câmera do iPhone também lê o código e abre este app."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
        }
        .sheet(isPresented: $scanning) {
            QRScanner { text in
                if let url = URL(string: text), connection.pair(with: url) {
                    scanning = false
                }
            }
            .ignoresSafeArea()
        }
    }
}

/// The live camera with QR detection (VisionKit).
struct QRScanner: UIViewControllerRepresentable {
    let onFound: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                qualityLevel: .balanced, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFound: onFound) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onFound: (String) -> Void
        init(onFound: @escaping (String) -> Void) { self.onFound = onFound }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            for item in items {
                if case .barcode(let code) = item, let text = code.payloadStringValue {
                    onFound(text)
                    return
                }
            }
        }
    }
}
