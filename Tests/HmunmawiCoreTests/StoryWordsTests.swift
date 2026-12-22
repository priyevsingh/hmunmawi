import Foundation
import Testing
@testable import HmunmawiCore

@Suite struct StoryWordsTests {
    @Test func payingSubscribersNamesTheReportDayInsteadOfSayingNow() {
        #expect(StoryWords.payingSubscribers(15, reportDay: "2026-12-16") == "15 people were paying for your apps as of 16 Dec.")
        #expect(StoryWords.payingSubscribers(1, reportDay: "2026-12-16") == "1 person was paying for your apps as of 16 Dec.")
    }

    @Test func withoutAReportDayItClaimsNeitherADateNorNow() {
        #expect(StoryWords.payingSubscribers(15, reportDay: nil) == "15 people are paying for your apps.")
        #expect(StoryWords.payingSubscribers(1, reportDay: nil) == "1 person is paying for your apps.")
        #expect(StoryWords.payingSubscribers(15, reportDay: "not a day") == "15 people are paying for your apps.")
    }

    @Test func noSubscribersSaysSoPlainly() {
        #expect(StoryWords.payingSubscribers(0, reportDay: "2026-12-16") == "No paying subscribers yet.")
        #expect(StoryWords.payingSubscribers(-3, reportDay: nil) == "No paying subscribers yet.")
    }

    @Test func noSentenceOnTheCardsStartsAGlowAtAMovementWordOrCarriesALooseNumber() {
        // Kit.glow lights the first number or movement word; the Reach sentence has none (the big figure is the figure)
        // and the Money one starts with its count, so the glow is "15 people" exactly as before.
        let movement: Set<String> = ["climbing", "climbed", "rising", "rose", "up", "down", "fell", "falling", "dropped", "dropping",
                                     "grew", "growing", "doubled", "halved", "below", "above", "record", "jumped", "slipped",
                                     "earned", "lost", "need", "needs", "ran", "gained", "cancel", "cancels", "stopped", "broke",
                                     "new", "settled", "steady", "higher", "lower", "rated"]
        for sentence in [StoryWords.reachSentence, StoryWords.payingSubscribers(15, reportDay: "2026-12-16")] {
            for w in sentence.split(separator: " ") {
                let bare = w.lowercased().trimmingCharacters(in: .punctuationCharacters)
                #expect(!movement.contains(bare), "\(sentence): \(bare)")
            }
        }
        #expect(!StoryWords.reachSentence.contains { $0.isNumber })
    }

    @Test func theTwoSentencesStayShortSoTheCardsLineUp() {
        // 18 Dec 2026: a 56-character Reach sentence wrapped at the normal window width and pushed its figure ~30 pt below
        // the Money and Health figures. The Money sentence (49 characters) fits on one line there; Reach must too.
        #expect(StoryWords.reachSentence.count <= 48)
        #expect(StoryWords.payingSubscribers(15, reportDay: "2026-12-16").count <= 52)
    }

    @Test func reachWordsSayImpressionsAndViewsNotPeople() {
        #expect(!StoryWords.reachSentence.lowercased().contains("people"))
        #expect(StoryWords.reachFooter == "Impressions and views, last 28 days")
        #expect(StoryWords.reachInfo.contains("impression"))
        #expect(StoryWords.reachInfo.contains("YouTube views"))
        #expect(StoryWords.reachInfo.contains("not a visit"))
    }

    @Test func aChartNamesTheDaysItCovers() {
        let start = Date(timeIntervalSince1970: 1_797_000_000)
        let days = (0..<42).map { start.addingTimeInterval(Double($0) * 86_400) }
        #expect(StoryWords.spanLabel("Paying subscribers", days) == "Paying subscribers, last 42 days")
        #expect(StoryWords.spanLabel("Paying subscribers", []) == "Paying subscribers")
        let month = StoryWords.last(28, of: days.map { ($0, 1) })
        #expect(month.count == 28 && month.last?.0 == days.last)
        #expect(!StoryWords.reachInfo.contains("Growth"))   // no page has that name
    }
}
