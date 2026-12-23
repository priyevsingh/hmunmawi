import Foundation
import Testing
@testable import HmunmawiCore

@Suite struct ReleaseSubscribersTests {
    @Test func forgivingCSVAndEmailListParsing() {
        let raw = """
        "Alex Rivera <alex@example.com>", Bob Lee <bob@example.org>; carol@example.com
        "Dana, K." <dana@example.net>
        not-an-email; missing@; @example.com
        alex@example.com
        """
        let parsed = ReleaseSubscriberImport.parse(raw, defaultApps: ["Pulse Diary"])
        #expect(parsed.entries.map(\.email) == [
            "alex@example.com",
            "bob@example.org",
            "carol@example.com",
            "dana@example.net",
        ])
        #expect(parsed.entries[0].name == "Alex Rivera")
        #expect(parsed.entries[1].name == "Bob Lee")
        #expect(parsed.entries[2].name == nil)
        #expect(parsed.entries[3].name == "Dana, K.")
        #expect(parsed.entries.allSatisfy { $0.apps == ["Pulse Diary"] })
        #expect(parsed.invalid == ["not-an-email", "missing@", "@example.com"])

        let csv = """
        email,name,apps
        sam@example.com,,Pulse Diary
        sam@example.com,Sam Taylor,Lift Crew|Pulse Diary
        pat@example.org,"Pat, Jr.",all
        bad-row,Nobody,Pulse Diary
        """
        let csvParsed = ReleaseSubscriberImport.parse(csv, defaultApps: ["DefaultApp"])
        #expect(csvParsed.entries.count == 2)
        #expect(csvParsed.entries[0] == ReleaseSubscriberImport.Entry(
            email: "sam@example.com",
            name: "Sam Taylor",
            apps: ["Pulse Diary", "Lift Crew"]
        ))
        #expect(csvParsed.entries[1] == ReleaseSubscriberImport.Entry(
            email: "pat@example.org",
            name: "Pat, Jr.",
            apps: ["all"]
        ))
        #expect(csvParsed.invalid == ["bad-row"])
    }

    @Test func parsesSingleAndMultipleNamesAndEmailsWithOrWithoutBrackets() {
        let raw = """
        "Alex Rivera" alex@example.com
        \u{201C}Smart Quote\u{201D} smart@example.com
        Bob Lee: bob@example.org
        first@example.com second@example.com
        "Multi One" one@example.com "Multi Two" two@example.com
        "Comma, Name" comma@example.net, Plain Name plain@example.net; Bracket <br@example.net>
        Trailing Junk trailing@example.com leftover
        "Dana" <dana@example.net>
        mailto:mail@example.org
        """
        let parsed = ReleaseSubscriberImport.parse(raw, defaultApps: ["Pulse Diary"])
        #expect(parsed.entries.map(\.email) == [
            "alex@example.com",
            "smart@example.com",
            "bob@example.org",
            "first@example.com",
            "second@example.com",
            "one@example.com",
            "two@example.com",
            "comma@example.net",
            "plain@example.net",
            "br@example.net",
            "dana@example.net",
            "mail@example.org",
        ])
        #expect(parsed.entries.map(\.name) == [
            "Alex Rivera",
            "Smart Quote",
            "Bob Lee",
            nil,
            nil,
            "Multi One",
            "Multi Two",
            "Comma, Name",
            "Plain Name",
            "Bracket",
            "Dana",
            nil,
        ])
        #expect(parsed.invalid == ["Trailing Junk trailing@example.com leftover"])

        // Mixed space-separated bracketed pairs on one line
        let bracketPairs = ReleaseSubscriberImport.parse("Alice <a@example.com> Bob Lee <b@example.org>", defaultApps: ["Pulse Diary"])
        #expect(bracketPairs.entries.map(\.email) == ["a@example.com", "b@example.org"])
        #expect(bracketPairs.entries.map(\.name) == ["Alice", "Bob Lee"])
        #expect(bracketPairs.invalid.isEmpty)

        // Headerless 2-column CSV (Name,email and email,Name) and UTF-8 BOM with common headers
        let headerlessCSV = """
        Alice Smith,alice@example.com
        bob@example.org,Bob Jones
        """
        let headerlessParsed = ReleaseSubscriberImport.parse(headerlessCSV, defaultApps: ["Pulse Diary"])
        #expect(headerlessParsed.entries.map(\.email) == ["alice@example.com", "bob@example.org"])
        #expect(headerlessParsed.entries.map(\.name) == ["Alice Smith", "Bob Jones"])
        #expect(headerlessParsed.invalid.isEmpty)

        let bomCSV = "\u{FEFF}Username,Email ID\nCarol Lee,carol@example.net\n"
        let bomParsed = ReleaseSubscriberImport.parse(bomCSV, defaultApps: ["Pulse Diary"])
        #expect(bomParsed.entries.map(\.email) == ["carol@example.net"])
        #expect(bomParsed.entries.map(\.name) == ["Carol Lee"])
        #expect(bomParsed.invalid.isEmpty)

        // First + last name joining (snake_case headers), Cyrillic names, and numeric headerless rejection
        let splitNameCSV = "first_name,last_name,email_address\nAlex,Rivera,alex@example.com\nИван,Тестов,ivan@example.org\n"
        let splitParsed = ReleaseSubscriberImport.parse(splitNameCSV, defaultApps: ["Pulse Diary"])
        #expect(splitParsed.entries.map(\.email) == ["alex@example.com", "ivan@example.org"])
        #expect(splitParsed.entries.map(\.name) == ["Alex Rivera", "Иван Тестов"])
        #expect(splitParsed.invalid.isEmpty)

        let numericRow = ReleaseSubscriberImport.parse("123,num@example.com", defaultApps: ["Pulse Diary"])
        #expect(numericRow.entries.map(\.email) == ["num@example.com"])
        #expect(numericRow.entries.map(\.name) == [nil])
        #expect(numericRow.invalid == ["123"])
    }

    @Test func targetedRecipientsAllowResendAndOverrideCodec() {
        var book = ReleaseSubscribersBook(subscribers: [
            ReleaseSubscriber(email: "alex@example.com", name: "Alex", apps: ["Pulse Diary"], addedAt: "2026-12-01"),
            ReleaseSubscriber(email: "bob@example.org", name: "Bob", apps: ["Pulse Diary"], addedAt: "2026-12-01"),
            ReleaseSubscriber(email: "carol@example.net", name: "Carol", apps: ["Pulse Diary"], addedAt: "2026-12-01"),
        ])
        ReleaseSubscribersStore.recordSent(book: &book, app: "Pulse Diary", version: "2.0", email: "alex@example.com", today: "2026-12-23")

        // Default excludes already-sent Alex.
        #expect(ReleaseSubscribersStore.eligibleRecipients(in: book, app: "Pulse Diary", version: "2.0").map(\.email) == [
            "bob@example.org", "carol@example.net"
        ])
        // Explicit subset excludes already-sent Alex unless allowResend is true.
        #expect(ReleaseSubscribersStore.eligibleRecipients(in: book, app: "Pulse Diary", version: "2.0", onlyEmails: ["alex@example.com", "bob@example.org"]).map(\.email) == [
            "bob@example.org"
        ])
        #expect(ReleaseSubscribersStore.eligibleRecipients(in: book, app: "Pulse Diary", version: "2.0", onlyEmails: ["alex@example.com"], allowResend: true).map(\.email) == [
            "alex@example.com"
        ])
        #expect(ReleaseSubscribersStore.sentDate(in: book, app: "Pulse Diary", version: "2.0", email: "alex@example.com") == "2026-12-23")
        #expect(ReleaseSubscribersStore.sentDate(in: book, app: "Pulse Diary", version: "2.0", email: "bob@example.org") == nil)

        // Override encoding drops empty entries, lowercases keys, and caps lengths.
        let longBody = String(repeating: "a", count: ReleaseSubscribersStore.maxOverrideBodyChars + 250)
        let encoded = ReleaseSubscribersStore.encodeOverrides([
            "Alex@Example.com": .init(subject: "For Alex", body: longBody),
            "empty@example.com": .init(subject: "   ", body: ""),
        ])
        let decoded = ReleaseSubscribersStore.decodeOverrides(from: .object(["recipient_overrides": encoded]))
        #expect(decoded.keys.sorted() == ["alex@example.com"])
        #expect(decoded["alex@example.com"]?.subject == "For Alex")
        #expect(decoded["alex@example.com"]?.body?.count == ReleaseSubscribersStore.maxOverrideBodyChars)

        let targets = ReleaseSubscribersStore.decodeTargetEmails(from: .object([
            "target_emails": .array([.string("BOB@example.org"), .string("alex@example.com"), .string("alex@example.com")])
        ]))
        #expect(targets == ["alex@example.com", "bob@example.org"])
    }

    @Test func storeUpsertMergeUnsubscribePreserveRemoveReactivateAndRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "hm-sub-core-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appending(path: ReleaseSubscribersStore.fileName)

        var book = ReleaseSubscribersBook()
        let first = ReleaseSubscribersStore.upsert(
            book: &book,
            raw: "alex@example.com, Bob <bob@example.org>",
            defaultApps: ["Pulse Diary"],
            today: "2026-11-20"
        )
        #expect(first.added == 2 && first.updatedApps == 0 && first.duplicates == 0)

        let merged = ReleaseSubscribersStore.upsert(
            book: &book,
            raw: "Alex Rivera <alex@example.com>, bob@example.org",
            defaultApps: ["Lift Crew"],
            today: "2026-11-21"
        )
        #expect(merged.added == 0 && merged.updatedApps == 2)
        #expect(book.subscribers.first(where: { $0.email == "alex@example.com" })?.name == "Alex Rivera")
        #expect(book.subscribers.first(where: { $0.email == "alex@example.com" })?.apps == ["Pulse Diary", "Lift Crew"])

        let duplicate = ReleaseSubscribersStore.upsert(
            book: &book,
            raw: "alex@example.com",
            defaultApps: ["Pulse Diary"],
            today: "2026-11-22"
        )
        #expect(duplicate.duplicates == 1 && duplicate.added == 0 && duplicate.updatedApps == 0)

        // Unsubscribed status is never overwritten by a re-import.
        let alexIdx = try #require(book.subscribers.firstIndex(where: { $0.email == "alex@example.com" }))
        book.subscribers[alexIdx].unsubscribedAt = "2026-11-23"
        let optedOutRes = ReleaseSubscribersStore.upsert(
            book: &book,
            raw: "alex@example.com",
            defaultApps: ["all"],
            today: "2026-11-24"
        )
        #expect(optedOutRes.unsubscribedSkipped == 1 && optedOutRes.added == 0 && optedOutRes.updatedApps == 0)
        #expect(book.subscribers[alexIdx].unsubscribedAt == "2026-11-23")
        #expect(!book.subscribers[alexIdx].isActive)

        // Reactivate clears unsubscribedAt and bouncedAt.
        book.subscribers[alexIdx].bouncedAt = "2026-11-23"
        #expect(ReleaseSubscribersStore.reactivate(book: &book, email: "alex@example.com"))
        #expect(book.subscribers[alexIdx].isActive)
        #expect(!ReleaseSubscribersStore.reactivate(book: &book, email: "alex@example.com"))

        // Remove per-app vs global.
        #expect(ReleaseSubscribersStore.remove(book: &book, email: "alex@example.com", app: "Pulse Diary", today: "2026-11-25"))
        #expect(book.subscribers.first(where: { $0.email == "alex@example.com" })?.apps == ["Lift Crew"])
        #expect(!ReleaseSubscribersStore.remove(book: &book, email: "alex@example.com", app: "UnknownApp", today: "2026-11-25"))
        #expect(ReleaseSubscribersStore.remove(book: &book, email: "alex@example.com", app: "Lift Crew", today: "2026-11-25"))
        // Removed completely: only a do-not-mail record stays, and an import can't add them again.
        let record = book.subscribers.first { $0.email == "alex@example.com" }
        #expect(record?.removedAt == "2026-11-25" && record?.isActive == false && record?.name == nil && record?.apps == [])
        #expect(ReleaseSubscribersStore.upsert(book: &book, raw: "Alex <alex@example.com>", defaultApps: ["Lift Crew"], today: "2026-11-26").unsubscribedSkipped == 1)
        #expect(ReleaseSubscribersStore.eligibleRecipients(in: book, app: "Lift Crew", version: "9.9.0").allSatisfy { $0.email != "alex@example.com" })
        #expect(!ReleaseSubscribersStore.reactivate(book: &book, email: "alex@example.com"))
        #expect(ReleaseSubscribersStore.forgetRemoved(book: &book, email: "alex@example.com"))
        #expect(ReleaseSubscribersStore.remove(book: &book, email: "bob@example.org", app: nil, today: "2026-11-25"))
        #expect(book.subscribers.map(\.removedAt) == ["2026-11-25"])
        #expect(ReleaseSubscribersStore.forgetRemoved(book: &book, email: "bob@example.org") && book.subscribers.isEmpty)

        // Someone on all apps, taken off one: stays on the others, and Undo puts them back as they were.
        ReleaseSubscribersStore.upsert(book: &book, raw: "cara@example.com", defaultApps: ["all"], today: "2026-11-26")
        let before = book.subscribers[0]
        #expect(ReleaseSubscribersStore.remove(book: &book, email: "cara@example.com", app: "Pulse Diary", today: "2026-11-27"))
        #expect(book.subscribers[0].isActive && !book.subscribers[0].subscribed(toApp: "pulse diary") && book.subscribers[0].subscribed(toApp: "Lift Crew"))
        #expect(!ReleaseSubscribersStore.remove(book: &book, email: "cara@example.com", app: "Pulse Diary", today: "2026-11-27"))
        ReleaseSubscribersStore.restore(book: &book, before)
        #expect(book.subscribers == [before])
        book.subscribers = []

        // Save/load round-trip with 0o600 permissions.
        ReleaseSubscribersStore.upsert(book: &book, raw: "Test <test@example.com>", defaultApps: ["Pulse Diary"], today: "2026-11-26")
        book.configs["Pulse Diary"] = ReleaseNotifyAppConfig(allowPatchUpdates: true, autoDraftOnRelease: false, customSubject: "Custom")
        book.notifiedVersions["Pulse Diary"] = "4.2.0"
        ReleaseSubscribersStore.save(book, to: fileURL)

        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let perms = attrs[.posixPermissions] as? Int
        #expect(perms == 0o600)

        let loaded = ReleaseSubscribersStore.load(fileURL)
        #expect(loaded.subscribers.count == 1)
        #expect(loaded.subscribers.first?.email == "test@example.com")
        #expect(loaded.configs["Pulse Diary"]?.allowPatchUpdates == true)
        #expect(loaded.notifiedVersions["Pulse Diary"] == "4.2.0")
    }

    @Test func patchUpdateGate() {
        #expect(ReleaseSubscribersStore.isPatchUpdate(from: "1.5.0", to: "1.5.1"))
        #expect(ReleaseSubscribersStore.isPatchUpdate(from: "1.5", to: "1.5.1"))
        #expect(!ReleaseSubscribersStore.isPatchUpdate(from: "1.5.1", to: "1.6.0"))
        #expect(!ReleaseSubscribersStore.isPatchUpdate(from: "1.6.0", to: "2.0.0"))
        #expect(!ReleaseSubscribersStore.isPatchUpdate(from: "1.5.0", to: "1.5.0"))
    }

    @Test func resumableDeliveryLedger() {
        var book = ReleaseSubscribersBook(subscribers: [
            ReleaseSubscriber(email: "alex@example.com", name: "Alex", apps: ["Pulse Diary"], addedAt: "2026-11-01"),
            ReleaseSubscriber(email: "bob@example.org", name: "Bob", apps: ["all"], addedAt: "2026-11-02"),
            ReleaseSubscriber(email: "optedout@example.com", apps: ["Pulse Diary"], addedAt: "2026-11-03", unsubscribedAt: "2026-11-10"),
            ReleaseSubscriber(email: "other@example.net", apps: ["OtherApp"], addedAt: "2026-11-04"),
        ])

        let initial = ReleaseSubscribersStore.eligibleRecipients(in: book, app: "Pulse Diary", version: "1.6.0")
        #expect(initial.map(\.email) == ["alex@example.com", "bob@example.org"])

        ReleaseSubscribersStore.recordFailure(book: &book, app: "Pulse Diary", version: "1.6.0", email: "alex@example.com", error: "421 temporary failure")
        let key16 = ReleaseSubscribersStore.deliveryKey(app: "Pulse Diary", version: "1.6.0")
        #expect(book.deliveries[key16]?.failedEmails?["alex@example.com"] == "421 temporary failure")
        #expect(ReleaseSubscribersStore.eligibleRecipients(in: book, app: "Pulse Diary", version: "1.6.0").map(\.email) == ["alex@example.com", "bob@example.org"])

        ReleaseSubscribersStore.recordSent(book: &book, app: "Pulse Diary", version: "1.6.0", email: "alex@example.com", today: "2026-11-26")
        #expect(book.deliveries[key16]?.sentEmails == ["alex@example.com"])
        #expect(book.deliveries[key16]?.failedEmails == nil)
        #expect(ReleaseSubscribersStore.eligibleRecipients(in: book, app: "Pulse Diary", version: "1.6.0").map(\.email) == ["bob@example.org"])

        // Still eligible for the next release 1.7.0.
        #expect(ReleaseSubscribersStore.eligibleRecipients(in: book, app: "Pulse Diary", version: "1.7.0").map(\.email) == ["alex@example.com", "bob@example.org"])
    }

    @Test func templateRenderAndPersonalizeBody() {
        let withNotes = ReleaseNotifyTemplate.render(
            app: "Pulse Diary",
            version: "4.2.0",
            whatsNew: "  Faster search  \n\n\n  Cleaner widgets  ",
            appStoreURL: "https://apps.apple.com/app/id123456",
            subscriberName: "Alex Rivera",
            signOff: " Sam, example.com "
        )
        #expect(withNotes.subject == "Pulse Diary 4.2.0 is now available")
        #expect(withNotes.body.hasPrefix("Hi Alex,"))
        #expect(withNotes.body.contains("What's new:\nFaster search\n\n  Cleaner widgets"))
        #expect(withNotes.body.contains("Sam, example.com"))
        #expect(withNotes.body.lowercased().contains("unsubscribe"))

        let withoutNotesNil = ReleaseNotifyTemplate.render(
            app: "Pulse Diary",
            version: "4.2.0",
            whatsNew: nil,
            appStoreURL: "https://apps.apple.com/app/id123456",
            subscriberName: nil
        )
        #expect(withoutNotesNil.body.hasPrefix("Hi,"))
        #expect(!withoutNotesNil.body.contains("What's new:"))
        #expect(!withoutNotesNil.body.contains("\n\n\n"))

        let withoutNotesWhitespace = ReleaseNotifyTemplate.render(
            app: "Pulse Diary",
            version: "4.2.0",
            whatsNew: "   \n  ",
            appStoreURL: "https://apps.apple.com/app/id123456",
            subscriberName: nil
        )
        #expect(!withoutNotesWhitespace.body.contains("What's new:"))

        #expect(ReleaseNotifyTemplate.personalizeBody(withoutNotesNil.body, subscriberName: "Alex Rivera").hasPrefix("Hi Alex,"))
        #expect(ReleaseNotifyTemplate.personalizeBody(withoutNotesNil.body, subscriberName: nil).hasPrefix("Hi,"))
        #expect(ReleaseNotifyTemplate.personalizeBody("Hi there,\nBody", subscriberName: "Alex").hasPrefix("Hi Alex,"))
        #expect(ReleaseNotifyTemplate.personalizeBody("Hi there,\nBody", subscriberName: nil).hasPrefix("Hi,"))
    }

    @Test func spamLintCatchesPolicyAndDeliverabilityIssues() {
        let clean = ReleaseNotifyTemplate.render(
            app: "Pulse Diary",
            version: "4.2.0",
            whatsNew: "Smoother sync.",
            appStoreURL: "https://apps.apple.com/app/id123456",
            signOff: "Sam, example.com"
        )
        #expect(ReleaseNotifySpamLint.problem(clean.body, subject: clean.subject) == nil)

        #expect(ReleaseNotifySpamLint.problem(clean.body + "\nGreat!!", subject: clean.subject) != nil)
        #expect(ReleaseNotifySpamLint.problem(clean.body + "\nUpdate! Try it!", subject: clean.subject) != nil)
        #expect(ReleaseNotifySpamLint.problem(clean.body + "\nhttps://bit.ly/pulse42", subject: clean.subject) != nil)
        #expect(ReleaseNotifySpamLint.problem(clean.body + "\nhttps://example.com/a\nhttps://example.org/b", subject: clean.subject) != nil)
        #expect(ReleaseNotifySpamLint.problem(clean.body + "\nACT NOW to update", subject: clean.subject) != nil)
        #expect(ReleaseNotifySpamLint.problem("Hi,\n\nPulse Diary 4.2.0 is live.", subject: clean.subject) != nil)
        #expect(ReleaseNotifySpamLint.problem(clean.body, subject: "PULSE DIARY LIVE") != nil)

        let wording = WordingRules(rules: [WordingRules.Rule(text: "clinically proven", why: "no clinical study")])
        #expect(ReleaseNotifySpamLint.problem(clean.body + "\nClinically proven calm.", subject: clean.subject, wording: wording) != nil)

        #expect(ReleaseNotifySpamLint.problem(
            "Hi,\n\nPulse Diary 4.1.9 is live.\nReply unsubscribe anytime.",
            subject: clean.subject,
            versions: ["Pulse Diary": "4.2.0"]
        ) != nil)

        // No sign-off filled in yet: the placeholder stays in the text and the note is refused.
        let unsigned = ReleaseNotifyTemplate.render(app: "Pulse Diary", version: "4.2.0", whatsNew: nil,
                                                    appStoreURL: "https://apps.apple.com/app/id123456")
        #expect(unsigned.body.contains(ReleaseNotifyTemplate.signOffToken))
        #expect(ReleaseNotifySpamLint.problem(unsigned.body, subject: unsigned.subject) == ReleaseNotifyTemplate.signOffMissing)

        // A place name is refused by the owner's own word list, never by a list in the code.
        let places = WordingRules(rules: [WordingRules.Rule(text: "based in atlantis")])
        #expect(ReleaseNotifySpamLint.problem(clean.body + "\nBuilt based in Atlantis.", subject: clean.subject, wording: places) != nil)
        #expect(ReleaseNotifySpamLint.problem(clean.body + "\nBuilt based in Atlantis.", subject: clean.subject) == nil)
    }

    @Test func mailMatchDetectsUnsubscribesBouncesIgnoresUnknownAndPreventsDoubleApply() {
        var book = ReleaseSubscribersBook(subscribers: [
            ReleaseSubscriber(email: "alex@example.com", name: "Alex", apps: ["Pulse Diary"], addedAt: "2026-11-01"),
            ReleaseSubscriber(email: "bob@example.org", name: "Bob", apps: ["Pulse Diary"], addedAt: "2026-11-01"),
            ReleaseSubscriber(email: "carol@example.net", name: "Carol", apps: ["Pulse Diary"], addedAt: "2026-11-01"),
        ])

        let mail = [
            ReplyMatch.Mail(
                id: "m-sub-unsub",
                from: "Alex <alex@example.com>",
                subject: "Unsubscribe",
                folder: "INBOX",
                day: "2026-11-26",
                text: "Thanks!"
            ),
            ReplyMatch.Mail(
                id: "m-body-unsub",
                from: "bob@example.org",
                subject: "Re: Pulse Diary 4.2.0 is now available",
                folder: "INBOX",
                day: "2026-11-26",
                text: "Please take me off this list.\n\n> On Nov 26 wrote:\n> If you'd rather not receive update notes..."
            ),
            ReplyMatch.Mail(
                id: "m-bounce",
                from: "MAILER-DAEMON@mx.example.com",
                subject: "Undelivered Mail Returned to Sender",
                folder: "INBOX",
                day: "2026-11-26",
                text: "550 5.1.1 <carol@example.net>: Recipient address rejected"
            ),
            ReplyMatch.Mail(
                id: "m-unknown",
                from: "stranger@example.com",
                subject: "Unsubscribe",
                folder: "INBOX",
                day: "2026-11-26",
                text: "unsubscribe"
            ),
            ReplyMatch.Mail(
                id: "m-sent",
                from: "alex@example.com",
                subject: "Unsubscribe",
                folder: "SENT",
                day: "2026-11-26",
                text: "unsubscribe"
            ),
        ]

        let detected = ReleaseSubscriberMailMatch.detect(mail: mail, book: book)
        #expect(detected.count == 3)
        let byMailID = Dictionary(detected.map { ($0.mailID, $0) }, uniquingKeysWith: { a, _ in a })
        #expect(byMailID["m-sub-unsub"]?.email == "alex@example.com")
        #expect(byMailID["m-sub-unsub"]?.kind == .unsubscribe)
        #expect(byMailID["m-body-unsub"]?.email == "bob@example.org")
        #expect(byMailID["m-body-unsub"]?.kind == .unsubscribe)
        #expect(byMailID["m-bounce"]?.email == "carol@example.net")
        #expect(byMailID["m-bounce"]?.kind == .bounce)

        let applied = ReleaseSubscriberMailMatch.apply(detected, to: &book)
        #expect(applied.count == 3)
        #expect(book.subscribers.allSatisfy { !$0.isActive })
        #expect(Set(book.processedMailIDs ?? []) == Set(["m-sub-unsub", "m-body-unsub", "m-bounce"]))
        #expect(book.mailActions?.count == 3)

        // Second pass with processedMailIDs prevents double-detecting/double-applying.
        let redetected = ReleaseSubscriberMailMatch.detect(mail: mail, book: book)
        #expect(redetected.isEmpty)
        let reapplied = ReleaseSubscriberMailMatch.apply(detected, to: &book)
        #expect(reapplied.isEmpty)
        #expect(book.mailActions?.count == 3)
    }

    @Test func replyInAnotherLanguageWithQuotedOptOutLineIsJudgedOnItsOwnWords() {
        // 28 Nov 2026: a subscriber replied just "unsubscribe" from a Romanian mail client; the quote header
        // ("a scris:") is not English, so the quoted opt-out line used to count as the reply (or hide it).
        let book = ReleaseSubscribersBook(subscribers: [
            ReleaseSubscriber(email: "ion@example.com", name: "Ion", apps: ["RepCounter"], addedAt: "2026-11-01"),
            ReleaseSubscriber(email: "mia@example.com", name: "Mia", apps: ["RepCounter"], addedAt: "2026-11-01"),
        ])
        let quoted = "În vin., 27 nov. 2026 la 13:33, example.com <hello@example.org> a scris:\nHi, RepCounter 3.9.2 is out.\nIf you'd rather not receive update notes, just reply \"unsubscribe\" and I'll remove you right away."
        let mail = [
            ReplyMatch.Mail(id: "m-ro-unsub", from: "Ion <ion@example.com>", subject: "RepCounter 3.9.2 is now available",
                            folder: "INBOX", day: "2026-11-29", text: "unsubscribe\n\n" + quoted),
            ReplyMatch.Mail(id: "m-ro-thanks", from: "Mia <mia@example.com>", subject: "RepCounter 3.9.2 is now available",
                            folder: "INBOX", day: "2026-11-29", text: "Mulțumesc!\n\n" + quoted),
        ]
        let found = ReleaseSubscriberMailMatch.detect(mail: mail, book: book)
        #expect(found.map(\.email) == ["ion@example.com"])
        #expect(found.first?.kind == .unsubscribe)
    }
}
