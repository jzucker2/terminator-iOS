import AVFoundation
import SwiftUI
import TerminatorKit
import VisionKit

/// What a scanned QR code holds: a login from the server's Settings › Logins, or an invite to
/// sign up from its Admin › Invites.
enum ScannedCode {
    case login(PairingLink)
    case invite(SignupLink)

    /// Either, or the login's error: a code that's neither is most likely a login gone wrong.
    init(_ payload: String) throws {
        let url = URL(string: payload) ?? URL(fileURLWithPath: "/")
        if url.host()?.lowercased() == "signup" {
            self = .invite(try SignupLink(url: url))
        } else {
            self = .login(try PairingLink(url: url))
        }
    }
}

/// Scans the QR code the server's Settings › Logins shows, or an invite's from its Admin, and
/// hands back what it holds. Codes that are neither are passed over, with a word on screen.
struct QRScannerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let onScan: (ScannedCode) -> Void
    @State private var problem: String?
    @State private var camera = CameraAccess.checking

    /// Where camera access stands. The scanner is available only once it's allowed, so the app
    /// asks first: on a fresh install it hasn't been decided.
    private enum CameraAccess {
        case checking, allowed, refused, unsupported
    }

    var body: some View {
        NavigationStack {
            Group {
                switch camera {
                case .checking:
                    ProgressView()
                case .refused:
                    ContentUnavailableView {
                        Label("Camera not allowed", systemImage: "camera")
                    } description: {
                        Text("Allow the camera for Terminator in Settings to scan the code, or type the code "
                            + "shown under the QR code instead.")
                    } actions: {
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    }
                case .unsupported:
                    ContentUnavailableView(
                        "Can't scan here", systemImage: "qrcode.viewfinder",
                        description: Text("This device can't scan codes. Type the code shown under the QR code instead.")
                    )
                case .allowed:
                    DataScanner(
                        onPayload: { payload in
                            do {
                                onScan(try ScannedCode(payload))
                                dismiss()
                            } catch {
                                problem = error.localizedDescription
                            }
                        },
                        onFailure: { problem = $0 }
                    )
                    .ignoresSafeArea()
                    .overlay(alignment: .bottom) {
                        Text(problem ?? "Point the camera at the QR code in the server's Settings › Logins, or an invite's.")
                            .font(.callout)
                            .padding()
                            .background(.regularMaterial, in: .rect(cornerRadius: 12))
                            .padding()
                    }
                }
            }
            .task { camera = await Self.checkCamera() }
            .navigationTitle("Scan the QR code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

extension QRScannerView {
    /// Asks for the camera if it hasn't been decided (iOS shows its prompt, with the app's
    /// NSCameraUsageDescription), then says whether the scanner can run.
    private static func checkCamera() async -> CameraAccess {
        guard DataScannerViewController.isSupported else { return .unsupported }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else { return .refused }
        default:  // denied, or restricted (Screen Time, a profile)
            return .refused
        }
        return DataScannerViewController.isAvailable ? .allowed : .unsupported
    }
}

/// VisionKit's scanner, reading QR codes only.
private struct DataScanner: UIViewControllerRepresentable {
    let onPayload: (String) -> Void
    let onFailure: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerHost {
        ScannerHost(onPayload: onPayload, onFailure: onFailure)
    }

    func updateUIViewController(_ host: ScannerHost, context: Context) {}
}

/// Holds VisionKit's scanner and starts it once it's on screen: started before then (while the
/// sheet is still being presented) it can fail. Stops it when it goes.
private final class ScannerHost: UIViewController, DataScannerViewControllerDelegate {
    private let scanner = DataScannerViewController(
        recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
        isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true
    )
    private let onPayload: (String) -> Void
    private let onFailure: (String) -> Void

    init(onPayload: @escaping (String) -> Void, onFailure: @escaping (String) -> Void) {
        self.onPayload = onPayload
        self.onFailure = onFailure
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Made in code only") }

    override func viewDidLoad() {
        super.viewDidLoad()
        scanner.delegate = self
        addChild(scanner)
        scanner.view.frame = view.bounds
        scanner.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(scanner.view)
        scanner.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !scanner.isScanning else { return }
        do {
            try scanner.startScanning()
        } catch {
            onFailure("The camera couldn't start scanning. Close this and try again, or type the code instead.")
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        scanner.stopScanning()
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
