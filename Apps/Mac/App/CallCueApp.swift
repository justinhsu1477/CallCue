import AppKit
import SwiftUI

@main
struct CallCueApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("CallCue", id: AppDelegate.mainWindowID) {
            MainView(
                monitor: delegate.monitor, desk: delegate.desk, summary: delegate.summary,
                sampleSummaries: delegate.sampleSummaries)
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

/// Owns the monitor, the desk and the summaries, so that watching for calls depends on the app
/// running, not on a window appearing.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let monitor: CallMonitor
    let desk: SuggestionDesk
    let summary = CallSummary(pick: LinePicker.pick)
    let sampleSummaries = Dictionary(
        uniqueKeysWithValues: SampleCall.all.map { ($0.id, CallSummary(pick: LinePicker.pick)) })
    private let sampleTest = SampleTest(arguments: CommandLine.arguments)
    private let selfTest = SelfTest(arguments: CommandLine.arguments)

    override init() {
        monitor = CallMonitor(source: selfTest?.source ?? .line)
        let isTest = selfTest != nil || sampleTest != nil
        let store = SuggestionStore(folder: isTest ? nil : SuggestionStore.userFolder)
        guard store.claim() else {
            Self.reopenRunningCopy()
            exit(0)
        }
        let calendar = CalendarWriter()
        desk = SuggestionDesk(
            findPlans: { try await PlanDetector().plans(in: $0, on: $1) },
            calendar: .init(request: calendar.requestAccess, add: calendar.add), store: store)
        super.init()
        monitor.onCountdown = { [weak self] in self?.showWindow() }
        monitor.session.onWordsOutdated = { [summary] in summary.discard() }
    }

    /// Shows a call that is about to be heard, because macOS can hide the menu bar icon and the user
    /// can only decline a call they know about (ADR-0003). The keyboard stays with the other app.
    private func showWindow() {
        if Self.mainWindow?.isVisible != true {
            EnvironmentValues().openWindow(id: Self.mainWindowID)
        }
        // Also when it was open, because another app may cover it.
        Self.mainWindow?.orderFrontRegardless()
    }

    static let mainWindowID = "main"
    private static var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue == mainWindowID }
    }

    /// Brings the running copy to the front, also when its window is closed. Activating it alone would
    /// not open the window.
    private static func reopenRunningCopy() {
        let running = NSRunningApplication.runningApplications(
            withBundleIdentifier: Bundle.main.bundleIdentifier ?? ""
        ).first { $0 != .current }
        guard let url = running?.bundleURL else { return }
        let isDone = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, _ in
            isDone.signal()
        }
        _ = isDone.wait(timeout: .now() + 5)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await desk.watchForPassedDays() }
        Task {
            if let selfTest {
                await selfTest.run(monitor)
            } else if let sampleTest {
                await sampleTest.run(desk, sampleSummaries)
            } else {
                await monitor.watchForCalls()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
