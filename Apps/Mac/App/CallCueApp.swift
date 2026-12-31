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
            MenuBarView(monitor: delegate.monitor, desk: delegate.desk)
        } label: {
            let count = delegate.desk.pending.suggestions.count
            // The window may be hidden behind LINE, so the menu bar also shows a call.
            if let status = delegate.monitor.activeStatus {
                Image(systemName: status.symbol).accessibilityLabel("CallCue，\(status.text)")
            } else {
                Image(systemName: "calendar.badge.plus")
                    .accessibilityLabel("CallCue，\(count) 個待處理的建議")
            }
            if count > 0 { Text("\(count)") }
        }
        .menuBarExtraStyle(.window)
    }
}

/// Owns the monitor and the desk so that watching for calls depends on the app running, not on a
/// window appearing.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let monitor: CallMonitor
    let desk: SuggestionDesk
    private let sampleTest = SampleTest(arguments: CommandLine.arguments)
    private let selfTest = SelfTest(arguments: CommandLine.arguments)

    override init() {
        monitor = CallMonitor(source: selfTest?.source ?? .line)
        let isTest = selfTest != nil || sampleTest != nil
        let store = SuggestionStore(folder: isTest ? nil : SuggestionStore.userFolder)
        guard store.claim() else {
            NSRunningApplication.runningApplications(
                withBundleIdentifier: Bundle.main.bundleIdentifier ?? ""
            ).first { $0 != .current }?.activate()
            exit(0)
        }
        let calendar = CalendarWriter()
        desk = SuggestionDesk(
            findPlans: { try await PlanDetector().plans(in: $0, on: $1) },
            calendar: .init(request: calendar.requestAccess, add: calendar.add), store: store)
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
