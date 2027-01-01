import CallCueCore
import Foundation
import PretendClock

// Usage: Replay <stories.txt> list [pictures]
//        Replay <stories.txt> <part of a story's name, steps, or "random 17">
//        Replay <stories.txt> <name of a picture> <folder>

PretendClock.start()

let arguments = CommandLine.arguments
/// A name on a line of its own, then the steps, indented.
var stories: [(name: String, steps: String)] = []
for line in try! String(contentsOfFile: arguments[1], encoding: .utf8).split(separator: "\n")
where line.first != "#" {
    if line.first!.isWhitespace, !stories.isEmpty {
        stories[stories.count - 1].steps += line + "\n"
    } else {
        stories.append((String(line), ""))
    }
}
/// A story that is not played would count as one without a problem.
func refuse(_ problem: String) -> Never {
    FileHandle.standardError.write(Data("\(arguments[1]): \(problem)\n".utf8))
    exit(1)
}
let names = stories.map(\.name)
if names.isEmpty { refuse("there is no story") }
for (name, steps) in stories {
    if steps.isEmpty { refuse("\"\(name)\" has no steps") }
    if (names + pictureNames).count(where: { $0 == name }) > 1 {
        refuse("\"\(name)\" is there twice")
    }
}
let wanted = arguments[2]
if wanted == "list" {
    for name in arguments.contains("pictures") ? pictureNames : names { print(name) }
    exit(0)
}

if pictureNames.contains(wanted) { await takePicture(wanted, in: arguments[3]) }
let story =
    stories.first { $0.name == wanted } ?? stories.first { $0.name.contains(wanted) }
    ?? (wanted, wanted)
// The name marks where CallCue looks for a call because of a button.
await Task(name: story.name) {
    if let seed = wanted.wholeMatch(of: /random (\d+)/).flatMap({ UInt64($0.1) }) {
        let replay = await Replay(wanted)
        await playAtRandom(replay, seed: seed)
        replay.end()
    }
    let steps = Step.all(in: story.steps)
    let replay = await Replay(story.name, isSelfTest: steps.first?.event == .selfTest)
    await replay.play(steps)
    replay.end()
}.value
