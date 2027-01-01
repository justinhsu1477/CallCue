import CallCueCore
import Foundation
import PretendClock

// Usage: Replay <stories.txt> list [pictures]
//        Replay <stories.txt> <part of a story's name, steps, or "random 17">
//        Replay <stories.txt> <name of a picture> <folder>

PretendClock.start()

let arguments = CommandLine.arguments
/// A story that is not played would count as one without a problem.
func refuse(_ problem: String) -> Never {
    FileHandle.standardError.write(Data("\(arguments[1]): \(problem)\n".utf8))
    exit(1)
}
/// A name on a line of its own, then the steps, indented.
var stories: [(name: String, steps: String)] = []
for line in try! String(contentsOfFile: arguments[1], encoding: .utf8).split(separator: "\n")
where line.first != "#" {
    if !line.first!.isWhitespace {
        stories.append((String(line), ""))
    } else if stories.isEmpty {
        refuse("it begins with steps, not with a name")
    } else {
        stories[stories.count - 1].steps += line + "\n"
    }
}
let names = stories.map(\.name)
if names.isEmpty { refuse("there is no story") }
// Each replay writes a file of its name, and the disk of a Mac does not tell capitals apart.
let taken = (names + pictureNames).map { $0.lowercased() }
for (name, steps) in stories {
    if steps.isEmpty { refuse("\"\(name)\" has no steps") }
    if taken.count(where: { $0 == name.lowercased() }) > 1 { refuse("\"\(name)\" is there twice") }
    if name.lowercased().wholeMatch(of: /random \d+/) != nil {
        refuse("\"\(name)\" is the name of a random call")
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
