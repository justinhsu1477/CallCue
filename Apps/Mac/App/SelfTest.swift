import AppKit
import CallCueCore

/// Listens to `afplay` playing synthetic speech and prints what was recognized.
///
/// This is the only place that writes transcribed words anywhere. It accepts no other app and never
/// opens the microphone, so neither a LINE call nor the user's voice can end up in its output.
struct SelfTest {
    let source: CallSource
    private let seconds: Int
    private static let player = "/usr/bin/afplay"

    /// Expects `--self-test <pid> <seconds>`. Returns nil when the flag is absent, and quits when the
    /// request is invalid instead of falling back to listening for real calls.
    init?(arguments: [String]) {
        guard let flag = arguments.firstIndex(of: "--self-test") else { return nil }
        guard
            arguments.count > flag + 2,
            let pid = pid_t(arguments[flag + 1]), let seconds = Int(arguments[flag + 2]),
            Self.executablePath(of: pid) == Self.player
        else {
            print("Usage: --self-test <pid> <seconds>. The process must be \(Self.player).")
            exit(2)
        }
        source = .process(pid)
        self.seconds = seconds
    }

    /// Works for command-line tools too, which `NSRunningApplication` does not know about.
    private static func executablePath(of pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
    }

    @MainActor
    func run(_ monitor: CallMonitor) async {
        monitor.startManually()
        try? await Task.sleep(for: .seconds(seconds))
        monitor.stopListening()
        await monitor.session.waitUntilFinished()

        let channel = monitor.session.channels[.other]
        print(
            "heard sound = \(channel?.watch.hasHeardSound ?? false),",
            "problem = \(channel?.problem ?? "none"),",
            "recognition = \(monitor.session.recognition)")
        for line in monitor.session.transcript.parts.flatMap(\.transcript.lines) {
            print("\(String(format: "%.1f", line.start))s: \(line.text)")
        }
        NSApp.terminate(nil)
    }
}
