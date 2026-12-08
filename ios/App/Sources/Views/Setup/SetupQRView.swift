// The QR code route (the iPhone's; Android copies the key off an Android phone instead): the camera reads a QR code,
// and its text goes into the identity step exactly as typed or pasted text does (SetupFlow.qrText, then
// OwnerIdentityParser). The camera is asked for only from the rider's tap on Allow camera; refused, the page says how
// to turn it on and offers typing the key. The Simulator has no camera: SetupQRFeed is the seam that hands the page a
// scanned text (tests, and DEBUG's -voltQRText).

import AVFoundation
import SwiftUI
import VoltKit

/// What the QR page shows for the camera's permission.
enum SetupCameraState: Equatable {
    case ask, denied, noCamera, scanning

    static func current() -> SetupCameraState {
        #if DEBUG
        if let forced = UserDefaults.standard.string(forKey: "voltCamera") {
            switch forced {
            case "denied": return .denied
            case "none": return .noCamera
            case "scanning": return .scanning
            default: return .ask
            }
        }
        #endif
        guard AVCaptureDevice.default(for: .video) != nil else { return .noCamera }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .scanning
        case .notDetermined: return .ask
        default: return .denied
        }
    }
}

/// The scanner's text, from the camera or the seam: a key goes to the identity step (true); anything else is refused.
enum SetupQRFeed {
    @discardableResult
    static func scanned(_ text: String, session: SetupSession) -> Bool {
        guard let accepted = SetupFlow.qrText(text) else { session.error = SetupText.qrNotKey; return false }
        session.error = nil
        session.useTyped()
        session.identityText = accepted
        return true
    }
}

struct SetupQRView: View {
    @EnvironmentObject private var router: Router
    @ObservedObject private var session = SetupSession.shared
    @State private var camera = SetupCameraState.current()
    @Environment(\.openURL) private var openURL

    var body: some View {
        SetupPage(page: .qr, title: SetupText.qrTitle, subtitle: SetupText.qrBody) {
            Group {
            switch camera {
            case .scanning:
                SetupQRCamera { text in found(text) }
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous)
                        .strokeBorder(VoltPalette.accent, lineWidth: 2))
                    .modifier(SetupFitsVisibleHeight())
                    .accessibilityLabel(SetupText.qrBody)
            case .ask:
                SetupQRNote(symbol: "camera", text: SetupText.qrAsk)
            case .denied:
                SetupQRNote(symbol: "exclamationmark.triangle", text: SetupText.qrDenied)
            case .noCamera:
                SetupQRNote(symbol: "exclamationmark.triangle", text: SetupText.qrNoCamera)
            }
            }
            .padding(.top, 18)
            if let error = session.error {
                Text(error).font(VoltType.body.weight(.semibold).font).foregroundStyle(VoltPalette.accentText).padding(.top, 10)
            }
            Button(SetupText.enterInstead) { router.path.append(.setup(.identity)) }
                .font(VoltType.body.weight(.semibold).font)
                .foregroundStyle(VoltPalette.accentText)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.top, 10)
        } bottom: {
            switch camera {
            case .ask:
                Button(SetupText.qrAllow, action: ask).buttonStyle(SetupPrimaryButtonStyle())
            case .denied:
                Button(SetupText.openAppSettings) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(SetupPrimaryButtonStyle())
            case .noCamera, .scanning:
                EmptyView()
            }
        }
        .onAppear {
            session.error = nil
            #if DEBUG
            if let text = UserDefaults.standard.string(forKey: "voltQRText") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { found(text) }
            }
            #endif
        }
    }

    /// Asked only here, from the rider's tap.
    private func ask() {
        AVCaptureDevice.requestAccess(for: .video) { _ in
            DispatchQueue.main.async { camera = SetupCameraState.current() }
        }
    }

    private func found(_ text: String) {
        guard router.path.last == .setup(.qr), SetupQRFeed.scanned(text, session: session) else { return }
        router.path.append(.setup(.identity))
    }
}

/// The camera's square no taller than the setup page's visible height, so it's seen whole once scrolled to (a sideways
/// SE shows about 246 pt), centred in the column; the column's width otherwise (#948 r1 F03). Read inside the page,
/// where SetupPage gives the height.
struct SetupFitsVisibleHeight: ViewModifier {
    @Environment(\.setupVisibleHeight) private var visibleHeight

    /// nil until measured, or while too small to mean anything, so a measuring pass never shrinks the square to nothing.
    private var cap: CGFloat? { visibleHeight > 120 ? visibleHeight : nil }

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: cap)
            .frame(maxWidth: .infinity)
    }
}

struct SetupQRNote: View {
    let symbol: String
    let text: String

    var body: some View {
        VoltCard {
            HStack(alignment: .top, spacing: VoltMetrics.rowIconGap) {
                VoltIconSquare(symbol: symbol)
                Text(text)
                    .font(VoltType.body.font)
                    .foregroundStyle(VoltPalette.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// The camera's preview, reading QR codes (AVCaptureMetadataOutput). Each code's text goes to `found` once.
struct SetupQRCamera: UIViewRepresentable {
    let found: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.preview.session = context.coordinator.session
        view.preview.videoGravity = .resizeAspectFill
        context.coordinator.preview = view.preview
        context.coordinator.start()
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    static func dismantleUIView(_ uiView: PreviewView, coordinator: Coordinator) { coordinator.stop() }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let session = AVCaptureSession()
        private let found: (String) -> Void
        private var last: String?
        private let queue = DispatchQueue(label: "com.jjricks.volt.qr")
        /// The preview's layer, turned with the interface (#948 r1 F04).
        weak var preview: AVCaptureVideoPreviewLayer?
        private var rotation: AVCaptureDevice.RotationCoordinator?
        private var rotationWatch: NSKeyValueObservation?

        init(found: @escaping (String) -> Void) { self.found = found }

        func start() {
            queue.async { [session] in
                guard session.inputs.isEmpty, let device = AVCaptureDevice.default(for: .video),
                      let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return }
                session.addInput(input)
                DispatchQueue.main.async { self.follow(device) }
                let output = AVCaptureMetadataOutput()
                guard session.canAddOutput(output) else { return }
                session.addOutput(output)
                output.setMetadataObjectsDelegate(self, queue: .main)
                output.metadataObjectTypes = output.availableMetadataObjectTypes.contains(.qr) ? [.qr] : []
                session.startRunning()
            }
        }

        /// The preview follows the interface as Volt turns (both sideways directions included, so a half turn doesn't
        /// leave the picture upside down): iOS's rotation coordinator gives the preview's angle for the camera and the
        /// layer's window, and says when it changes. The scanner reads codes at any angle, so only the picture turns.
        private func follow(_ device: AVCaptureDevice) {
            guard rotation == nil, let preview else { return }
            let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: preview)
            rotation = coordinator
            turn(to: coordinator.videoRotationAngleForHorizonLevelPreview)
            rotationWatch = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak self] _, change in
                guard let angle = change.newValue else { return }
                DispatchQueue.main.async { self?.turn(to: angle) }
            }
        }

        private func turn(to angle: CGFloat) {
            guard let connection = preview?.connection, connection.isVideoRotationAngleSupported(angle) else { return }
            connection.videoRotationAngle = angle
        }

        func stop() { queue.async { [session] in session.stopRunning() } }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            // The text is never logged: it may be an owner key.
            guard let code = objects.compactMap({ $0 as? AVMetadataMachineReadableCodeObject }).first,
                  let text = code.stringValue, text != last else { return }
            last = text
            found(text)
        }
    }
}
