import SwiftUI

@main
struct WrinkleraseApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: delegate.model)
        } label: {
            MenuBarIcon(model: delegate.model)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.launch()
    }
}

private struct MenuBarIcon: View {
    let model: AppModel

    var body: some View {
        Image(systemName: symbol)
            .accessibilityLabel("Wrinklerase")
    }

    private var symbol: String {
        if !model.active.isEmpty { return "exclamationmark.triangle.fill" }
        return switch model.status {
        case .watching: "face.smiling"
        case .starting, .noFace, .turnedAway: "face.dashed"
        case .off: "pause.circle"
        case .cameraDenied, .failed: "video.slash"
        }
    }
}
