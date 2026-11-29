import Foundation
import Testing
@testable import HmunmawiCore

@Suite struct PaymentKindReclassificationTests {
    @Test func startupReclassifiesRefundDeclinedAndLeavesCorrectRowsAlone() async throws {
        let store = try Store(path: ":memory:")
        let declined = Event(
            source: "live", kind: "revenue.refund", app: "Body Vitals",
            payload: .object([
                "label": .string("refund declined"),
                "detail": .string("Weekly · 69 THB"),
                "facts": .object(["notificationType": .string("REFUND_DECLINED"), "label": .string("Refund declined")])
            ]),
            occurredAt: 1_783_000_000_000, dedupeKey: "reclass-declined")
        let realRefund = Event(
            source: "live", kind: "revenue.refund", app: "Body Vitals",
            payload: .object(["facts": .object(["notificationType": .string("REFUND"), "price": .number(2.99)])]),
            occurredAt: 1_783_000_000_001, dedupeKey: "reclass-refund")
        let freeTrial = Event(
            source: "live", kind: "revenue.purchase", app: "Presence",
            payload: .object([
                "label": .string("free trial started"),
                "facts": .object([
                    "notificationType": .string("SUBSCRIBED"), "subtype": .string("INITIAL_BUY"),
                    "price": .number(0), "offerType": .number(1), "offerDiscountType": .string("FREE_TRIAL")
                ])
            ]),
            occurredAt: 1_783_000_000_002, dedupeKey: "reclass-free")
        let paid = Event(
            source: "live", kind: "revenue.purchase", app: "Presence",
            payload: .object(["facts": .object(["notificationType": .string("SUBSCRIBED"), "price": .number(6.99)])]),
            occurredAt: 1_783_000_000_003, dedupeKey: "reclass-paid")

        let a = try await store.ingest(declined, rules: [])
        let b = try await store.ingest(realRefund, rules: [])
        let c = try await store.ingest(freeTrial, rules: [])
        let d = try await store.ingest(paid, rules: [])
        #expect([a, b, c, d].allSatisfy { $0.eventID != nil && !$0.duplicate })

        let first = try await store.reclassifyPaymentKinds()
        #expect(first == 2)
        #expect(try await store.event(a.eventID!)?.kind == "revenue.refund_declined")
        #expect(try await store.event(b.eventID!)?.kind == "revenue.refund")
        #expect(try await store.event(c.eventID!)?.kind == "revenue.free")
        #expect(try await store.event(d.eventID!)?.kind == "revenue.purchase")

        #expect(try await store.reclassifyPaymentKinds() == 0)
    }
}
