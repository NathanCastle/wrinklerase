@preconcurrency import AVFoundation

/// Runs the webcam and analyzes a few frames per second. Frames are analyzed in
/// memory on `queue` and then discarded.
///
/// `@unchecked Sendable`: all mutable state is confined to `queue`.
final class CameraMonitor: NSObject, @unchecked Sendable {
    enum Event: Sendable {
        /// An analyzed frame, or `nil` if it had no face in it.
        case sample(FaceReading?)
        case failed(String)
    }

    private static let samplesPerSecond: Int32 = 3

    private let queue = DispatchQueue(label: "camera-monitor", qos: .utility)
    private let onEvent: @MainActor @Sendable (Event) -> Void
    private var session: AVCaptureSession?
    private var analyzer: FaceAnalyzer?
    private var errorObserver: (any NSObjectProtocol)?
    private var lastSampleTime = -Double.infinity

    init(onEvent: @escaping @MainActor @Sendable (Event) -> Void) {
        self.onEvent = onEvent
    }

    static func availableCameras() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video, position: .unspecified
        ).devices
    }

    /// Starts watching, replacing any session already running.
    /// - Parameter cameraID: Falls back to the system default camera if `nil` or unplugged.
    func start(cameraID: String?) {
        queue.async { [self] in
            tearDown()
            do {
                try setUp(cameraID: cameraID)
            } catch {
                tearDown()
                send(.failed(error.localizedDescription))
            }
        }
    }

    func stop() {
        queue.async { [self] in tearDown() }
    }

    private func setUp(cameraID: String?) throws {
        guard let camera = cameraID.flatMap(AVCaptureDevice.init(uniqueID:)) ?? .default(for: .video) else {
            send(.failed("No camera found"))
            return
        }
        if analyzer == nil { analyzer = try FaceAnalyzer() }

        let session = AVCaptureSession()
        let input = try AVCaptureDeviceInput(device: camera)
        let output = AVCaptureVideoDataOutput()
        guard session.canAddInput(input), session.canAddOutput(output) else {
            send(.failed("\(camera.localizedName) can’t be used"))
            return
        }
        session.beginConfiguration()
        session.addInput(input)
        session.addOutput(output)
        // Don't set a session preset or an output size. Either makes macOS change the
        // camera's format for every app, dropping a video call in progress to VGA.
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        // Limits only this app's feed. Lowering the camera's own frame rate could
        // affect other apps using it, such as a video call.
        if let connection = output.connection(with: .video), connection.isVideoMinFrameDurationSupported {
            connection.videoMinFrameDuration = CMTime(value: 1, timescale: Self.samplesPerSecond)
        }
        session.commitConfiguration()

        errorObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil
        ) { [weak self] notification in
            let error = notification.userInfo?[AVCaptureSessionErrorKey] as? any Error
            self?.send(.failed(error?.localizedDescription ?? "The camera stopped unexpectedly"))
        }

        lastSampleTime = -.infinity
        self.session = session
        session.startRunning()
    }

    private func tearDown() {
        if let errorObserver { NotificationCenter.default.removeObserver(errorObserver) }
        errorObserver = nil
        session?.stopRunning()
        session = nil
    }

    private func send(_ event: Event) {
        // The main queue, unlike unstructured tasks, guarantees delivery in order.
        DispatchQueue.main.async { [onEvent] in
            MainActor.assumeIsolated { onEvent(event) }
        }
    }
}

extension CameraMonitor: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        // For cameras that ignore the frame rate limit. The slack keeps slightly
        // early frames from cameras that honor it.
        let now = ProcessInfo.processInfo.systemUptime
        guard session != nil, now - lastSampleTime >= 0.9 / Double(Self.samplesPerSecond),
            let analyzer, let frame = sampleBuffer.imageBuffer
        else { return }
        lastSampleTime = now

        do {
            send(.sample(try analyzer.analyze(frame)))
        } catch {
            send(.failed(error.localizedDescription))
        }
    }
}
