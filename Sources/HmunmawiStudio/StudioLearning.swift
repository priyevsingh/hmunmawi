import Foundation

/// What the owner's own Shorts have in common when people watch more of them. Only a hint: nothing is changed by it.
public enum StudioLearning {
    public static let needed = 20
    static let leastPerGroup = 6, leastPoints = 8.0
    /// Percent watched of fewer views says little.
    public static let leastViews = 20
    /// How often luck alone may show anything at all, over every group looked at.
    static let luck = 0.05

    public struct Finding: Sendable, Equatable {
        public var text: String
        /// How likely luck alone makes such a difference in this group.
        var chance: Double
    }

    /// Shorts that can be compared: public, with percent watched and enough views. Views grow with age, so they aren't compared.
    public static func counted(_ rows: [ShortRow]) -> [ShortRow] { rows.filter { $0.state == .public && $0.watched != nil && $0.publicAt != nil && ($0.views ?? 0) >= leastViews } }

    static func median(_ v: [Double]) -> Double {
        let s = v.sorted(), n = s.count
        return n == 0 ? 0 : n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
    }

    /// How often one of `a` beats one of `b`: 0.5 is no difference, 1 is always.
    static func beats(_ a: [Double], _ b: [Double]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0.5 }
        return a.reduce(0.0) { t, x in t + b.reduce(0.0) { $0 + (x > $1 ? 1 : x == $1 ? 0.5 : 0) } } / Double(a.count * b.count)
    }

    /// The chance that luck orders the two groups at least this well (rank test, normal approximation).
    static func chance(_ a: [Double], _ b: [Double]) -> Double {
        let n = Double(a.count), m = Double(b.count)
        guard n > 0, m > 0 else { return 1 }
        return erfc((beats(a, b) - 0.5) * n * m / (n * m * (n + m + 1) / 12).squareRoot() / 2.0.squareRoot()) / 2
    }

    /// One thing at a time: a group against all others. Empty below 20 Shorts or when nothing stands out.
    public static func findings(_ rows: [ShortRow], calendar: Calendar = .current) -> [Finding] {
        let all = counted(rows)
        guard all.count >= needed else { return [] }
        let factors: [(ShortRow) -> String?] = [
            { $0.kind.map { k in k == ShortKind.ownKey ? "Your own videos" : "“\(ShortKind(rawValue: k)?.name ?? k)” Shorts" } },
            { r in r.app.isEmpty ? nil : "Shorts about \(r.app)" },
            { r in r.opening.map { $0.contains("?") ? "Shorts that start with a question" : "Shorts that start with a statement" } },
            { r in r.publicAt.map { "Shorts on a \(calendar.weekdaySymbols[calendar.component(.weekday, from: $0) - 1])" } },
        ]
        var tried = 0
        let best = factors.compactMap { name -> Finding? in
            let named = all.compactMap { r in name(r).map { ($0, r.watched ?? 0) } }
            let groups = Dictionary(grouping: named, by: \.0).mapValues { $0.map(\.1) }
            return groups.compactMap { key, mine -> Finding? in
                let others = named.filter { $0.0 != key }.map(\.1)
                guard mine.count >= leastPerGroup, others.count >= leastPerGroup else { return nil }
                tried += 1
                let chance = chance(mine, others), a = median(mine), b = median(others)
                guard a - b >= leastPoints else { return nil }
                return Finding(text: "\(key) were watched more: \(Int(a.rounded()))% against \(Int(b.rounded()))% (the middle of \(mine.count) and \(others.count) Shorts).", chance: chance)
            }.min { ($0.chance, $0.text) < ($1.chance, $1.text) }
        }
        // The more groups are looked at, the clearer one has to be.
        return best.filter { $0.chance * Double(max(1, tried)) < luck }.sorted { $0.chance < $1.chance }
    }
}
