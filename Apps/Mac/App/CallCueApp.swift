import AppKit
import SwiftUI

@main
struct CallCueApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("CallCue", id: "main") {
            MainView(monitor: delegate.monitor, desk: delegate.desk)
        }
        .defaultSize(width: 820, height: 640)
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)

        MenuBarExtra {
            MenuBarView(desk: delegate.desk)
        } label: {
            let count = delegate.desk.pending.suggestions.count
            Image(systemName: "calendar.badge.plus")
                .accessibilityLabel("CallCue，\(count) 個待處理的建議")
            if count > 0 { Text("\(count)") }
        }
        .menuBarExtraStyle(.window)
    }
}

/// Owns the monitor and the desk so that watching for calls depends on the app running, not on a window
/// appearing.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let monitor: CallMonitor
    let desk: SuggestionDesk
    private let sampleTest = SampleTest(arguments: CommandLine.arguments)
    private let selfTest = SelfTest(arguments: CommandLine.arguments)

    override init() {
        monitor = CallMonitor(source: selfTest?.source ?? .line)
        let calendar = CalendarWriter()
        desk = SuggestionDesk(
            findPlans: PlanDetector().plans(in:),
            calendar: .init(request: calendar.requestAccess, add: calendar.add))
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await desk.watchForPassedDays() }
        Task {
            if let selfTest {
                await selfTest.run(monitor)
            } else if let sampleTest {
                await sampleTest.run(desk)
            } else {
                await monitor.watchForCalls()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
