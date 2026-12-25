import AVFoundation
import CoreImage

/// Something that delivers frames: the camera, or prepared pictures in a preview or a test.
public protocol FrameSource: Sendable {
    /// Starts delivering. A reader that is busy gets the newest frame afterwards, not the ones in between.
    func frames() async throws -> AsyncStream<Frame>
}

/// The back camera of the device.
///
/// The app needs `NSCameraUsageDescription` in its Info.plist; without it iOS ends the app at the first use.
public final class CameraFeed: NSObject, FrameSource, @unchecked Sendable {   // everything below is touched on `queue`
    /// Both presets used below deliver 16:9, turned upright.
    static let uprightShape = CGSize(width: 9, height: 16)

    public let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "CameraScanner.camera")
    private let output = AVCaptureVideoDataOutput()
    private var reader: (id: UUID, stream: AsyncStream<Frame>.Continuation)?

    public override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(resume), name: AVCaptureSession.interruptionEndedNotification, object: session)
        center.addObserver(self, selector: #selector(resume), name: AVCaptureSession.runtimeErrorNotification, object: session)
    }

    public func frames() async throws -> AsyncStream<Frame> {
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw ScanError.cameraNotAllowed }
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try self.start() }) }
        }
    }

    private func start() throws -> AsyncStream<Frame> {
        if session.inputs.isEmpty { try configure() }
        reader?.stream.finish()   // the camera has one reader; a new one replaces the old
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: Frame.self, bufferingPolicy: .bufferingNewest(1))
        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            queue.async { self.stop(id) }
        }
        reader = (id, continuation)
        session.startRunning()
        return stream
    }

    private func stop(_ id: UUID) {
        guard reader?.id == id else { return }
        reader = nil
        session.stopRunning()
    }

    /// The system stops the camera during a call or next to another app, and after its own errors.
    @objc private func resume() {
        queue.async { if self.reader != nil, !self.session.isRunning { self.session.startRunning() } }
    }

    private func configure() throws {
        #if os(iOS)
        let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        #else
        let camera = AVCaptureDevice.default(for: .video)
        #endif
        guard let camera, let input = try? AVCaptureDeviceInput(device: camera) else { throw ScanError.cameraUnavailable }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input), session.canAddOutput(output) else { throw ScanError.cameraUnavailable }
        session.addInput(input)
        session.addOutput(output)
        // The page is cut from the very frame it was found in, so the frames have to be large enough to read.
        session.sessionPreset = session.canSetSessionPreset(.hd4K3840x2160) ? .hd4K3840x2160 : .high
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        #if os(iOS)
        output.connection(with: .video)?.turnUpright()
        if (try? camera.lockForConfiguration()) != nil {
            if camera.isFocusModeSupported(.continuousAutoFocus) { camera.focusMode = .continuousAutoFocus }
            if camera.isAutoFocusRangeRestrictionSupported { camera.autoFocusRangeRestriction = .near }
            camera.unlockForConfiguration()
        }
        #endif
    }
}

extension CameraFeed: AVCaptureVideoDataOutputSampleBufferDelegate {
    public func captureOutput(_: AVCaptureOutput, didOutput sample: CMSampleBuffer, from _: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
        reader?.stream.yield(Frame(CIImage(cvPixelBuffer: pixels), time: sample.presentationTimeStamp.seconds))
    }
}

#if os(iOS)
extension AVCaptureConnection {
    /// The sensor lies on its side. Preview and frames are both turned for a phone held upright.
    func turnUpright() {
        if #available(iOS 17, *) {
            if isVideoRotationAngleSupported(90) { videoRotationAngle = 90 }
        } else if isVideoOrientationSupported {
            videoOrientation = .portrait
        }
    }
}
#endif
