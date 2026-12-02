import Foundation
import Security

/// The App Store Connect webhook secret (`live/ascWebhookSecret`) is permanent: made once, on first-time setup, and
/// reused for every deploy, "Update worker", redeploy and webhook sync after that. It is never rotated, on a
/// schedule or otherwise. A Keychain item that exists but can't be read right now is NOT a reason to make a new
/// one (that would silently break every webhook): the caller stops instead and nothing is changed.
public enum PermanentWebhookSecret {
    public enum Read: Equatable, Sendable { case value(String), missing, unreadable }
    public enum Decision: Equatable, Sendable { case use(String), create, refuse }

    public static func decide(_ read: Read) -> Decision {
        switch read {
        case .value(let s): return s.isEmpty ? .refuse : .use(s)
        case .missing: return .create
        case .unreadable: return .refuse
        }
    }

    /// The secret to use: the existing one; a new one only when none exists at all; nil (change nothing) when it
    /// exists but can't be read. `save` must not overwrite an existing item.
    public static func obtain(read: () -> Read, save: (String) throws -> Void) -> String? {
        switch decide(read()) {
        case .use(let s): return s
        case .refuse: return nil
        case .create:
            let made = make()
            do { try save(made) } catch { return nil }
            // Read back so two callers racing on first setup end up with the one value that was stored.
            if case .use(let stored) = decide(read()) { return stored }
            return nil
        }
    }

    /// 24 random bytes, URL-safe base64.
    public static func make() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    }
}
