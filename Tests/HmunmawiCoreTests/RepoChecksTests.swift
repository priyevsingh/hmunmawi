import Foundation
import HmunmawiPluginKit
import HmunmawiProtocol
import Testing
@testable import HmunmawiCore

/// Failing GitHub checks on a website's repository: what the website connections read (RepoChecks) and what
/// "Watch my services" tells (RepoCheckWatch). Run listings follow GitHub's `GET /repos/{o}/{r}/actions/runs` shape.
@Suite struct RepoChecksTests {
    private func run(_ name: String, _ branch: String, _ sha: String, _ conclusion: String?, prs: [Int] = [],
                     status: String = "completed") -> String {
        let c = conclusion.map { "\"\($0)\"" } ?? "null"
        let p = prs.map { "{\"number\":\($0)}" }.joined(separator: ",")
        return """
        {"name":"\(name)","head_branch":"\(branch)","head_sha":"\(sha)","status":"\(status)","conclusion":\(c),
         "html_url":"https://github.com/o/r/actions/runs/1","pull_requests":[\(p)]}
        """
    }
    private func runs(_ items: [String]) throws -> JSONValue {
        try JSONValue.parse("{\"workflow_runs\":[" + items.joined(separator: ",") + "]}")
    }

    @Test func newestFinishedRunPerWorkflowAndBranchDecides() throws {
        let json = try runs([
            run("Site checks", "refresh/a", "bbb", "success", prs: [7]),   // newest: fixed
            run("Site checks", "refresh/a", "aaa", "failure", prs: [7]),   // older failure: ignored
            run("Site checks", "fix/b", "ccc", "failure", prs: [8]),
            run("Deploy", "main", "ddd", "failure"),
            run("Deploy", "main", "eee", "success"),
        ])
        let red = RepoChecks.red(fromRuns: json, branch: "main")
        #expect(red.map(\.branch) == ["fix/b", "main"])
        #expect(red[0].pr == 8)
        #expect(red[1].pr == nil)
        #expect(red[1].sha == "ddd")
    }

    @Test func closedPullRequestsAndOtherBranchesNeverCount() throws {
        let json = try runs([
            run("Site checks", "seo/revert", "aaa", "failure"),          // PR closed: GitHub lists no pull requests
            run("Site checks", "feature/x", "bbb", "failure"),           // no PR at all
            run("Site checks", "refresh/c", "ccc", "timed_out", prs: [9]),
            run("Site checks", "refresh/d", "ddd", "startup_failure", prs: [10]),
            run("Site checks", "refresh/e", "eee", "cancelled", prs: [11]),   // cancelled is not a failure
        ])
        #expect(RepoChecks.red(fromRuns: json, branch: "main").map(\.branch) == ["refresh/c", "refresh/d"])
    }

    @Test func aRunStillGoingLetsTheLastFinishedOneDecide() throws {
        let json = try runs([
            run("Site checks", "refresh/a", "new", nil, prs: [7], status: "in_progress"),
            run("Site checks", "refresh/a", "old", "failure", prs: [7]),
        ])
        #expect(RepoChecks.red(fromRuns: json, branch: "main").map(\.sha) == ["old"])
    }

    @Test func payloadAndSignature() {
        let r = [RepoChecks.Red(workflow: "Site checks", branch: "refresh/a", sha: "abcdef1234", pr: 7, url: "https://github.com/x")]
        let p = RepoChecks.payload(r)
        #expect(p["checks_read"] == .bool(true))
        #expect(p["checks_red"]?.array?.first?[path: "pr"]?.number == 7)
        #expect(RepoChecks.payload(nil) == ["checks_read": .bool(false)])
        #expect(RepoChecks.signature(nil) == "unread")
        #expect(RepoChecks.signature([]) == "green")
        #expect(RepoChecks.signature(r) != RepoChecks.signature([]))
    }

    @Test func parseRoundTripAndOnlyGitHubLinks() throws {
        var p = RepoChecks.payload([RepoChecks.Red(workflow: "W", branch: "b", sha: "s1", pr: 3, url: "https://evil.example/x"),
                                    RepoChecks.Red(workflow: "W", branch: "main", sha: "s2", url: "https://github.com/o/r/actions/runs/5")])
        p["project"] = .string("site")
        let c = try #require(RepoCheckWatch.parse(.object(p)))
        #expect(c.readable)
        #expect(c.reds.count == 2)
        #expect(c.reds[0].url == nil)
        #expect(c.reds[1].url == "https://github.com/o/r/actions/runs/5")
        #expect(RepoCheckWatch.parse(.object(["project": .string("site")])) == nil)   // no repository set: nothing to say
        #expect(RepoCheckWatch.parse(.object(["checks_read": .bool(false)]))?.readable == false)
    }

    @Test func toldOncePerCommitThenOnceWhenItStopsFailing() {
        let red = RepoCheckWatch.Red(workflow: "Site checks", branch: "refresh/a", sha: "abc1234567", pr: 7)
        var d = RepoCheckWatch.diff(project: "site", told: [:], readable: true, reds: [red])
        #expect(d.lines.count == 1)
        #expect(d.lines[0].contains("“Site checks” check failed on pull request #7 (refresh/a) at abc1234"))
        let again = RepoCheckWatch.diff(project: "site", told: d.marks, readable: true, reds: [red])
        #expect(again.lines.isEmpty)
        var newer = red; newer.sha = "def7654321"
        d = RepoCheckWatch.diff(project: "site", told: d.marks, readable: true, reds: [newer])
        #expect(d.lines.count == 1)                                   // a new commit that fails again is told again
        let green = RepoCheckWatch.diff(project: "site", told: d.marks, readable: true, reds: [])
        #expect(green.lines == ["✅ site: “Site checks” is no longer failing on pull request #7 (refresh/a) (fixed, merged or closed)."])
        #expect(green.marks.isEmpty)
    }

    @Test func unreadableIsToldOnceAndNeverFakesAGreen() {
        let red = RepoCheckWatch.Red(workflow: "Deploy", branch: "main", sha: "abc1234567")
        let first = RepoCheckWatch.diff(project: "site", told: [:], readable: true, reds: [red])
        let blind = RepoCheckWatch.diff(project: "site", told: first.marks, readable: false, reds: [])
        #expect(blind.lines.count == 1)
        #expect(blind.lines[0].contains("Actions: Read"))
        #expect(blind.marks["site|Deploy|main"] != nil)               // still remembered as red
        let blindAgain = RepoCheckWatch.diff(project: "site", told: blind.marks, readable: false, reds: [])
        #expect(blindAgain.lines.isEmpty)
        let back = RepoCheckWatch.diff(project: "site", told: blindAgain.marks, readable: true, reds: [red])
        #expect(back.lines.isEmpty)                                   // same commit, already told
        #expect(back.marks["site|_unread"] == nil)
    }

    @Test func projectsKeepTheirOwnMarks() {
        let a = RepoCheckWatch.diff(project: "one", told: ["two|W|main": "x|"], readable: true, reds: [])
        #expect(a.lines.isEmpty)
        #expect(a.marks.isEmpty)                                      // only this project's marks come back
    }
}
