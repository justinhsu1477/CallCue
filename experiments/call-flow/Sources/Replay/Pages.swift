import AppKit
import CallCueCore
import PretendClock
import Speech
import SwiftUI

private enum Page: String, CaseIterable {
    case call = "call page"
    case pending = "pending page"
    case sample = "sample page"
    case menuBar = "menu bar"
}

/// Every page in every state that looks different. Each picture is made by a program of its own.
@MainActor private let pictures: [(page: Page, state: String, steps: String)] = [
    (.call, "waiting", ""),
    (.call, "counting down", "call 1"),
    (.call, "listening", "call 27"),
    (.call, "asked before deleting", "call 20, hang up 20, call 20, 這通不要"),
    (.call, "both sides lost for a moment", "call 27, another headset 0.6"),
    (.call, "stopped by the user", "call 27, 停止 1"),
    (.call, "stopped by itself without a call", "手動開始 31"),
    (.call, "gave up because LINE cannot be read", "call 27, state lost 32"),
    (.call, "summary", "call 66, hang up 3"),
    (.call, "summary still running", "call 66, hang up 3"),
    (.pending, "empty, counting down", "call 1"),
    (.pending, "suggestions", ""),
    (.sample, "suggestion, listening", "call 27"),
    (.menuBar, "suggestions, listening", "call 27"),
    (.menuBar, "asked before deleting", "call 27, 這通不要"),
]
@MainActor var pictureNames: [String] { pictures.map { "\($0.page.rawValue), \($0.state)" } }

/// What the other person and the user say in turns. All of it is invented.
private let sentences = [
    "喂，是我啦。", "喂，怎麼了？", "你這個週末有空嗎？", "有啊，禮拜六下午都可以。",
    "那三點在圖書館門口見好不好？", "好，我會帶上次借的那本書。", "太好了，那本書好看嗎？",
    "很好看，我兩天就看完了。", "哈哈，你看書真的很快。", "對啊，最近都沒有在看電視。",
    "我順便把相機還你，放在我這裡好久了。", "沒關係，我最近也沒有用到。", "要不要一起吃晚餐？",
    "晚上不行耶，我六點要去接我妹。", "沒問題，那禮拜六三點見。", "好，禮拜六見，掰掰。",
]
/// Somebody who listens by hand and whom nobody answers.
private let alone = ["", "喂，聽得到嗎？", "", "奇怪，怎麼都沒有聲音。", "", "我換一副耳機再打給你。"]

/// Makes one picture, and checks that all pages have the buttons of that moment.
@MainActor
func takePicture(_ name: String, in folder: String) async -> Never {
    let (wantedPage, state, steps) = pictures[pictureNames.firstIndex(of: name)!]
    let said = state.contains("without a call") ? alone : sentences
    // A tenth of the sentence, because that is how many words fit between two pauses.
    PretendWord.text = { number in
        let letters = Array(number / 14 < said.count ? said[number / 14] : "")
        let part = number % 14
        return String(letters[part * letters.count / 10..<(part + 1) * letters.count / 10])
    }
    let replay = await Replay(name, checksWords: false)
    await replay.play(Step.all(in: steps))

    let desk = SuggestionDesk(
        findPlans: findPlans, calendar: .init(request: {}, add: { _ in }),
        store: SuggestionStore(folder: nil))
    if state.contains("suggestion") { SampleCall.all.forEach(desk.review) }
    let summary = CallSummary { window, call in
        if state.contains("still running"), window.lines.lowerBound > 0 {
            try await PretendClock.sleep(1000)
        }
        return window.lines.filter { call.lines[$0].text.contains(/圖書館|相機|六點|沒問題/) }
    }
    if state.contains("summary") { summary.start(with: replay.monitor.session.finishedParts) }
    await replay.wait(1)

    NSApplication.shared.setActivationPolicy(.prohibited)
    // SwiftUI says what is on a page only when somebody seems to ask.
    for wish in ["AXEnhancedUserInterface", "AXManualAccessibility"] {
        NSApp.accessibilitySetValue(true, forAttribute: .init(rawValue: wish))
    }
    let main = MainView(
        monitor: replay.monitor, desk: desk, summary: summary,
        sampleSummaries: [SampleCall.all[0].id: CallSummary { _, _ in [] }])
    let screens = Page.allCases.map { page in
        page == .menuBar
            ? Screen(MenuBarView(monitor: replay.monitor, desk: desk), styleMask: [])
            : Screen(
                main.frame(width: 820, height: 640),
                styleMask: [.titled, .resizable, .fullSizeContentView])
    }
    await replay.wait(0.3)
    for (page, screen) in zip(Page.allCases, screens) {
        // The third line of the sidebar is a heading.
        screen.choose(line: page == .pending ? 1 : page == .sample ? 3 : 0)
    }
    await replay.wait(0.3)

    let picture = screens[Page.allCases.firstIndex(of: wantedPage)!].picture
    try! picture.representation(using: .png, properties: [:])!
        .write(to: URL(filePath: folder).appending(path: "\(name).png"))
    // The user has to be able to refuse a call whichever page is open.
    let isActive = replay.duty.work == .countDown || replay.duty.work == .listen
    for (page, screen) in zip(Page.allCases, screens) where page == .call || isActive {
        let wanted = replay.buttons.filter { page == .call || $0 != .clear }.map(\.rawValue)
        let offered = screen.buttons.filter { Event(rawValue: $0) != nil }
        if Set(offered) != Set(wanted) {
            replay.breaks("The \(page.rawValue) offers \(offered), not \(wanted).", .shownOnce)
        }
    }
    replay.end()
}

/// What the model finds in the sample conversations. The time of the dinner stays open.
private func findPlans(in call: Transcript, on today: PlanDay) -> CallPlans {
    let plans = [
        FoundPlan(title: "打羽球", place: "河濱球館", lines: 1...5),
        FoundPlan(title: "吃飯", place: "公館捷運站", lines: 0...4),
    ].filter { plan in call.lines.contains { $0.text.contains(plan.title) } }
    return CallPlans(
        PlanDraft.all(plans, in: call, today: today).map {
            ($0, PlanOutcome(ending: .stands, day: .cannotTell, time: nil))
        })
}

/// One of the app's own views in a window that is never shown. It can be read and saved as a picture
/// without a permission, a click or a running CallCue.
@MainActor
private final class Screen {
    private let window: NSWindow

    init(_ view: some View, styleMask: NSWindow.StyleMask) {
        let host = NSHostingView(rootView: view)
        window = NSWindow(
            contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: styleMask,
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
    }

    /// What is written on the buttons that can be pressed, as VoiceOver would say it.
    var buttons: [String] {
        func all(in element: NSObject) -> [String] {
            func ask(_ key: String, _ selector: String? = nil) -> Any? {
                element.responds(to: Selector(selector ?? key)) ? element.value(forKey: key) : nil
            }
            let isButton =
                ask("accessibilityRole") as? String == "AXButton"
                && ask("accessibilityEnabled", "isAccessibilityEnabled") as? Bool != false
            let children = ask("accessibilityChildren") as? [NSObject] ?? []
            return (isButton ? [ask("accessibilityLabel") as? String ?? ""] : [])
                + children.flatMap(all)
        }
        return all(in: window)
    }

    /// The list in the sidebar. The menu bar panel has none.
    private var sidebar: NSTableView? {
        func table(in view: NSView) -> NSTableView? {
            view as? NSTableView ?? view.subviews.lazy.compactMap(table).first
        }
        return window.contentView.flatMap(table)
    }

    /// Chooses a line of the sidebar, as a click on it would.
    func choose(line: Int) { sidebar?.selectRowIndexes([line], byExtendingSelection: false) }

    /// The window as it looks, on white, two pixels for each point.
    var picture: NSBitmapImageRep {
        let frame = window.contentView!.superview!
        let picture = Self.empty(frame.bounds.size)
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
        NSColor.white.setFill()
        frame.bounds.fill()
        Self.draw(frame, in: frame.bounds)
        // The list in the sidebar is left out, and its mark for the chosen line would be black.
        if let sidebar {
            let row = sidebar.rect(ofRow: sidebar.selectedRow).insetBy(dx: 10, dy: 0)
            NSColor(white: 0.9, alpha: 1).setFill()
            NSBezierPath(roundedRect: frame.convert(row, from: sidebar), xRadius: 8, yRadius: 8)
                .fill()
            let chosen = sidebar.rowView(atRow: sidebar.selectedRow, makeIfNecessary: false)
            for mark in chosen?.subviews ?? [] where mark is NSVisualEffectView {
                mark.isHidden = true
            }
            Self.draw(sidebar, in: frame.convert(sidebar.bounds, from: sidebar))
        }
        return picture
    }

    private static func draw(_ view: NSView, in place: CGRect) {
        let drawing = empty(view.bounds.size)
        view.cacheDisplay(in: view.bounds, to: drawing)
        drawing.draw(
            in: place, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false,
            hints: nil)
    }
    private static func empty(_ size: CGSize) -> NSBitmapImageRep {
        let picture = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2,
            pixelsHigh: Int(size.height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        picture.size = size
        return picture
    }
}
