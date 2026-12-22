import Foundation
import HmunmawiProtocol
import Testing
@testable import HmunmawiCore

@Suite struct CardFactsTests {
    private let en = Locale(identifier: "en_GB")
    private func day(_ n: Int) -> Date { Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: n, hour: 12))! }
    private func event(_ id: Int64, _ source: String, _ at: Date) -> StoredEvent {
        StoredEvent(id: id, source: source, kind: "history.series", app: "Body Notes", payload: .object([:]), occurredAt: Millis(at.timeIntervalSince1970 * 1000))
    }

    @Test func periodSourceAndDateComeFromTheRecords() {
        let f = CardFacts("First-time downloads.", events: [event(1, "scriptfeed", day(3)), event(2, "appstoreconnect", day(9)), event(3, "scriptfeed", day(5))],
                          days: [day(2), day(1), day(8)])
        #expect(f.sources == ["App Store Connect", "Script feed"])
        #expect(f.asOf == day(9))
        let text = f.text(locale: en)
        #expect(text.hasPrefix("First-time downloads.\nPeriod: ") && text.contains("(8 days)") && text.contains("9 Dec"))
    }

    @Test func nothingReportedSaysSo() {
        let text = CardFacts("Downloads.", events: []).text(locale: en)
        #expect(text == "Downloads.\nSource: nothing connected has sent this yet")
    }

    @Test func oneDayIsNamedOnce() {
        #expect(CardFacts.span([day(4)], locale: en) == "4 Dec")
        #expect(CardFacts.span([]) == nil)
    }
}
