import SwiftUI

struct MenuView: View {
    private static let privacyPolicy = URL(string: "https://nathancastle.github.io/wrinklerase/privacy.html")!

    @Bindable var model: AppModel
    #if SPARKLE
    let updater: Updater
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            Divider()
            ForEach(Expression.allCases) { expression in
                ExpressionRow(model: model, expression: expression)
            }
            Divider()
            calibration
            Divider()
            options
            Divider()
            HStack {
                Link("Privacy Policy", destination: Self.privacyPolicy)
                    .font(.caption)
                Spacer()
                #if SPARKLE
                Button(updater.availableVersion.map { "Update to \($0)…" } ?? "Check for Updates…") {
                    updater.checkForUpdates()
                }
                #endif
                Button("Quit") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
        }
        .padding(16)
        .frame(width: 320)
        .background(WindowVisibilityReader { model.menuVisibilityChanged($0) })
        .onAppear {
            model.menuOpened()
            #if SPARKLE
            updater.refresh()
            #endif
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Wrinklerase").font(.headline)
                    Text(statusText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle("Watch my face", isOn: $model.settings.isMonitoring)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            if model.status == .cameraDenied {
                Button("Open Camera Settings…") {
                    let url = "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"
                    NSWorkspace.shared.open(URL(string: url)!)
                }
            }
        }
    }

    private var statusText: String {
        switch model.status {
        case .off: "Paused. The camera is off."
        case .starting: "Starting the camera…"
        case .watching: "Watching your face"
        case .noFace: "No face in view"
        case .turnedAway: "Waiting for you to face the camera"
        case .cameraDenied: "Camera access is turned off"
        case .failed(let message): message
        }
    }

    @ViewBuilder private var calibration: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch model.calibration {
            case .running(let progress):
                Text("Relax your face and look at the middle of your screen.")
                ProgressView(value: progress)
            case .idle, .failed:
                Button(model.settings.baseline == nil ? "Calibrate to My Face" : "Recalibrate") {
                    model.startCalibration()
                }
                .disabled(!model.canCalibrate)
                if model.calibration == .failed {
                    Text("Couldn’t see your face clearly enough. Try again facing the camera.")
                        .font(.caption)
                        .foregroundStyle(.red)
                } else if model.settings.baseline == nil {
                    Text("Takes about four seconds, so warnings are measured against your own resting face.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Warn after")
                Slider(value: $model.settings.detection.holdSeconds, in: 0.3...3)
                Text("\(model.settings.detection.holdSeconds, format: .number.precision(.fractionLength(1))) s")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Picker("Camera", selection: $model.settings.cameraID) {
                Text("System Default").tag(String?.none)
                ForEach(model.cameras, id: \.uniqueID) { camera in
                    Text(camera.localizedName).tag(Optional(camera.uniqueID))
                }
                if let id = model.settings.cameraID, !model.cameras.contains(where: { $0.uniqueID == id }) {
                    Text("Disconnected Camera").tag(Optional(id))
                }
            }
            Toggle("Play a sound with warnings", isOn: $model.settings.playsSound)
            Toggle(
                "Open at login",
                isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
            #if SPARKLE
            Toggle(
                "Check for updates automatically",
                isOn: Binding(get: { updater.checksAutomatically }, set: { updater.setChecksAutomatically($0) }))
            #endif
        }
    }
}

/// Reports when the window containing it is shown or hidden. A menu bar extra keeps
/// its window and views when it closes, so the window itself is the reliable source.
private struct WindowVisibilityReader: NSViewRepresentable {
    let onChange: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> ReaderView { ReaderView(onChange: onChange) }
    func updateNSView(_ view: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        private let onChange: @MainActor (Bool) -> Void
        private var isShown = false

        init(onChange: @escaping @MainActor (Bool) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
            if let newWindow {
                center.addObserver(
                    self, selector: #selector(update),
                    name: NSWindow.didChangeOcclusionStateNotification, object: newWindow)
            }
        }

        override func viewDidMoveToWindow() { update() }

        @objc private func update() {
            let isShown = window?.occlusionState.contains(.visible) ?? false
            guard isShown != self.isShown else { return }
            self.isShown = isShown
            // Not during a SwiftUI update, which this can be called from.
            DispatchQueue.main.async { [onChange] in onChange(isShown) }
        }
    }
}

private struct ExpressionRow: View {
    @Bindable var model: AppModel
    let expression: Expression

    private var isEnabled: Bool { model.settings.detection.enabled.contains(expression) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(expression.title)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle(expression.title, isOn: enabledBinding)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }
            if isEnabled {
                LevelMeter(
                    level: model.levels[expression],
                    threshold: model.settings.detection.threshold(for: expression),
                    isActive: model.active.contains(expression)
                )
                HStack {
                    Text("Sensitivity").font(.caption).foregroundStyle(.secondary)
                    Slider(value: $model.settings.detection.sensitivity[expression], in: 0...1)
                        .controlSize(.small)
                        .accessibilityLabel("\(expression.title) sensitivity")
                }
            }
        }
    }

    private var subtitle: String {
        guard isEnabled else { return expression.cause }
        return "\(expression.cause) · \(model.today.counts[expression, default: 0]) today"
    }

    private var enabledBinding: Binding<Bool> {
        Binding {
            isEnabled
        } set: { enabled in
            if enabled {
                model.settings.detection.enabled.insert(expression)
            } else {
                model.settings.detection.enabled.remove(expression)
            }
        }
    }
}

/// Shows the live expression level against the point where it triggers a warning.
private struct LevelMeter: View {
    let level: Double
    let threshold: Double
    let isActive: Bool

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(isActive ? Color.red : Color.green)
                    .frame(width: geometry.size.width * level)
                Rectangle()
                    .fill(.primary)
                    .frame(width: 2)
                    .offset(x: geometry.size.width * threshold - 1)
            }
        }
        .frame(height: 8)
        .animation(.easeOut(duration: 0.2), value: level)
        .accessibilityElement()
        .accessibilityLabel("Current level")
        .accessibilityValue(Text(level, format: .percent.precision(.fractionLength(0))))
    }
}
