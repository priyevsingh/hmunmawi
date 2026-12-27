import Foundation
import HmunmawiPluginKit

/// Your X numbers from X's official API, with your own Bearer Token. X charges for each post and profile it returns,
/// so this reads at most once per UTC day: every other check sends the saved reading again (the app ignores events
/// it already has) and doesn't contact X. The rules and sums are in `XOfficial`.
struct XAPI: HmunmawiPlugin {
    static let file: URL = {
        let d = URL.applicationSupportDirectory.appending(path: "Hmunmawi/AddOnState/x-api", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return d.appending(path: "reading.json")
    }()

    func poll(core: Core) async throws -> [PluginEvent] {
        let settings = await core.settings
        guard let handle = XOfficial.handle(settings[path: "username"]?.string ?? "") else {
            throw WireError("not_set_up", "Enter your X handle: letters, digits and _ only, up to 15 characters")
        }
        let now = Date()
        var state = (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode(XOfficial.State.self, from: $0) } ?? .init()
        state.use(handle: handle)
        if let done = state.reading, done.day == XOfficial.day(now) { return XOfficial.events(done) }

        // The profile is kept as soon as it is read, so a failed post read later doesn't pay for it twice.
        if state.profile?.day != XOfficial.day(now) {
            state.profile = try XOfficial.profile(try await get(core, XOfficial.profileURL(handle)), handle: handle, now: now)
            save(state)
        }
        guard let profile = state.profile else { throw WireError("x_api_failed", "X sent no profile") }
        let posts = try XOfficial.posts(try await get(core, XOfficial.postsURL(profile.id, now: now)), handle: handle)
        let reading = XOfficial.reading(profile: profile, handle: handle, posts: posts, before: state.reading, now: now)
        state.reading = reading
        // Without a saved reading every check would pay again, so a full disk stops here and says so.
        guard save(state) else { throw WireError("x_api_failed", "Couldn't save today's X reading on this Mac (is the disk full?)") }
        return XOfficial.events(reading)
    }

    @discardableResult
    private func save(_ state: XOfficial.State) -> Bool {
        guard let data = try? JSONEncoder().encode(state) else { return false }
        return StateFile.write(data, to: Self.file)
    }

    private func get(_ core: Core, _ url: String) async throws -> JSONValue {
        let r = try await core.http(HTTPRequestSpec(url: url, headers: ["Authorization": "Bearer {{secret:bearerToken}}", "Accept": "application/json"]))
        let json = (try? JSONValue.parse(r.body ?? "")) ?? .null
        guard r.status == 200 else { throw XOfficial.problem(status: r.status, body: json) }
        return json
    }
}

await PluginRuntime.run(XAPI())
