import AVFoundation
import AppKit
import Observation
import ServiceManagement

@MainActor
@Observable
final class AppModel {
    enum Status: Equatable {
        case off
        case starting
        case watching
        case noFace
        case turnedAway
        case cameraDenied
        case failed(String)
    }

    enum CalibrationState: Equatable {
        case idle
        case running(progress: Double)
        case failed
    }

    /// How long to wait for a clear view of the face before giving up.
    private static let calibrationTimeout = Duration.seconds(12)
    private static let soundSpacing: TimeInterval = 5
    private static let retryDelay = Duration.seconds(5)

    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            defaults.encode(settings, forKey: "settings")
            if settings.isMonitoring != oldValue.isMonitoring || settings.cameraID != oldValue.cameraID {
                restart()
            }
        }
    }
    private(set) var status = Status.off
    /// Shown by the meters. Only updated while the menu is open, because SwiftUI
    /// keeps rendering the menu's contents after it closes.
    private(set) var levels = ExpressionValues.zero
    private(set) var active: Set<Expression> = []
    private(set) var calibration = CalibrationState.idle
    private(set) var today: DailyCount
    private(set) var cameras: [AVCaptureDevice] = []
    private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled

    @ObservationIgnored private var isMenuVisible = false
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let overlay = WarningOverlay()
    @ObservationIgnored private var detector = ExpressionDetector()
    @ObservationIgnored private var calibrator: Calibrator?
    @ObservationIgnored private var calibrationTimer: Task<Void, Never>?
    @ObservationIgnored private var retryTimer: Task<Void, Never>?
    @ObservationIgnored private var lastSoundTime = -TimeInterval.infinity
    /// Reasons nobody is at the Mac. The camera stays off while there are any.
    @ObservationIgnored private var absences: Set<Absence> = []
    /// Keeps App Nap from throttling analysis while the app has no windows.
    @ObservationIgnored private var activity: (any NSObjectProtocol)?
    @ObservationIgnored private lazy var monitor = CameraMonitor { [weak self] in self?.handle($0) }

    private enum Absence { case locked, displayAsleep, switchedUser }

    init() {
        settings = defaults.decode(AppSettings.self, forKey: "settings") ?? AppSettings()
        today = defaults.decode(DailyCount.self, forKey: "today") ?? DailyCount()
    }

    func launch() {
        observeSystem()
        cameras = CameraMonitor.availableCameras()
        restart()
    }

    // MARK: Monitoring

    private func restart() {
        retryTimer?.cancel()
        clearWarnings()
        guard settings.isMonitoring, absences.isEmpty else {
            monitor.stop()
            endCalibration(.idle)
            status = .off
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
            return
        }

        status = .starting
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                status = .cameraDenied
                return
            }
            // Monitoring may have been turned off while the permission prompt was up.
            guard settings.isMonitoring, absences.isEmpty else { return }
            activity = activity ?? ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Watching facial expressions")
            monitor.start(cameraID: settings.cameraID)
        }
    }

    private func handle(_ event: CameraMonitor.Event) {
        // Events already queued when monitoring stopped.
        guard settings.isMonitoring, absences.isEmpty else { return }

        switch event {
        case .failed(let message):
            clearWarnings()
            endCalibration(.idle)
            status = .failed(message)
            retryTimer?.cancel()
            retryTimer = Task {
                try? await Task.sleep(for: Self.retryDelay)
                if !Task.isCancelled { restart() }
            }
        case .sample(let reading):
            // Late frames must not hide a failure; the retry will clear it.
            if case .failed = status { return }
            handle(reading)
        }
    }

    private func handle(_ reading: FaceReading?) {
        guard let reading else {
            status = .noFace
            clearWarnings()
            return
        }

        if calibrator != nil {
            status = .watching
            calibrate(with: reading)
            return
        }

        let baseline = settings.baseline ?? .uncalibrated
        guard baseline.isFacingCamera(reading) else {
            status = .turnedAway
            clearWarnings()
            return
        }

        status = .watching
        let levels = baseline.levels(for: reading)
        if isMenuVisible { self.levels = levels }
        let started = detector.update(
            levels: levels, at: ProcessInfo.processInfo.systemUptime, settings: settings.detection)
        if active != detector.active {
            active = detector.active
            overlay.show(Expression.allCases.filter(active.contains))
        }
        if !started.isEmpty { record(started) }
    }

    private func record(_ expressions: Set<Expression>) {
        today.rollOver()
        for expression in expressions { today.counts[expression, default: 0] += 1 }
        defaults.encode(today, forKey: "today")

        let now = ProcessInfo.processInfo.systemUptime
        if settings.playsSound, now - lastSoundTime >= Self.soundSpacing {
            lastSoundTime = now
            NSSound(named: "Tink")?.play()
        }
    }

    private func clearWarnings() {
        detector.reset()
        levels = .zero
        active = []
        overlay.show([])
    }

    // MARK: Calibration

    var canCalibrate: Bool {
        switch status {
        case .watching, .noFace, .turnedAway: true
        case .off, .starting, .cameraDenied, .failed: false
        }
    }

    func startCalibration() {
        clearWarnings()
        calibrator = Calibrator()
        calibration = .running(progress: 0)
        calibrationTimer?.cancel()
        calibrationTimer = Task {
            try? await Task.sleep(for: Self.calibrationTimeout)
            if !Task.isCancelled { endCalibration(.failed) }
        }
    }

    private func calibrate(with reading: FaceReading) {
        guard let baseline = calibrator?.add(reading) else {
            calibration = .running(progress: calibrator?.progress ?? 0)
            return
        }
        settings.baseline = baseline
        endCalibration(.idle)
    }

    private func endCalibration(_ state: CalibrationState) {
        calibrationTimer?.cancel()
        calibrator = nil
        calibration = state
    }

    // MARK: System

    /// Refreshes state that can change while the menu is closed.
    func menuOpened() {
        today.rollOver()
        launchAtLogin = SMAppService.mainApp.status == .enabled
        if status == .cameraDenied, AVCaptureDevice.authorizationStatus(for: .video) == .authorized { restart() }
    }

    func menuVisibilityChanged(_ isVisible: Bool) {
        isMenuVisible = isVisible
        if !isVisible { levels = .zero }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSAlert(error: error).runModal()
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func setAbsence(_ absence: Absence, _ isAbsent: Bool) {
        let changed = isAbsent ? absences.insert(absence).inserted : absences.remove(absence) != nil
        if changed { restart() }
    }

    private func observeSystem() {
        func observe(
            _ center: NotificationCenter, _ name: Notification.Name,
            _ action: @escaping @MainActor @Sendable (AppModel) -> Void
        ) {
            // The model lives as long as the app, so these are never removed.
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if let self { action(self) }
                }
            }
        }

        let distributed = DistributedNotificationCenter.default()
        observe(distributed, .init("com.apple.screenIsLocked")) { $0.setAbsence(.locked, true) }
        observe(distributed, .init("com.apple.screenIsUnlocked")) { $0.setAbsence(.locked, false) }

        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.setAbsence(.displayAsleep, true) }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.setAbsence(.displayAsleep, false) }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.setAbsence(.switchedUser, true) }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.setAbsence(.switchedUser, false) }

        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            observe(.default, name) { model in
                model.cameras = CameraMonitor.availableCameras()
                model.restart()
            }
        }
    }
}
