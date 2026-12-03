import Foundation
import HmunmawiProtocol

/// One HTTP 429 from a push service (ntfy.sh) must neither lose the alert nor mark the connection broken: wait as
/// long as Retry-After asks (capped), then send again. Other answers are final.
public enum PushRetry {
    public static let attempts = 3
    public static let maxWait: TimeInterval = 15

    /// Seconds to wait before attempt `attempt + 1`, or nil when this answer is final.
    public static func delay(status: Int, headers: [String: String], attempt: Int) -> TimeInterval? {
        guard status == 429, attempt < attempts - 1 else { return nil }
        let value = headers.first { $0.key.lowercased() == "retry-after" }?.value.trimmingCharacters(in: .whitespaces)
        let asked = value.flatMap(Double.init).flatMap { $0 >= 0 ? $0 : nil }
        return min(maxWait, max(1, asked ?? Double(2 << attempt)))
    }

    /// Sends, and on a 429 waits and sends again (up to `attempts` in all). Returns the last answer and the tries made.
    public static func run(sleep: (TimeInterval) async -> Void = { s in try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) },
                           _ send: () async throws -> HTTPResponseSpec) async throws -> (response: HTTPResponseSpec, tries: Int) {
        var attempt = 0
        while true {
            let r = try await send()
            guard let wait = delay(status: r.status, headers: r.headers, attempt: attempt) else { return (r, attempt + 1) }
            await sleep(wait)
            attempt += 1
        }
    }
}
