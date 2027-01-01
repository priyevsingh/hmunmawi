import Foundation
import HmunmawiStudio

// Finishes one Short: `hmunmawi-studio-helper <folder>`. Started by the app inside a sandbox (see FinishingHelper),
// writes one line of JSON per step and ends when its standard input closes.

func say(_ step: FinishingHelper.Step) {
    guard var line = try? JSONEncoder().encode(step) else { return }
    line.append(10)
    try? FileHandle.standardOutput.write(contentsOf: line)
}

guard CommandLine.arguments.count == 2 else {
    say(.init(step: "problem", done: 0, message: "The finishing helper needs one folder."))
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

let finisher = Finisher(folder: StudioFolder(URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))) { step, done in
    say(.init(step: step, done: done))
}
do {
    _ = try await finisher.run()
    exit(0)
} catch {
    say(.init(step: "problem", done: 0, message: (error as? StudioError)?.message ?? "The Short can't be finished."))
    exit(1)
}
