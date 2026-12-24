import AppKit
import CallCueCore

/// Listens to a process playing synthetic speech and prints what was recognized.
///
/// This is the only place that writes transcribed words anywhere. It needs an explicit process ID
/// and refuses LINE, so a real call can never end up in its output.
struct SelfTest {
    let source: CallSource
    private let seconds: Int

    /// Expects `--self-test <pid> <seconds>`. Returns nil when the flag is absent, and quits when the
    /// request is invalid instead of falling back to listening for real calls.
    init?(arguments: [String]) {
        guard let flag = arguments.firstIndex(of: "--self-test") else { return nil }
        guard
            arguments.count > flag + 2,
            let pid = pid_t(arguments[flag + 1]), let seconds = Int(arguments[flag + 2]),
            let path = Self.executablePath(of: pid), !path.contains("/LINE.app/")
        else {
            print("Usage: --self-test <pid> <seconds>. The process must be running and not LINE.")
            exit(2)
        }
        source = .process(pid)
        self.seconds = seconds
    }

    /// Works for helper processes too, which `NSRunningApplication` does not know about.
    private static func executablePath(of pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
    }

    @MainActor
    func run(_ monitor: CallMonitor) async {
        monitor.startManually()
        try? await Task.sleep(for: .seconds(seconds))
        monitor.stopManually()
        await monitor.session.waitUntilFinished()

        for speaker in Speaker.allCases {
            let channel = monitor.session.channels[speaker]
            print(
                "\(speaker): heard sound = \(channel?.watch.hasHeardSound ?? false),",
                "problem = \(channel?.problem ?? "none")")
        }
        for line in monitor.session.transcript.lines {
            print("\(line.speaker) \(String(format: "%.1f", line.start))s: \(line.text)")
        }
        NSApp.terminate(nil)
    }
}
