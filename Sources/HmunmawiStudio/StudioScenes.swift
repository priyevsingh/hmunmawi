import Foundation

/// What kind of places and outfits an app's Shorts get. The owner chooses one per app; without one their usual wish counts.
public enum StudioMood: String, CaseIterable, Sendable, Identifiable {
    case training, calm, confidence, everyday
    public var id: String { rawValue }
    public var name: String {
        switch self { case .training: "Training"; case .calm: "Calm and recovery"; case .confidence: "Style and confidence"; case .everyday: "Everyday" }
    }
}

/// Places, outfits and poses for the picture. Chosen here and not by an AI, so it works with typed words, agents and no key.
/// A place carries its own light. Everything is found again from the text alone, so nothing extra is saved.
public struct StudioScenes: Sendable {
    public struct Set: Sendable { public let places: [String], outfits: [String], poses: [String] }

    public static func set(_ m: StudioMood) -> Set {
        switch m {
        case .training: Set(places: [
            "An open-air gym on a sea cliff, steel bars and turquoise water behind, clear morning light",
            "A rooftop training deck with a squat rack, a glass skyline behind, golden evening light",
            "A wide empty beach at sunrise, kettlebells in the sand, soft orange sky",
            "A bright modern gym with tall windows and neat rows of weights, late morning sun",
            "A red running track in a quiet stadium, long shadows, early sun",
            "A raw concrete training hall with climbing ropes, sunbeams falling through high windows",
            "A forest clearing with a wooden pull-up frame, mist between tall pines, first light",
            "A desert lookout with red rock towers behind, a gym bag on the ground, warm sunset",
            "A lakeside jetty set up with a training mat and dumbbells, snowy peaks behind, crisp morning",
            "A boxing gym with leather bags and brick walls, warm lamps and window light",
            "Wide stone steps above a harbour city, blue sky, bright midday light",
            "An indoor climbing hall with colourful walls, soft daylight from above"],
            outfits: ["a fitted coral sports top and matching leggings", "a fitted black sports top and charcoal training shorts", "a fitted cobalt blue sports top and navy leggings",
                      "a white training tank top and olive leggings", "a fitted burgundy long-sleeve sports top and black leggings", "a light grey cropped training hoodie and black leggings"],
            poses: ["standing with one hand on the hip", "standing relaxed with a towel over one shoulder", "standing and leaning lightly against the equipment", "standing tall with arms loosely crossed"])
        case .calm: Set(places: [
            "A wooden deck over a still mountain lake at dawn, light mist on the water",
            "A bright bedroom with linen curtains and a wide valley view, soft first light",
            "A quiet garden terrace with olive trees and stone walls, gentle morning sun",
            "A glass cabin among snowy firs, warm light inside, blue hour outside",
            "A yoga studio with a pale wooden floor and large plants, diffuse daylight",
            "A hillside hot spring with steam rising, layered green hills, overcast soft light",
            "A lavender field with low hills behind, hazy golden light",
            "A seaside balcony with white walls and a calm blue sea, clear early light",
            "A bamboo path with a small wooden bench, green filtered light",
            "A cosy reading corner beside a rainy window, one warm lamp",
            "A meadow of wild flowers below high peaks, fresh morning light",
            "A quiet sandy cove at low tide, pastel sky after sunset"],
            outfits: ["a soft cream knit top and matching lounge trousers", "a sage green yoga top and matching leggings", "a pale blue relaxed shirt and white linen trousers",
                      "a dusty rose long-sleeve sports top and grey leggings", "an oatmeal zip jacket over a white top and beige joggers", "a fitted teal sports top and dark leggings"],
            poses: ["standing at ease with a warm mug in one hand", "standing relaxed with hands loosely together", "standing and leaning lightly on the railing or wall", "standing with a light jacket over one arm"])
        case .confidence: Set(places: [
            "A city rooftop terrace at dusk, skyline lights coming on, deep blue sky",
            "A grand hotel lobby with marble and tall flowers, warm chandelier light",
            "A sunlit art gallery with white walls and large abstract paintings",
            "An elegant street of pale stone facades and small balconies, late afternoon sun",
            "A photo studio with a warm beige backdrop, one large soft light",
            "A design apartment with floor-to-ceiling windows over a river, morning light",
            "A vintage car on a coastal road, sea behind, golden hour",
            "A stylish cafe terrace with striped awnings, bright soft daylight",
            "A modern staircase of glass and concrete, clean graphic shadows",
            "A tailor's shop with wood panels and rolls of fabric, warm lamps",
            "A marina with white sailing boats at sunset, soft pink sky",
            "A palm courtyard with a long blue pool, strong clear light"],
            outfits: ["a tailored cream blazer over a simple top and matching trousers", "a fitted black turtleneck and high-waisted camel trousers", "a crisp white shirt and dark blue jeans with a leather belt",
                      "an emerald satin shirt and black tailored trousers", "a fitted navy knit top and light grey trousers", "a short leather jacket over a white top and black jeans"],
            poses: ["standing with one hand in the pocket", "standing tall with shoulders open and a slight smile", "standing and adjusting one sleeve", "standing with a light turn of the shoulders, face to the camera"])
        case .everyday: Set(places: [
            "A bright kitchen with a wooden table and fresh fruit, morning sun",
            "A park avenue under large trees in autumn colours, low golden sun",
            "A home office with shelves and plants, soft window light",
            "A cosy cafe corner with brick walls, warm lamps and daylight",
            "A riverside promenade with a wide bridge behind, clear blue morning",
            "A farmers' market with colourful stalls out of focus, fresh daylight",
            "A small bookshop with full wooden shelves, warm quiet light",
            "A balcony full of flowers above red roofs, evening sun",
            "A green hill path with the sea far behind, light clouds",
            "A bright co-working loft with big windows, midday light",
            "A train platform with a glass roof, soft morning light",
            "A living room with a large window and falling snow outside, warm lamps"],
            outfits: ["a soft yellow sweater and blue jeans", "a white T-shirt under an open denim shirt and beige trousers", "a striped long-sleeve top and dark jeans",
                      "a light green knit top and cream trousers", "a grey sweatshirt and black jeans", "a rust-coloured cardigan over a white top and jeans"],
            poses: ["standing with a coffee cup in one hand", "standing relaxed with one hand in the pocket", "standing with a shoulder bag", "standing and leaning lightly on the nearest table or wall"])
        }
    }

    /// The place a text was made from, also after the owner changed what follows it.
    public static func place(in look: String?) -> String? {
        guard let look, !look.isEmpty else { return nil }
        for m in StudioMood.allCases { if let p = set(m).places.first(where: { look.hasPrefix($0) }) { return p } }
        return nil
    }

    /// A scene for the next Short. `before`: the looks of earlier Shorts, newest first. Chance decides only among what was
    /// used least recently, so no place comes back before all others had their turn.
    public static func pick(_ mood: StudioMood, before: [String], using chance: inout some RandomNumberGenerator) -> String {
        let all = set(mood)
        func next(_ options: [String], fresh: Int) -> String {
            let age = options.map { o in (o, before.firstIndex { $0.contains(o) } ?? .max) }
            let never = age.filter { $0.1 == .max }
            if !never.isEmpty { return never.randomElement(using: &chance)!.0 }
            return age.sorted { $0.1 > $1.1 }.prefix(fresh).randomElement(using: &chance)!.0
        }
        return "\(next(all.places, fresh: 2)); wearing \(next(all.outfits, fresh: 2)); \(next(all.poses, fresh: 2))"
    }
    public static func pick(_ mood: StudioMood, before: [String]) -> String {
        var g = SystemRandomNumberGenerator()
        return pick(mood, before: before, using: &g)
    }
}

/// How the four lines are built. Saved as text: a file from a newer version with another kind still opens.
/// Name under which own videos are kept beside the kinds of script.
extension ShortKind { public static let ownKey = "own" }

public enum ShortKind: String, CaseIterable, Sendable, Identifiable {
    case talk, problem, news, demo
    public var id: String { rawValue }
    public var name: String {
        switch self { case .talk: "One clear point"; case .problem: "Problem, then fix"; case .news: "What's new"; case .demo: "App demo" }
    }
    /// What the writing AI is told.
    var order: String {
        switch self {
        case .talk: "Build: one clear point, told from the presenter's own day. Line 1 opens it, lines 2 and 3 make it concrete, line 4 closes."
        case .problem: "Build: line 1 names an everyday problem the viewer knows, line 2 shows why the usual way fails, line 3 shows how the app helps, line 4 closes."
        case .news: "Build: line 1 says what can be done now that wasn't possible before, lines 2 and 3 show one or two new things from the “What is new” text, line 4 closes. Only things named there are new."
        case .demo: "Build: line 1 says what the viewer will see done in the app. Lines 2 and 3 are heard while a recording of the app fills the picture: say step by step what happens there, in the order a person would tap. Line 4 closes."
        }
    }

    /// The kind that was used longest ago; an app demo only when chosen, because it needs a recording. `before`: kinds of earlier Shorts, newest first.
    public static func next(news: Bool, before: [String?]) -> ShortKind {
        if news { return .news }
        let seen = before.map { $0.flatMap(ShortKind.init) ?? .talk }
        return (seen.firstIndex(of: .problem) ?? .max) >= (seen.firstIndex(of: .talk) ?? .max) ? .problem : .talk
    }
}

/// Looks at a script before anything is made with it. Hints only: nothing is changed and nothing waits for them.
public enum ScriptCheck {
    static func words(_ s: String) -> [String] { s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }

    /// `openings`: first lines of earlier Shorts, newest first. `facts`: the app's own store page; empty checks no claims. What the owner
    /// wrote as the topic, such as a version number, is known too.
    public static func hints(_ lines: [String], openings: [String] = [], facts: String = "", topic: String = "") -> [String] {
        var out: [String] = []
        let lines = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = lines.first, !first.isEmpty else { return [] }
        if words(first).count > 14 { out.append("The first line is long. Most people decide in the first two seconds.") }
        for (i, l) in lines.enumerated() where words(l).count > 22 { out.append("Line \(i + 1) is long for a clip of 8 seconds.") }
        let mine = Swift.Set(words(first))
        if mine.count >= 3, let same = openings.prefix(12).first(where: { o in
            let other = Swift.Set(words(o))
            return !other.isEmpty && Double(mine.intersection(other).count) / Double(mine.union(other).count) >= 0.6
        }) { out.append("This starts almost like an earlier Short (“\(same.prefix(60))”). YouTube doesn't pay for videos that repeat themselves.") }
        if !facts.isEmpty {
            let known = Swift.Set(words(facts) + words(topic)), big: Swift.Set = ["best", "free", "guaranteed", "guarantee", "fastest", "proven", "unlimited", "award", "million", "percent"]
            var said: [String] = []
            for w in lines.flatMap(words) where (big.contains(w) || w.allSatisfy(\.isNumber)) && !known.contains(w) && !said.contains(w) { said.append(w) }
            if !said.isEmpty { out.append("Not found on your App Store page: \(said.prefix(5).map { "“\($0)”" }.joined(separator: ", ")). Check that it is true.") }
        }
        return out
    }
}
