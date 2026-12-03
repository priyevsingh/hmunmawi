import Foundation

/// Waits on the current thread's run loop (for command-line modes that start main-actor work from `App.init`).
public enum MainLoopWait {
    /// Runs the run loop in short slices until `finished` returns true or `timeout` passes. True when finished.
    @discardableResult
    public static func pump(timeout: TimeInterval, slice: TimeInterval = 0.05, finished: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !finished() {
            if Date() >= deadline { return false }
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: slice))
        }
        return true
    }
}
