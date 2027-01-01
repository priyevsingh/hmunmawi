import Foundation
import HmunmawiStudio
import HmunmawiStudioMedia

// Finishes one Short, `hmunmawi-studio-helper finish <folder>`, or checks files from a website and makes safe copies of
// them, `hmunmawi-studio-helper check <folder>`. Started by the app inside a sandbox (see FinishingHelper),
// writes one line of JSON per step and ends when its standard input closes.

func say(_ step: FinishingHelper.Step) {
    guard var line = try? JSONEncoder().encode(step) else { return }
    line.append(10)
    try? FileHandle.standardOutput.write(contentsOf: line)
}

guard CommandLine.arguments.count == 3, ["finish", "check"].contains(CommandLine.arguments[1]) else {
    say(.init(step: "problem", done: 0, message: "The finishing helper needs a job and a folder."))
    exit(2)
}
signal(SIGPIPE, SIG_IGN)
Thread.detachNewThread {
    var byte: UInt8 = 0
    while true {
        let n = read(STDIN_FILENO, &byte, 1)
        if n == 0 || (n < 0 && errno != EINTR) { _exit(3) }   // The app is gone.
    }
}

let folder = StudioFolder(URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true))
do {
    if CommandLine.arguments[1] == "check" {
        try await Checker(folder: folder).run { say(.init(step: "check", done: $0)) }
    } else {
        _ = try await Finisher(folder: folder) { say(.init(step: $0, done: $1)) }.run()
    }
    exit(0)
} catch {
    say(.init(step: "problem", done: 0, message: (error as? StudioError)?.message ?? "The Short can't be finished."))
    exit(1)
}
