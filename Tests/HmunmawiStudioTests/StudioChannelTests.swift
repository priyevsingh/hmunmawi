import Foundation
@testable import HmunmawiStudio
import Testing

private func video(_ id: String, _ status: String, length: String = "PT40S", width: Int = 405, height: Int = 720, uploaded: String = "2026-12-01T10:00:00Z", views: String = "7") -> String {
    "{\"id\":\"\(id)\",\"snippet\":{\"title\":\"Title \(id)\",\"publishedAt\":\"\(uploaded)\"},\"contentDetails\":{\"duration\":\"\(length)\"},\"status\":\(status),\"statistics\":{\"viewCount\":\"\(views)\"},\"player\":{\"embedWidth\":\"\(width)\",\"embedHeight\":\"\(height)\"}}"
}
private let isPublic = "{\"privacyStatus\":\"public\"}"

@Suite struct StudioChannelTests {
    @Test(arguments: [("PT40S", 40), ("PT1M5S", 65), ("PT3M", 180), ("PT1H2M", 3_720)]) func lengths(_ iso: String, _ n: Int) { #expect(YouTubeClient.seconds(iso) == n) }
    @Test(arguments: ["", "PT", "P1D", "40", "PTxS"]) func noLengths(_ iso: String) { #expect(YouTubeClient.seconds(iso) == nil) }

    @Test func whatCountsAsAShort() {
        let new = Date(timeIntervalSince1970: 1_790_000_000), old = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(YouTubeClient.isShort(seconds: 180, width: 405, height: 720, uploaded: new) && YouTubeClient.isShort(seconds: 30, width: 720, height: 720, uploaded: new))
        #expect(!YouTubeClient.isShort(seconds: 181, width: 405, height: 720, uploaded: new) && !YouTubeClient.isShort(seconds: 30, width: 1280, height: 720, uploaded: new))
        #expect(!YouTubeClient.isShort(seconds: 61, width: 405, height: 720, uploaded: old) && YouTubeClient.isShort(seconds: 60, width: 405, height: 720, uploaded: old))
        #expect(!YouTubeClient.isShort(seconds: 0, width: 405, height: 720, uploaded: new))
    }

    @Test func theRestOfTheChannelIsShownOnceAnHourWithoutItsOwn() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready()
        _ = try await s.engine.yes(try await s.engine.show(id).id); try await s.reach(id, .scheduled)
        s.youTube.s.change {
            $0.others = [video("video12345", isPublic), video("publicAAAA1", isPublic), video("wideAAAAAA1", isPublic, width: 1280), video("privateAAA1", "{\"privacyStatus\":\"private\"}"),
                         video("unlistedAA1", "{\"privacyStatus\":\"unlisted\"}"), video("laterAAAAA1", "{\"privacyStatus\":\"private\",\"publishAt\":\"2027-01-20T10:00:00Z\"}")].joined(separator: ",")
        }
        let all = await s.engine.elsewhere()
        #expect(all.map(\.id) == ["publicAAAA1", "laterAAAAA1"])
        #expect(all.first?.views == 7 && all.last?.isPublic == false && all.last?.views == nil)
        let asked = s.youTube.s.now.requests.count
        #expect(await s.engine.elsewhere().count == 2)
        #expect(s.youTube.s.now.requests.count == asked)
        // A problem leaves the last answer.
        s.clock.change { $0 += 4_000 }; s.youTube.s.change { $0.offline = true }
        #expect(await s.engine.elsewhere().count == 2)
        // Its time came since: public, without another question.
        s.clock.change { $0 = Date(timeIntervalSince1970: 1_900_000_000) }
        #expect(await s.engine.elsewhere(ask: false).allSatisfy(\.isPublic))
    }

    @Test func emptyDaysOfThePlan() {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let now = c.date(from: .init(year: 2027, month: 1, day: 4, hour: 9))!   // a Monday
        func day(_ n: Int, _ h: Int) -> Date { c.date(from: .init(year: 2027, month: 1, day: n, hour: h))! }
        let plan = PostingPlan(days: [3, 6], minute: 19 * 60)
        #expect(plan.empty(after: now, scheduled: [], calendar: c) == [day(5, 19), day(8, 19)])
        #expect(plan.empty(after: now, scheduled: [day(5, 11)], calendar: c) == [day(8, 19)])
        #expect(plan.empty(after: now, scheduled: [day(5, 19), day(8, 19)], calendar: c).isEmpty)
        // Too late for today: today isn't a gap any more.
        #expect(plan.empty(after: day(5, 20), scheduled: [], calendar: c) == [day(8, 19)])
        #expect(PostingPlan(days: [], minute: 0).empty(after: now, scheduled: [], calendar: c).isEmpty)
    }

    @Test func noWarningWhileTheChannelIsUnknown() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        s.youTube.s.change { $0.offline = true }
        #expect(await s.engine.emptyDays() == nil)
        s.youTube.s.change { $0.offline = false }
        #expect(try #require(await s.engine.emptyDays()).count >= 7 - 1)
    }

    @Test func theRelatedVideoIsAskedForOnce() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready()
        await #expect(throws: StudioError.self) { try await s.engine.relatedDone(id) }
        _ = try await s.engine.yes(try await s.engine.show(id).id); try await s.reach(id, .scheduled)
        #expect(try await s.engine.relatedDone(id).related == true)
        #expect(try await s.reopened().short(id).related == true)
    }
}

@Suite struct StudioRescheduleTests {
    private func scheduled(_ rights: Bool = true) async throws -> (Studio, String) {
        let s = try Studio(); try await s.engine.open()
        if rights { s.youTube.s.change { $0.scope += " " + YouTubeClient.changing } }
        let id = try await s.ready()
        _ = try await s.engine.yes(try await s.engine.show(id).id); try await s.reach(id, .scheduled)
        for _ in 0..<500 where s.youTube.s.now.covers == 0 { try await Task.sleep(for: .milliseconds(2)) }
        return (s, id)
    }
    private func body(_ d: Data?) throws -> [String: Any] { let d = try #require(d); return try #require(try JSONSerialization.jsonObject(with: d) as? [String: Any]) }

    @Test func anotherTimeSendsBackWhatYouTubeWouldClear() async throws {
        let (s, id) = try await scheduled(); defer { s.clean() }
        let old = try await s.engine.short(id), at = s.clock.now.addingTimeInterval(400_000)
        let new = try await s.engine.reschedule(id, at: at, title: old.title, about: old.about)
        #expect(new.publicAt == at && new.upload?.approval.publicAt == at && new.state == .scheduled)
        let sent = try body(s.youTube.s.now.changed.last), status = try #require(sent["status"] as? [String: Any])
        #expect(sent["snippet"] == nil && status["embeddable"] as? Bool == false && status["license"] as? String == "youtube")
        #expect(status["publicStatsViewable"] as? Bool == true && status["privacyStatus"] as? String == "private" && status["containsSyntheticMedia"] as? Bool == true)
        #expect(try await s.engine.onYouTube(id).differences.isEmpty)
    }

    /// The mark goes along as the owner chose it at the Yes; one that was added on YouTube stays.
    @Test(arguments: [nil, false, true]) func anOwnVideoKeepsItsMark(_ there: Bool?) async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        s.youTube.s.change { $0.scope += " " + YouTubeClient.changing; $0.mark = there }
        let id = try await s.engine.own(app: "Example", title: "My walk", file: s.file("me.mov", "clip own"), aiMade: false).id
        _ = try await s.engine.useClips(id, s.engine.short(id).clips.compactMap { $0?.picture }); try await s.reach(id, .ready)
        _ = try await s.engine.yes(s.look(id).id); try await s.reach(id, .scheduled)
        _ = try await s.engine.unschedule(id)
        let status = try #require(body(s.youTube.s.now.changed.last)["status"] as? [String: Any])
        #expect(status["containsSyntheticMedia"] as? Bool == (there == true))
    }

    @Test func anotherTitleKeepsTagsAndCategory() async throws {
        let (s, id) = try await scheduled(); defer { s.clean() }
        let new = try await s.engine.reschedule(id, at: s.clock.now.addingTimeInterval(400_000), title: "Better", about: "Text")
        #expect(new.title == "Better" && new.about == "Text" && new.upload?.approval.title == "Better")
        let snippet = try #require(body(s.youTube.s.now.changed.last)["snippet"] as? [String: Any])
        #expect(snippet["categoryId"] as? String == "28" && snippet["tags"] as? [String] == ["kept"] && snippet["description"] as? String == "Text")
    }

    @Test func offTheScheduleIsNeverPublicNorSentAgain() async throws {
        let (s, id) = try await scheduled(); defer { s.clean() }
        let off = try await s.engine.unschedule(id)
        #expect(off.held == true && off.publicAt == nil && off.state == .scheduled)
        let status = try #require(body(s.youTube.s.now.changed.last)["status"] as? [String: Any])
        #expect(status["publishAt"] == nil && status["privacyStatus"] as? String == "private")
        #expect(try await s.engine.onYouTube(id).differences.isEmpty)
        s.clock.change { $0 += 100 * 86_400 }
        let e = try await s.reopened(), row = try #require(await e.rows().first { $0.id == id })
        #expect(row.state == .scheduled && row.publicAt == nil)
        await #expect(throws: (any Error).self) { _ = try await e.show(id) }
        #expect(s.youTube.s.now.videos == 1)
        // It can go back on the schedule, or off the list.
        #expect(try await e.reschedule(id, at: s.clock.now.addingTimeInterval(90_000), title: off.title, about: off.about).held == nil)
        _ = try await e.unschedule(id)
        try await e.removeFromList(id)
        #expect(await e.rows().first { $0.id == id } == nil)
    }

    @Test func aLostAnswerIsSettledByLooking() async throws {
        let (s, id) = try await scheduled(); defer { s.clean() }
        let old = try await s.engine.short(id), at = s.clock.now.addingTimeInterval(400_000)
        s.youTube.s.change { $0.change = "lost" }
        #expect(try await s.engine.reschedule(id, at: at, title: old.title, about: old.about).publicAt == at)
        // It says yes but did nothing, or says no: here nothing changes either.
        for how in ["deaf", "no"] {
            s.youTube.s.change { $0.change = how }
            await #expect(throws: (any Error).self) { _ = try await s.engine.unschedule(id) }
            await #expect(throws: (any Error).self) { _ = try await s.engine.reschedule(id, at: at + 90_000, title: old.title, about: old.about) }
            #expect(try await s.engine.short(id).publicAt == at)
        }
    }

    /// The app ends, or the network goes, between the change and the look: YouTube decides, never the old time.
    @Test func aChangeCutOffIsSettledByYouTube() async throws {
        let (s, id) = try await scheduled(); defer { s.clean() }
        s.youTube.s.change { $0.change = "gone" }
        await #expect(throws: (any Error).self) { _ = try await s.engine.unschedule(id) }
        #expect(try await s.engine.short(id).unsettled == true)
        s.clock.change { $0 += 30 * 86_400 }
        let e = try await s.reopened()
        #expect(await e.rows().first { $0.id == id }?.state == .scheduled)
        s.youTube.s.change { $0.offline = false; $0.change = "" }
        await e.settleChanges()
        let now = try await e.short(id)
        #expect(now.unsettled == nil && now.held == true && now.state == .scheduled)
    }

    /// An older row (a restored database) never makes a Short public that its own file knows as taken off.
    @Test func anOlderRowIsNotBelieved() async throws {
        let (s, id) = try await scheduled(); defer { s.clean() }
        try await s.settle(); let old = try #require(try await s.index.rows().first { $0.id == id })
        _ = try await s.engine.unschedule(id); try await s.settle(); try await s.index.put(old)
        s.clock.change { $0 += 30 * 86_400 }
        #expect(await (try s.reopened()).rows().first { $0.id == id }?.state == .scheduled)
    }

    @Test func aLostTextIsNoticed() async throws {
        let (s, id) = try await scheduled(); defer { s.clean() }
        let old = try await s.engine.short(id); s.youTube.s.change { $0.change = "deaf" }
        await #expect(throws: (any Error).self) { _ = try await s.engine.reschedule(id, at: old.publicAt!, title: old.title, about: "Another text") }
        #expect(try await s.engine.short(id).about != "Another text")
    }

    @Test func neverWithoutTheRightNorNearItsTime() async throws {
        let (s, id) = try await scheduled(false); defer { s.clean() }
        #expect(await s.engine.mayChange() == false)
        await #expect(throws: StudioError.self) { _ = try await s.engine.unschedule(id) }
        #expect(s.youTube.s.now.changed.isEmpty)
        let (t, other) = try await scheduled(); defer { t.clean() }
        let old = try await t.engine.short(other)
        await #expect(throws: StudioError.self) { _ = try await t.engine.reschedule(other, at: t.clock.now + 60, title: old.title, about: old.about) }
        await #expect(throws: StudioError.self) { _ = try await t.engine.reschedule(other, at: t.clock.now + 90_000, title: "neverword", about: old.about) }
        t.clock.change { $0 = old.publicAt! - 120 }
        await #expect(throws: (any Error).self) { _ = try await t.engine.unschedule(other) }
        t.clock.change { $0 = old.publicAt! - 9_000 }; t.youTube.s.change { $0.privacy = "public"; $0.publishAt = "" }
        await #expect(throws: (any Error).self) { _ = try await t.engine.unschedule(other) }
        #expect(t.youTube.s.now.changed.isEmpty)
    }
}

@Suite struct StudioOwnTests {
    @Test(arguments: [true, false]) func anOwnVideoGoesOutWithTheMarkTheOwnerChose(_ ai: Bool) async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let made = try await s.engine.own(app: "Example", title: "My walk", file: s.file("me.mov", "clip own"), aiMade: ai)
        #expect(made.state == .clips && made.own == true && made.about.hasPrefix("Made with AI") == ai && made.warnings.isEmpty)
        _ = try await s.engine.useClips(made.id, made.clips.compactMap { $0?.picture }); try await s.reach(made.id, .ready)
        let short = try await s.engine.short(made.id)
        #expect(short.lines.map(\.text) == ["hi"])   // what was heard
        #expect(await s.engine.rows().first { $0.id == made.id }?.kind == ShortKind.ownKey)
        let shown = try await s.engine.show(made.id)
        #expect(shown.approval.aiMark == ai)
        s.youTube.s.change { $0.aiMark = ai }
        _ = try await s.engine.yes(shown.id); try await s.reach(made.id, .scheduled)
        #expect(s.youTube.s.now.body["ai"] == (ai ? "1" : "0"))
        #expect(try await s.engine.short(made.id).note == nil)
    }

    @Test func correctedWordsFinishItAgain() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let made = try await s.engine.own(app: "Example", title: "My walk", file: s.file("me.mp4", "clip own"), aiMade: false)
        _ = try await s.engine.useClips(made.id, made.clips.compactMap { $0?.picture }); try await s.reach(made.id, .ready)
        let runs = s.helper.runs.now
        #expect(try await s.engine.setWords(made.id, "hi").state == .ready && s.helper.runs.now == runs)
        #expect(try await s.engine.setWords(made.id, "Hi there").state == .finishing)
        try await s.reach(made.id, .ready)
        #expect(try await s.engine.short(made.id).lines[0].text == "Hi there" && s.helper.runs.now == runs + 1)
        await #expect(throws: StudioError.self) { _ = try await s.engine.setWords(made.id, "neverword") }
        // What belongs to a presenter isn't possible here.
        await #expect(throws: StudioError.self) { _ = try await s.engine.backToIdea(made.id) }
        await #expect(throws: StudioError.self) { _ = try await s.engine.redoClip(made.id, 0) }
    }

    /// Three minutes of speech are more than a presenter's line may have: it can still be finished a second time.
    @Test func aLongSpeechCanBeFinishedAgain() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        s.helper.heard.change { $0 = String(repeating: "word ", count: 500) }
        let made = try await s.engine.own(app: "Example", title: "My walk", file: s.file("me.mp4", "clip own"), aiMade: false)
        _ = try await s.engine.useClips(made.id, made.clips.compactMap { $0?.picture }); try await s.reach(made.id, .ready)
        let words = try await s.engine.short(made.id).lines[0].text
        #expect(words.count > 2_000)
        _ = try await s.engine.setWords(made.id, words + " more"); try await s.reach(made.id, .ready)
        // A presenter's line keeps its limit.
        let folder = StudioFolder(try #require(await s.engine.folder(made.id)))
        try JSONEncoder().encode(StudioProject(clips: [.init(file: "a.mp4", line: words)], end: nil, language: "en-US")).write(to: folder.url.appending(path: StudioFolder.projectName))
        #expect(throws: StudioError.self) { _ = try folder.project() }
    }

    @Test func noCaptionsAndTheOtherAnswerAboutAI() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let made = try await s.engine.own(app: "Example", title: "My walk", file: s.file("me.mp4", "clip own"), aiMade: false)
        _ = try await s.engine.useClips(made.id, made.clips.compactMap { $0?.picture }); try await s.reach(made.id, .ready)
        _ = try await s.engine.setWords(made.id, ""); try await s.reach(made.id, .ready)
        #expect(try await s.engine.short(made.id).lines[0].text == "")
        #expect(try await s.engine.setAIMade(made.id, true).about.hasPrefix("Made with AI"))
        #expect(try await s.look(made.id).approval.aiMark)
        #expect(await s.engine.rows().first { $0.id == made.id }?.opening == nil)
        let presenter = try await s.ready()
        await #expect(throws: StudioError.self) { _ = try await s.engine.setAIMade(presenter, false) }
    }

    /// Quit while the video was being checked: its copy goes at the next start, and nothing else does.
    @Test func aCutOffImportIsClearedAway() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let idea = try await s.idea(), half = try await s.engine.new(app: "Example", topic: "Half", look: "", script: nil).id
        let folder = try #require(await s.engine.folder(half))
        var short = try ShortFile.read(folder); short.own = true; try ShortFile.write(short, folder)
        try await s.settle(); var row = try #require(try await s.index.rows().first { $0.id == half }); row.kind = ShortKind.ownKey; try await s.index.put(row)
        #expect(await (try s.reopened()).rows().map(\.id) == [idea])
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func aRefusedVideoLeavesNothing() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let bad = try s.file("me.mp4", "bad"), words = try s.file("me.txt", "clip")
        await #expect(throws: StudioError.self) { _ = try await s.engine.own(app: "Example", title: "My walk", file: bad, aiMade: false) }
        await #expect(throws: StudioError.self) { _ = try await s.engine.own(app: "Example", title: "My walk", file: words, aiMade: false) }
        #expect(await s.engine.rows().isEmpty)
        #expect((try? FileManager.default.contentsOfDirectory(atPath: s.root.appending(path: "Shorts").path).filter { !$0.hasPrefix(".") }) ?? [] == [])
        #expect(FileManager.default.fileExists(atPath: bad.path))
    }
}

@Suite struct StudioLearningTests {
    private func rows(_ n: Int, _ watched: (Int) -> Double, kind: (Int) -> String = { $0 % 2 == 0 ? "problem" : "talk" }) -> [ShortRow] {
        (0..<n).map { i in
            var r = ShortRow(id: "s\(i)", folder: "", state: .public, title: "T\(i)", app: "Pulse", updated: .now); r.kind = kind(i); r.watched = watched(i); r.opening = "Look at this"; r.views = 100
            r.publicAt = Date(timeIntervalSince1970: 1_790_000_000 + Double(i) * 86_400); return r
        }
    }
    @Test func nothingBeforeTwentyAndNothingWithoutADifference() {
        #expect(StudioLearning.findings(rows(19) { $0 % 2 == 0 ? 80 : 40 }).isEmpty)
        #expect(StudioLearning.findings(rows(30) { _ in 60 }).isEmpty)
        #expect(StudioLearning.findings(rows(30) { $0 % 2 == 0 ? 62 : 60 }).isEmpty)
    }
    @Test func aClearDifferenceIsSaidWithItsNumbers() {
        let f = StudioLearning.findings(rows(24) { ($0 % 2 == 0 ? 75 : 50) + Double($0 % 3) })
        #expect(f.count == 1 && f[0].text.contains("76% against 51%") && f[0].text.contains("12 and 12"))
    }
    /// Random numbers must hardly ever look like a finding.
    @Test func luckIsSeldomShown() {
        var g = StudioVarietyTests.Fixed(n: 7), shown = 0
        for _ in 0..<400 {
            let v = (0..<24).map { _ in Double.random(in: 30...90, using: &g) }
            if !StudioLearning.findings(rows(24, { v[$0] })).isEmpty { shown += 1 }
        }
        #expect(shown <= 32)
    }
    @Test func fewViewsDontCount() { #expect(StudioLearning.counted(rows(24) { _ in 50 }.map { var r = $0; r.views = 3; return r }).isEmpty) }
    /// A group of a few is luck.
    @Test func smallGroupsStayQuiet() { #expect(StudioLearning.findings(rows(24, { $0 < 3 ? 99 : 50 }, kind: { $0 < 3 ? "problem" : "talk" })).isEmpty) }
    @Test func theMiddle() { #expect(StudioLearning.median([3, 1, 2]) == 2 && StudioLearning.median([4, 1, 2, 3]) == 2.5 && StudioLearning.median([]) == 0) }
}
