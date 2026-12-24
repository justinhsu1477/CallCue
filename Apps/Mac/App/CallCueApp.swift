import AppKit
import SwiftUI

@main
struct CallCueApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("CallCue", id: "main") {
            CallView(monitor: delegate.monitor)
        }
        .defaultSize(width: 560, height: 520)
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)
    }
}

/// Owns the monitor so that watching for calls depends on the app running, not on a window
/// appearing.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let monitor: CallMonitor
    private let selfTest = SelfTest(arguments: CommandLine.arguments)

    override init() {
        monitor = CallMonitor(source: selfTest?.source ?? .line)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            if let selfTest {
                await selfTest.run(monitor)
            } else {
                await monitor.watchForCalls()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
