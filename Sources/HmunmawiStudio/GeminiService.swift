import Foundation

/// Google's Gemini API as described at aistudio.google.com/docs (omni, image-generation, background-execution, files), read
/// on 2027-01-01. The key goes only to its API host.
public final class GeminiService: StudioService, @unchecked Sendable {
    static let host = "generativelanguage.googleapis.com"
    private let wire: any StudioWire
    private let prices = StudioPrices.of(.gemini)
    private let lock = NSLock()
    /// The service refused to work in the background once: then it is asked to answer directly.
    private var direct = false

    public init(wire: any StudioWire) { self.wire = wire }

    private func request(_ path: String, _ key: String, seconds: TimeInterval = 60) -> URLRequest {
        var r = URLRequest(url: URL(string: "https://\(Self.host)/v1beta/\(path)")!, timeoutInterval: seconds)
        r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        return r
    }

    public func check(key: String) async -> String? {
        await StudioWork.scratch { f in
            do {
                let a = try await wire.fetch(request("models/\(prices.clipModel)", key), to: f, most: 1_000_000)
                if a.status == 200 { return nil }
                return a.status == 400 || a.status == 401 ? "Google didn't accept this key." : "Google says: \(StudioWork.reason((try? Data(contentsOf: f)) ?? Data(), a.status))"
            } catch { return "Google can't be reached right now." }
        }
    }

    public func make(_ order: StudioOrder, key: String) async -> StudioStarted {
        let isPicture = order.part == PaidRun.picture, background = !isPicture && !lock.withLock { direct }
        guard let picture = try? Data(contentsOf: order.picture), !picture.isEmpty, picture.count <= 15_000_000 else { return .refused("The picture to start from can't be used. Nothing was sent or paid.") }
        var body: [String: Any] = [
            "model": prices.model(order.part),
            "input": [["type": "image", "data": picture.base64EncodedString(), "mime_type": "image/jpeg"], ["type": "text", "text": order.text]],
            "response_format": isPicture ? ["type": "image", "mime_type": "image/jpeg", "aspect_ratio": "9:16", "image_size": "2K"]
                : ["type": "video", "aspect_ratio": "9:16", "resolution": "720p", "duration": "\(StudioPrices.clipSeconds)s", "delivery": "uri"]
        ]
        if background { body["background"] = true }
        var r = request("interactions", key, seconds: 600)
        r.httpMethod = "POST"; r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard r.httpBody != nil else { return .refused("The text can't be sent. Nothing was paid.") }
        return await StudioWork.scratch { f in
            do {
                let a = try await wire.fetch(r, to: f, most: 700_000_000)
                guard a.status == 200 else {
                    let data = (try? FileHandle(forReadingFrom: f).read(upToCount: 100_000)) ?? Data()
                    guard let why = StudioWork.refusal(a.status, data) else { return .maybe(StudioWork.maybeText) }
                    if a.status == 400, background, why.localizedCaseInsensitiveContains("background") { lock.withLock { direct = true } }
                    return .refused(why)
                }
                let split = try StudioUnpack.split(f, into: f.deletingLastPathComponent())
                for file in split.files { try? FileManager.default.removeItem(at: file) }   // collected by its id in any case
                guard let id = StudioWork.object(split.json)["id"] as? String, StudioWork.isID(id) else { return .maybe(StudioWork.maybeText) }
                return .open(id)
            } catch { return StudioWork.lost(error) }
        }
    }

    public func collect(_ id: String, part: Int, key: String, to file: URL) async -> StudioCollected {
        guard StudioWork.isID(id) else { return .failed("The service's number for this can't be used.") }
        return await StudioWork.scratch { f in
            do {
                let a = try await wire.fetch(request("interactions/\(id)", key, seconds: 300), to: f, most: 700_000_000)
                switch a.status {
                case 200: break
                case 404, 410: return .failed("The service doesn't have the result any more.")
                case 401, 403: return .later("The service didn't accept the key. Check it in Studio settings; the result is collected then.")
                default: return .later("The service gave no clear answer. The result is collected once it does.")
                }
                let (json, parts) = try StudioUnpack.split(f, into: f.deletingLastPathComponent())
                defer { for p in parts { try? FileManager.default.removeItem(at: p) } }
                let o = StudioWork.object(json)
                switch o["status"] as? String {
                case "completed": break
                case "in_progress", "queued": return .working
                case nil: return .later("The service gave no clear answer. The result is collected once it does.")
                default:
                    let why = (o["errors"] as? [[String: Any]])?.first?["message"] as? String ?? (o["error"] as? [String: Any])?["message"] as? String
                    return .failed("The service couldn't make it" + (why.map { ": " + StudioScript.clean($0, 200) } ?? "."))
                }
                let wanted = part == PaidRun.picture ? "image" : "video"
                let content = (o["steps"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "model_output" }.flatMap { $0["content"] as? [[String: Any]] ?? [] }
                guard let item = content.last(where: { $0["type"] as? String == wanted }) else { return .failed("The service answered without a \(wanted == "image" ? "picture" : "video").") }
                let cost = Self.cost(o["usage"] as? [String: Any], part)
                if let d = item["data"] as? String, !d.isEmpty {
                    try? FileManager.default.removeItem(at: file)
                    if d.hasPrefix("file:"), let n = Int(d.dropFirst(5)), parts.indices.contains(n) {
                        do { try FileManager.default.moveItem(at: parts[n], to: file) } catch { throw StudioWireProblem(.disk) }
                    } else {
                        guard let small = Data(base64Encoded: d) else { return .failed("The service's file can't be read.") }
                        do { try small.write(to: file) } catch { throw StudioWireProblem(.disk) }
                    }
                    return .done(cost)
                }
                guard let uri = item["uri"] as? String else { return .failed("The service answered without a file.") }
                return try await download(uri, key, file, cost)
            } catch let e as StudioError { return .failed(e.message) } catch { return StudioWork.later(error) }
        }
    }

    /// Only the file's name is taken from the answer; the address is built here.
    private func download(_ uri: String, _ key: String, _ file: URL, _ cost: MicroUSD?) async throws -> StudioCollected {
        guard let u = URL(string: uri), u.scheme == "https", u.host() == Self.host, let m = u.path().wholeMatch(of: /\/v1beta\/files\/([A-Za-z0-9_\-]{1,200}):download/) else {
            return .failed("The service named an unknown address, so nothing was loaded from it.")
        }
        let name = String(m.1)
        let state = try await StudioWork.scratch { f -> String in
            let a = try await wire.fetch(request("files/\(name)", key), to: f, most: 1_000_000)
            if a.status == 404 || a.status == 403 { return "GONE" }
            return a.status == 200 ? StudioWork.object(try Data(contentsOf: f))["state"] as? String ?? "" : ""
        }
        switch state {
        case "ACTIVE": break
        case "PROCESSING": return .working
        case "FAILED": return .failed("The service couldn't make the file.")
        case "GONE": return .failed("The service doesn't have the result any more.")
        default: return .later("The service gave no clear answer. The result is collected once it does.")
        }
        var r = request("files/\(name):download?alt=media", key, seconds: 300)
        for _ in 0..<4 {
            let a = try await wire.fetch(r, to: file, most: StudioWork.mostBytes)
            if a.status == 200 { return .done(cost) }
            try? FileManager.default.removeItem(at: file)
            guard (300..<400).contains(a.status) else {
                return [403, 404, 410].contains(a.status) ? .failed("The service doesn't have the result any more.") : .later("The service gave no clear answer. The result is collected once it does.")
            }
            // Followed by hand, without the key, and only to Google.
            guard let to = a.header("Location").flatMap({ URL(string: $0, relativeTo: r.url) })?.absoluteURL, to.scheme == "https", to.user() == nil, to.port == nil || to.port == 443,
                  let h = to.host()?.lowercased(), h.hasSuffix(".googleapis.com") || h.hasSuffix(".googleusercontent.com") || h.hasSuffix(".google.com") else {
                return .failed("The service sent the download to an unknown address, so nothing was loaded from it.")
            }
            r = URLRequest(url: to, timeoutInterval: 300)
        }
        return .failed("The service's download leads nowhere.")
    }

    /// What the counted tokens cost by the price page.
    static func cost(_ usage: [String: Any]?, _ part: Int) -> MicroUSD? {
        guard let usage else { return nil }
        func n(_ k: String) -> Double { max(0, (usage[k] as? NSNumber)?.doubleValue ?? 0) }
        let isPicture = part == PaidRun.picture, main = isPicture ? 30.0 : 12.0, words = isPicture ? 7.5 : 9.0
        let by = (usage["output_tokens_by_modality"] as? [[String: Any]] ?? []).filter { ($0["modality"] as? String)?.lowercased() == (isPicture ? "image" : "video") }
        let made = by.reduce(0) { $0 + max(0, ($1["tokens"] as? NSNumber)?.doubleValue ?? 0) }
        guard made > 0 else { return nil }
        // Tokens times dollars per million = millionths of a dollar.
        let sum = n("total_input_tokens") * 1.5 + made * main + (max(0, n("total_output_tokens") - made) + n("total_thought_tokens")) * words
        return sum.isFinite && sum < 1e10 ? MicroUSD(sum.rounded(.up)) : nil
    }
}
