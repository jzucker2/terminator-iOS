import SwiftUI
import TerminatorKit
import VisionKit

/// Scans the QR code the server's Settings › Logins shows, and hands back its login. Codes that
/// aren't a terminator login are passed over, with a word on screen.
struct QRScannerView: View {
    @Environment(\.dismiss) private var dismiss
    let onScan: (PairingLink) -> Void
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Group {
                if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                    DataScanner { payload in
                        do {
                            onScan(try PairingLink(url: URL(string: payload) ?? URL(fileURLWithPath: "/")))
                            dismiss()
                        } catch {
                            problem = error.localizedDescription
                        }
                    }
                    .ignoresSafeArea()
                    .overlay(alignment: .bottom) {
                        Text(problem ?? "Point the camera at the QR code in the server's Settings › Logins.")
                            .font(.callout)
                            .padding()
                            .background(.regularMaterial, in: .rect(cornerRadius: 12))
                            .padding()
                    }
                } else {
                    ContentUnavailableView(
                        "Can't scan here", systemImage: "qrcode.viewfinder",
                        description: Text("The camera isn't available (or the app isn't allowed to use it). "
                            + "Type the code shown under the QR code instead.")
                    )
                }
            }
            .navigationTitle("Scan the QR code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

/// VisionKit's scanner, reading QR codes only.
private struct DataScanner: UIViewControllerRepresentable {
    let onPayload: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
            isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        try? scanner.startScanning()  // fails only when unavailable, which the view checks first
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPayload: onPayload) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onPayload: (String) -> Void

        init(onPayload: @escaping (String) -> Void) {
            self.onPayload = onPayload
        }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case let .barcode(code) in items {
                if let payload = code.payloadStringValue {
                    onPayload(payload)
                    return
                }
            }
        }
    }
}
