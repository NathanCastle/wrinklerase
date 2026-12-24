import AppKit
import SwiftUI

/// A click-through banner at the top of the screen that stays up for as long as
/// an expression is held, above all windows including full-screen ones.
@MainActor
final class WarningOverlay {
    /// Keeps a quickly corrected warning up long enough to read.
    private static let lingerTime = Duration.seconds(0.8)

    private lazy var panel = makePanel()
    private var isShowing = false
    private var hideTimer: Task<Void, Never>?

    func show(_ expressions: [Expression]) {
        hideTimer?.cancel()
        guard !expressions.isEmpty else {
            guard isShowing else { return }
            hideTimer = Task {
                try? await Task.sleep(for: Self.lingerTime)
                guard !Task.isCancelled else { return }
                panel.orderOut(nil)
                isShowing = false
            }
            return
        }

        isShowing = true
        let view = NSHostingView(rootView: WarningBanner(expressions: expressions))
        panel.contentView = view
        panel.setContentSize(view.fittingSize)
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(
                NSPoint(x: screen.midX - panel.frame.width / 2, y: screen.maxY - panel.frame.height - 12))
        }
        panel.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        return panel
    }
}

private struct WarningBanner: View {
    let expressions: [Expression]

    var body: some View {
        VStack(spacing: 4) {
            ForEach(expressions) { expression in
                Text(expression.warning)
            }
        }
        .font(.title2.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(Color(red: 0.72, green: 0.15, blue: 0.2), in: .rect(cornerRadius: 16))
        .fixedSize()
    }
}
