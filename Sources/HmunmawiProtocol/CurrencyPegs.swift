import Foundation

/// Currencies Apple pays in that the ECB (Frankfurter) doesn't publish but that are fixed to the US dollar:
/// units per 1 USD. One list for the app (Money) and the App Store Connect add-on, so the two can never disagree.
/// Currencies without a rate and without a peg (e.g. RUB) are never guessed: they are shown as "not converted".
public enum CurrencyPegs {
    public static let perUSD: [String: Double] = ["AED": 3.6725, "SAR": 3.75, "QAR": 3.64, "BHD": 0.376, "OMR": 0.3845, "JOD": 0.709]
}

/// Exchange rates per US dollar from the sources the app knows, merged by one rule so the app and the add-on agree:
/// the primary source (ECB via Frankfurter) wins, then the dollar pegs, and only a currency neither has is taken from
/// the secondary source (open.er-api.com, units per 1 USD, today's rate). That last group is an ESTIMATE and is
/// reported back so it can be labelled; a currency no source has stays out (never guessed).
public enum RateBook {
    public static func perUSD(primary: [String: Double], secondary: [String: Double]?) -> (rates: [String: Double], estimated: Set<String>) {
        var out = primary
        for (code, rate) in CurrencyPegs.perUSD where out[code] == nil { out[code] = rate }
        out["USD"] = 1
        var estimated: Set<String> = []
        for (code, rate) in secondary ?? [:] where out[code] == nil && rate > 0 && rate.isFinite {
            out[code] = rate
            estimated.insert(code)
        }
        return (out, estimated)
    }

    /// The secondary source's answer ({"result":"success","rates":{"RUB":82.0,...}}), units per 1 USD; nil when it
    /// isn't a successful answer.
    public static func parseSecondary(_ body: String?) -> [String: Double]? {
        guard let body, let json = try? JSONValue.parse(body) else { return nil }
        if let result = json[path: "result"]?.string, result != "success" { return nil }
        guard case .object(let rates)? = json[path: "rates"] else { return nil }
        let out = rates.compactMapValues(\.number).filter { $0.key.count == 3 && $0.value > 0 && $0.value.isFinite }
        return out.isEmpty ? nil : out
    }

    public static let secondaryURL = "https://open.er-api.com/v6/latest/USD"
}
