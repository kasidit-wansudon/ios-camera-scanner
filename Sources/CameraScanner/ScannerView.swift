#if os(iOS)
import AVFoundation
import SwiftUI

/// The live preview with the outline of the paper. Built for portrait; it scans while it is on screen.
public struct ScannerView: View {
    private let scanner: LiveScanner
    private let onEvent: @MainActor (ScanEvent) -> Void
    @State private var camera = CameraFeed()
    @State private var outline: Quad?
    @State private var problem: ScanError?
    @Environment(\.openURL) private var openURL

    public init(_ scanner: LiveScanner, onEvent: @escaping @MainActor (ScanEvent) -> Void) {
        (self.scanner, self.onEvent) = (scanner, onEvent)
    }

    public var body: some View {
        ZStack {
            Preview(session: camera.session)
                .accessibilityLabel("Camera")
            GeometryReader { view in
                if let points = outline?.points(for: CameraFeed.uprightShape, filling: view.size) {
                    Path { $0.addLines(points); $0.closeSubpath() }
                        .stroke(.yellow, style: StrokeStyle(lineWidth: 3, lineJoin: .round))
                }
            }
            .accessibilityHidden(true)
            if let problem {
                VStack(spacing: 12) {
                    if problem == .cameraNotAllowed {
                        Text("This app may not use the camera. You can allow it in Settings.").multilineTextAlignment(.center)
                        Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                    } else {
                        Text("The camera stopped working.")
                    }
                }
                .padding()
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .padding()
            }
        }
        .ignoresSafeArea()
        .task {
            problem = nil
            do {
                for try await event in scanner.events(from: try await camera.frames()) {
                    if case .outline(let found) = event { outline = found }
                    onEvent(event)
                }
            } catch is CancellationError {
            } catch {
                problem = error as? ScanError ?? .cameraUnavailable
            }
        }
    }

    private struct Preview: UIViewRepresentable {
        let session: AVCaptureSession

        final class Layer: UIView {
            override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
            var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
            override func layoutSubviews() {
                super.layoutSubviews()
                preview.connection?.turnUpright()
            }
        }

        func makeUIView(context: Context) -> Layer {
            let view = Layer()
            view.preview.videoGravity = .resizeAspectFill
            view.preview.session = session
            return view
        }

        func updateUIView(_ view: Layer, context: Context) {}
    }
}
#endif
