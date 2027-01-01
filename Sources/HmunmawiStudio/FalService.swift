import Foundation

/// fal as described at fal.ai/docs (queue, errors, fal-cdn, pricing) and on the two models' own pages, read on 2027-01-01.
/// The key goes only to queue.fal.run, api.fal.ai and rest.fal.ai, never to an upload or download address.
public struct FalService: StudioService {
    private let wire: any StudioWire
    private let prices = StudioPrices.of(.fal)
    public init(wire: any StudioWire) { self.wire = wire }

    private func request(_ url: String, _ key: String, json: [String: Any]? = nil, seconds: TimeInterval = 60) -> URLRequest {
        var r = URLRequest(url: URL(string: url)!, timeoutInterval: seconds)
        r.setValue("Key \(key)", forHTTPHeaderField: "Authorization")
        if let json {
            r.httpMethod = "POST"; r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: json)
        }
        return r
    }

    /// A small JSON answer.
    private func ask(_ r: URLRequest) async throws -> (Int, Data) {
        try await StudioWork.scratch { f in
            let a = try await wire.fetch(r, to: f, most: 2_000_000)
            return (a.status, try Data(contentsOf: f))
        }
    }

    static func isFile(_ u: URL?) -> Bool {
        guard let u, u.scheme == "https", u.user() == nil, u.port == nil || u.port == 443, let h = u.host()?.lowercased() else { return false }
        return h == "fal.media" || h.hasSuffix(".fal.media")
    }

    public func check(key: String) async -> String? {
        do {
            let (status, data) = try await ask(request("https://api.fal.ai/v1/models/pricing?endpoint_id=\(prices.clipModel)", key))
            if status == 200 { return nil }
            return status == 401 || status == 403 ? "fal didn't accept this key." : "fal says: \(StudioWork.reason(data, status))"
        } catch { return "fal can't be reached right now." }
    }

    public func make(_ order: StudioOrder, key: String) async -> StudioStarted {
        let isPicture = order.part == PaidRun.picture, model = prices.model(order.part)
        guard let picture = try? Data(contentsOf: order.picture), !picture.isEmpty, picture.count <= 15_000_000 else { return .refused("The picture to start from can't be used. Nothing was sent or paid.") }
        // Everything up to the order itself costs nothing, so a problem here never counts as bought.
        let address: String
        do {
            switch try await upload(picture, key) { case .success(let u): address = u; case .failure(let e): return .refused(e.message) }
        } catch { return .refused("The picture couldn't be handed to the service. Nothing was paid.") }
        let input: [String: Any] = isPicture
            ? ["prompt": order.text, "image_urls": [address], "num_images": 1, "aspect_ratio": "9:16", "resolution": "2K", "output_format": "jpeg", "limit_generations": true]
            : ["prompt": String(order.text.prefix(20_000)), "image_url": address, "aspect_ratio": "9:16", "resolution": "720p", "duration": StudioPrices.clipSeconds]
        if let now = await estimate(model, input, key), now > order.price {
            return .refused("The service now asks \(now.dollars), more than the \(order.price.dollars) you agreed to. Nothing was paid.")
        }
        var r = request("https://queue.fal.run/\(model)", key, json: input, seconds: 120)
        r.setValue("1", forHTTPHeaderField: "X-Fal-No-Retry")
        do {
            let (status, data) = try await ask(r)
            guard status == 200 || status == 201 || status == 202 else { return StudioWork.refusal(status, data).map { .refused($0) } ?? .maybe(StudioWork.maybeText) }
            guard let id = StudioWork.object(data)["request_id"] as? String, StudioWork.isID(id) else { return .maybe(StudioWork.maybeText) }
            return .open(id)
        } catch { return StudioWork.lost(error) }
    }

    /// Long enough for a full queue.
    static let keepSeconds = 86_400

    /// Two steps: fal names an address, the picture goes there without the key. The address is a secret: never kept or shown.
    private func upload(_ picture: Data, _ key: String) async throws -> Result<String, StudioError> {
        var start = request("https://rest.fal.ai/storage/upload/initiate?storage_type=fal-cdn-v3", key, json: ["file_name": "picture.jpg", "content_type": "image/jpeg"])
        // Who has the link can open the file, so it doesn't stay: fal.ai/docs "File Access Controls" and "Data Retention".
        // No access rule: fal doesn't say that a model may read a restricted picture.
        start.setValue(#"{"expiration_duration_seconds":\#(Self.keepSeconds)}"#, forHTTPHeaderField: "X-Fal-Object-Lifecycle-Preference")
        let (status, data) = try await ask(start)
        guard status == 200 || status == 201 else { return .failure(StudioError(StudioWork.refusal(status, data) ?? "The picture couldn't be handed to the service. Nothing was paid.")) }
        let o = StudioWork.object(data)
        guard let to = (o["upload_url"] as? String).flatMap({ URL(string: $0) }), let file = o["file_url"] as? String, Self.isFile(to), Self.isFile(URL(string: file)) else {
            return .failure(StudioError("The service named an unknown address for the picture, so it wasn't sent. Nothing was paid."))
        }
        var r = URLRequest(url: to, timeoutInterval: 120)
        r.httpMethod = "PUT"; r.setValue("image/jpeg", forHTTPHeaderField: "Content-Type"); r.httpBody = picture
        let (put, _) = try await ask(r)
        return (200..<300).contains(put) ? .success(file) : .failure(StudioError("The picture couldn't be handed to the service. Nothing was paid."))
    }

    /// fal's own price for exactly this order, free to ask. Nil when it can't say: then the app's price list counts.
    private func estimate(_ model: String, _ input: [String: Any], _ key: String) async -> MicroUSD? {
        guard let (status, data) = try? await ask(request("https://api.fal.ai/v1/models/pricing/estimate", key, json: ["items": [["endpoint_id": model, "input": input]]])), status == 200 else { return nil }
        let o = StudioWork.object(data)
        guard (o["currency"] as? String ?? "USD") == "USD", let cost = o["cost_subtotal"] as? String else { return nil }
        return StudioWork.micro(Double(cost))
    }

    public func collect(_ id: String, part: Int, key: String, to file: URL) async -> StudioCollected {
        guard StudioWork.isID(id) else { return .failed("The service's number for this can't be used.") }
        // Status and result are asked with the owner and name of the model only.
        let base = "https://queue.fal.run/\(prices.model(part).split(separator: "/").prefix(2).joined(separator: "/"))/requests/\(id)"
        func problem(_ status: Int, _ data: Data) -> StudioCollected {
            switch status {
            case 401, 403: .later("The service didn't accept the key. Check it in Studio settings; the result is collected then.")
            case 404, 410: .failed("The service doesn't have the result any more.")
            case 400, 422: .failed("The service couldn't make it: \(StudioWork.reason(data, status))")
            default: .later("The service gave no clear answer. The result is collected once it does.")
            }
        }
        do {
            let (status, data) = try await ask(request(base + "/status", key))
            guard status == 200 || status == 202 else { return problem(status, data) }
            let o = StudioWork.object(data)
            switch o["status"] as? String {
            case "IN_QUEUE", "IN_PROGRESS": return .working
            case "COMPLETED": if let e = o["error"] as? String, !e.isEmpty { return .failed("The service couldn't make it: \(StudioScript.clean(e, 200))") }
            default: return .later("The service gave no clear answer. The result is collected once it does.")
            }
            let (code, body) = try await ask(request(base, key))
            guard code == 200 else { return problem(code, body) }
            let result = StudioWork.object(body)
            let text = part == PaidRun.picture ? (result["images"] as? [[String: Any]])?.first?["url"] as? String : (result["video"] as? [String: Any])?["url"] as? String
            guard let text, let url = URL(string: text) else { return .failed("The service answered without a file.") }
            guard Self.isFile(url) else { return .failed("The service named an unknown address, so nothing was loaded from it.") }
            let a = try await wire.fetch(URLRequest(url: url, timeoutInterval: 300), to: file, most: StudioWork.mostBytes)
            guard a.status == 200 else {
                try? FileManager.default.removeItem(at: file)
                return (300..<500).contains(a.status) && a.status != 429 ? .failed("The service doesn't have the result any more.") : .later("The service gave no clear answer. The result is collected once it does.")
            }
            return .done(StudioWork.micro(((result["usage"] as? [String: Any])?["cost"] as? NSNumber)?.doubleValue))
        } catch { return StudioWork.later(error) }
    }
}
