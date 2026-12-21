import Foundation

/// Reading your own X numbers from your signed-in X page (no paid X API, no key): the JavaScript that reads the posts
/// X's own page drew on screen, and the X file built from them (docs/X-FILE.md). Pure.
public enum XNative {
    /// X handles: 1-15 letters, digits or underscores (no @).
    public static func validHandle(_ h: String) -> String? {
        let t = h.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "@", with: "")
        return t.wholeMatch(of: /[A-Za-z0-9_]{1,15}/) != nil ? t : nil
    }

    /// Reads the posts on the page X drew (read-only; no requests, no clicks). X's page no longer exposes its internal
    /// data store (Dec 2026: no `#react-root`, no `data-testid`), so this reads what is on screen: each post's
    /// engagement row ("8 replies, 1 repost, 590 views"), its text, its author and its id; the post time comes from
    /// the id itself (X ids are time-ordered). What it has seen stays in `window.__hmPosts`, so repeated calls on one
    /// page add up. A page in a background tab only draws its first posts; `merge` keeps older ones from the last read.
    /// `scanFunction` defines `hmScan(acc)`; `XSafariFinds.searchJS` uses it too.
    static let scanFunction = #"""
    function hmNum(s){var m=/([\d.,]+)\s*([KkMm]?)/.exec(s||''); if(!m) return 0; var n=parseFloat(m[1].replace(/,/g,'')); if(isNaN(n)) return 0; return Math.round(n*({k:1e3,m:1e6}[m[2].toLowerCase()]||1));}
    function hmWhen(id){try{return new Date(Number((BigInt(id)>>22n)+1288834974657n)).toISOString();}catch(e){return null;}}
    function hmArtTitle(link){
      var leaves=[];
      Array.prototype.forEach.call(link.querySelectorAll('span,div'),function(el){
        if(el.children.length!==0) return;
        var t=(el.innerText||'').replace(/\s+/g,' ').trim();
        if(t && t!=='Article') leaves.push(t);
      });
      return leaves[0]||null;
    }
    function hmOwnText(box,who){
      var langs=Array.prototype.filter.call(box.querySelectorAll('[lang]'),function(el){
        return el.closest('article')===box && (el.innerText||'').trim()!=='Show more';
      }).map(function(el){return (el.innerText||'').trim();}).filter(Boolean);
      if(langs.length) return langs.join('\n').slice(0,600);
      var out=[];
      Array.prototype.forEach.call(box.querySelectorAll('span,div,a'),function(el){
        if(el.closest('article')!==box || el.children.length!==0) return;
        if(el.closest('[role=group]')) return;
        var a=el.closest('a[href]');
        if(a){
          var h=a.getAttribute('href')||'';
          if(h==='/'+(who||'') || /^\/[A-Za-z0-9_]{1,15}\/status\/\d+(\/analytics)?$/.test(h)) return;
        }
        var t=(el.innerText||'').replace(/\s+/g,' ').trim();
        if(!t || t==='Pinned' || t==='Show more' || /^window\.__xClientTextFormatters/.test(t)) return;
        if(out.indexOf(t)<0) out.push(t);
      });
      return out.join(' ').slice(0,600);
    }
    function hmScan(acc){
      Array.prototype.forEach.call(document.querySelectorAll('[role=group][aria-label]'),function(g){
        var lab=g.getAttribute('aria-label')||''; if(!/\b(views?|repl(y|ies)|likes?|reposts?|bookmarks?)\b/i.test(lab)) return;
        var box=g.closest('article'), id=null, who=null;
        if(box){
          if(g.parentElement && g.parentElement.closest('article')!==box) return;
          var a=Array.prototype.find.call(box.querySelectorAll('a[href*="/status/"]'),function(x){
            return x.closest('article')===box && /^\/[A-Za-z0-9_]{1,15}\/status\/\d+$/.test(x.getAttribute('href'));
          });
          if(a){var m=/^\/([A-Za-z0-9_]{1,15})\/status\/(\d+)$/.exec(a.getAttribute('href')); who=m[1]; id=m[2];}
        } else {
          box=g;
          for(var i=0;i<14&&box.parentElement;i++){
            box=box.parentElement;
            if(box.querySelectorAll('[role=group][aria-label]').length>1){box=null;break;}
            var a2=Array.prototype.find.call(box.querySelectorAll('a[href*="/status/"]'),function(x){return /^\/[A-Za-z0-9_]{1,15}\/status\/\d+$/.test(x.getAttribute('href'));});
            if(a2){var m2=/^\/([A-Za-z0-9_]{1,15})\/status\/(\d+)$/.exec(a2.getAttribute('href')); who=m2[1]; id=m2[2]; break;}
          }
        }
        if(!box||!id) return;
        var full=box.innerText||'';
        var ownText=hmOwnText(box,who);
        var artTitle=null;
        Array.prototype.forEach.call(box.querySelectorAll('a[href*="/status/"]'),function(lnk){
          if(artTitle) return;
          if(!/^Article/i.test((lnk.innerText||'').trim())) return;
          if(lnk.closest('article')===box) artTitle=hmArtTitle(lnk);
        });
        if(!ownText){
          var anyArt=Array.prototype.find.call(box.querySelectorAll('a[href*="/status/"]'),function(lnk){return /^Article/i.test((lnk.innerText||'').trim());});
          if(anyArt) ownText=hmArtTitle(anyArt)||'';
        }
        var rep=/Replying to\s+@?([A-Za-z0-9_]{1,15})/i.exec(full);
        var replyTo=rep?rep[1]:null;
        var li=box.closest('li');
        var hasPrevArt=false;
        if(!replyTo && li){
          var prevArts=Array.prototype.slice.call(li.querySelectorAll('article'));
          var idx=prevArts.indexOf(box);
          for(var j=idx-1;j>=0;j--){
            if(prevArts[j].contains(box) || box.contains(prevArts[j])) continue;
            hasPrevArt=true;
            var pa=Array.prototype.find.call(prevArts[j].querySelectorAll('a[href^="/"]'),function(x){
              return x.closest('article')===prevArts[j] && /^\/[A-Za-z0-9_]{1,15}$/.test(x.getAttribute('href')||'');
            });
            if(pa){replyTo=pa.getAttribute('href').slice(1); break;}
          }
        }
        if(!replyTo){
          var lead=/^\s*@([A-Za-z0-9_]{1,15})\b/.exec(ownText);
          if(lead) replyTo=lead[1];
        }
        var isPinned=Array.prototype.some.call(box.querySelectorAll('span'),function(s){
          return s.closest('article')===box && (s.innerText||'').trim()==='Pinned';
        }) || /(^|\n)\s*Pinned\s*(\n|$)/i.test(full);
        var c={replies:0,reposts:0,likes:0,bookmarks:0,views:0};
        // Tier 1: URL-anchored analytics link (/status/<id>/analytics)
        var anLinks=Array.prototype.filter.call(box.querySelectorAll('a[href*="/analytics"]'),function(lnk){
          var h=lnk.getAttribute('href')||'';
          return h.indexOf('/status/'+id+'/analytics')>=0;
        });
        anLinks.forEach(function(lnk){
          var txt=(lnk.getAttribute('aria-label')||'')+' '+(lnk.innerText||'');
          var vm=/([\d.,]+\s*[KkMm]?)\s*(?:views?|impressions?)/i.exec(txt)||/^\s*([\d.,]+\s*[KkMm]?)\s*$/.exec((lnk.innerText||'').trim());
          if(vm && c.views===0) c.views=hmNum(vm[1]);
        });
        // Tier 2: per-control aria-label scan inside the action bar
        if(g){
          Array.prototype.forEach.call(g.querySelectorAll('a[aria-label], button[aria-label]'),function(el){
            var al=el.getAttribute('aria-label')||'';
            var m=/([\d.,]+\s*[KkMm]?)\s+(views?|impressions?|repl(?:y|ies)|reposts?|retweets?|likes?|bookmarks?)/i.exec(al);
            if(!m) return;
            var v=hmNum(m[1]), w=m[2].toLowerCase();
            if(w.indexOf('view')===0||w.indexOf('impression')===0){if(v>c.views) c.views=v;}
            else if(w.indexOf('repl')===0){if(v>c.replies) c.replies=v;}
            else if(w.indexOf('repost')===0||w.indexOf('retweet')===0){if(v>c.reposts) c.reposts=v;}
            else if(w.indexOf('like')===0){if(v>c.likes) c.likes=v;}
            else if(w.indexOf('bookmark')===0){if(v>c.bookmarks) c.bookmarks=v;}
          });
        }
        // Tier 3: combined [role=group][aria-label] summary
        lab.split(',').forEach(function(p){var m=/^\s*([\d.,]+[KkMm]?)\s+([A-Za-z]+)/.exec(p); if(!m) return; var w=m[2].toLowerCase();
          if(w.indexOf('repl')===0) c.replies=Math.max(c.replies,hmNum(m[1])); else if(w.indexOf('repost')===0||w.indexOf('retweet')===0) c.reposts=Math.max(c.reposts,hmNum(m[1])); else if(w.indexOf('like')===0) c.likes=Math.max(c.likes,hmNum(m[1]));
          else if(w.indexOf('bookmark')===0) c.bookmarks=Math.max(c.bookmarks,hmNum(m[1])); else if(w.indexOf('view')===0||w.indexOf('impression')===0) c.views=Math.max(c.views,hmNum(m[1]));});
        acc[id]={id:id,author:who,created_at:hmWhen(id),text:ownText,reply:!!(rep||hasPrevArt),reply_to:replyTo,
          article:artTitle?artTitle.slice(0,200):null,views:c.views,likes:c.likes,replies:c.replies,reposts:c.reposts,quotes:0,bookmarks:c.bookmarks,
          pinned:isPinned};
      });
    }
    """#

    /// Your own posts, your follower and following counts, as JSON (the shape `parse` reads).
    public static func storeJS(handle: String) -> String {
        """
        (function(){
          var ME='\(handle.lowercased())';
          var acc=window.__hmPosts=window.__hmPosts||{};
          \(scanFunction)
          hmScan(acc);
          function stat(sel,re){var a=document.querySelector(sel); var m=a&&re.exec(a.innerText||''); return m?hmNum(m[1]+m[2]):null;}
          var fol=stat('a[href$="/verified_followers"], a[href$="/followers"]',/([\\d.,]+)\\s*([KkMm]?)\\s*Followers/i);
          var fing=stat('a[href$="/following"]',/([\\d.,]+)\\s*([KkMm]?)\\s*Following/i);
          if(/^\\/(i\\/flow|login)/.test(location.pathname.toLowerCase())) return JSON.stringify({error:'signed out or wrong account'});
          var list=Object.keys(acc).map(function(k){return acc[k];}).filter(function(p){return (p.author||'').toLowerCase()===ME;});
          if(!list.length){
            if(/\\/articles$/i.test(location.pathname) && document.querySelectorAll('nav a, a[role=tab]').length && (document.body.innerText||'').length>200){
              return JSON.stringify({followers:fol,following:fing,pinned:null,pinned_ids:[],count:0,tweets:[],empty:true});
            }
            return JSON.stringify({error:'still loading', count:0});
          }
          var pins=list.filter(function(p){return p.pinned;}).map(function(p){return p.id;});
          return JSON.stringify({followers:fol,following:fing,pinned:pins[0]||null,pinned_ids:pins,count:list.length,
            tweets:list.map(function(p){var q=Object.assign({},p); delete q.pinned; delete q.author; return q;})});
        })()
        """
    }

    public struct Post: Codable, Equatable, Sendable {
        public var type: String, text: String, url: String, created_at: String
        public var impressions: Int, likes: Int, replies: Int, reposts: Int, quotes: Int, bookmarks: Int
        /// Who a reply answered (handle, no @) and an X Article's title; nil when not a reply / not an article.
        public var replyTo: String? = nil, article: String? = nil
    }
    public struct AnalyticsSummary: Codable, Equatable, Sendable {
        public var impressions: Int
        public var engagements: Int
        public var engagementRate: Double?
        public var likes: Int
        public var replies: Int
        public var reposts: Int
        public var bookmarks: Int
        public var followers: Int?
        public init(impressions: Int, engagements: Int, engagementRate: Double?, likes: Int, replies: Int, reposts: Int, bookmarks: Int, followers: Int? = nil) {
            self.impressions = impressions; self.engagements = engagements; self.engagementRate = engagementRate
            self.likes = likes; self.replies = replies; self.reposts = reposts; self.bookmarks = bookmarks; self.followers = followers
        }
    }

    /// Reads X's Account Overview (x.com/i/account_analytics, default 7D tab) semantic text (zero fragile locators).
    public static let analyticsJS: String = #"""
    (function(){
      if(/^\/(i\/flow|login)/.test(location.pathname.toLowerCase())) return JSON.stringify({error:'signed out'});
      var text=(document.body && document.body.innerText) ? document.body.innerText.slice(0,8000) : '';
      return JSON.stringify({url:location.href, text:text});
    })()
    """#

    /// Parses the JSON returned by `analyticsJS`. Returns nil if "Impressions" is absent (e.g. Free X / upsell page).
    public static func parseAnalytics(_ json: String) -> AnalyticsSummary? {
        guard let d = json.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              o["error"] == nil,
              let text = o["text"] as? String else { return nil }
        return parseAnalyticsText(text)
    }

    public static func parseAnalyticsText(_ text: String) -> AnalyticsSummary? {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }
        func num(_ s: String) -> Int? {
            guard let m = s.firstMatch(of: /([\d.,]+)\s*([KkMm]?)/),
                  let n = Double(String(m.1).replacingOccurrences(of: ",", with: "")) else { return nil }
            let mult: Double = switch String(m.2).lowercased() { case "k": 1_000; case "m": 1_000_000; default: 1 }
            return Int((n * mult).rounded())
        }
        func after(_ label: String, start: Int = 0) -> String? {
            let low = label.lowercased()
            for i in start..<lines.count where lines[i].lowercased() == low && i + 1 < lines.count {
                return lines[i + 1]
            }
            return nil
        }
        guard let imprIdx = lines.firstIndex(where: { $0.lowercased() == "impressions" }),
              imprIdx + 1 < lines.count,
              let impr = num(lines[imprIdx + 1]) else { return nil }
        var rate: Double?
        if let rawRate = after("Engagement rate", start: imprIdx),
           let m = rawRate.firstMatch(of: /([\d.,]+)\s*%/),
           let v = Double(String(m.1).replacingOccurrences(of: ",", with: "")) {
            rate = (v / 100.0 * 10000).rounded() / 10000
        }
        let replies = after("Replies", start: imprIdx).flatMap(num) ?? 0
        let likes = after("Likes", start: imprIdx).flatMap(num) ?? 0
        let reposts = after("Reposts", start: imprIdx).flatMap(num) ?? 0
        let bookmarks = after("Bookmarks", start: imprIdx).flatMap(num) ?? 0
        let engagements = after("Engagements", start: imprIdx).flatMap(num) ?? (likes + replies + reposts + bookmarks)
        if rate == nil && impr > 0 {
            rate = (Double(engagements) / Double(impr) * 10000).rounded() / 10000
        }
        var followers: Int?
        for (i, ln) in lines.enumerated() where ln.lowercased() == "verified followers" || ln.lowercased() == "active followers" {
            let upper = min(lines.count, i + 18)
            for nxt in lines[(i + 1)..<upper] {
                if let m = nxt.wholeMatch(of: /\/\s*([\d.,]+\s*[KkMm]?)/) {
                    followers = num(String(m.1))
                    break
                }
            }
            if followers != nil { break }
        }
        return AnalyticsSummary(impressions: impr, engagements: engagements, engagementRate: rate,
                                likes: likes, replies: replies, reposts: reposts, bookmarks: bookmarks, followers: followers)
    }

    /// Physics check for per-post view counts: false if >= 50% of engaged posts report 0 views (>= 2 engaged)
    /// or total impressions > 0 is less than total engagements.
    public static func viewsReliable(_ posts: [Post]) -> Bool {
        let engaged = posts.filter { ($0.likes + $0.replies + $0.reposts + $0.quotes + $0.bookmarks) > 0 }
        if engaged.count >= 2 {
            let zeros = engaged.filter { $0.impressions == 0 }.count
            if Double(zeros) / Double(engaged.count) >= 0.5 { return false }
        }
        let totalImpr = posts.reduce(0) { $0 + $1.impressions }
        var totalEng = 0
        for p in posts { totalEng += p.likes + p.replies + p.reposts + p.quotes + p.bookmarks }
        if totalImpr > 0 && totalImpr < totalEng { return false }
        return true
    }

    public struct Read: Equatable, Sendable {
        public var followers: Int?; public var following: Int?; public var posts: [Post]
        /// The id of your pinned post, when X's page has one.
        public var pinned: String?
        /// All pinned post/article ids reported by X's page, in order.
        public var pinnedIDs: [String]
        /// Optional official 7D totals from x.com/i/account_analytics (X Plus/Premium).
        public var analytics: AnalyticsSummary?
        public init(followers: Int?, following: Int?, posts: [Post], pinned: String? = nil, pinnedIDs: [String]? = nil, analytics: AnalyticsSummary? = nil) {
            self.followers = followers; self.following = following; self.posts = posts; self.pinned = pinned
            self.pinnedIDs = pinnedIDs ?? (pinned.map { [$0] } ?? [])
            self.analytics = analytics
        }
    }

    /// The store's answer -> your posts. Throws a readable reason when the page wasn't ready or you're signed out.
    public static func parse(_ json: String, handle: String) throws -> Read {
        guard let d = json.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            throw Problem("X didn't answer (is Safari's \"Allow JavaScript from Apple Events\" on?)")
        }
        if let e = o["error"] as? String { throw Problem(e) }
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime]
        let legacy = DateFormatter(); legacy.locale = Locale(identifier: "en_US_POSIX"); legacy.dateFormat = "EEE MMM dd HH:mm:ss Z yyyy"
        func int(_ v: Any?) -> Int { (v as? Int) ?? Int((v as? String) ?? "") ?? Int((v as? Double) ?? 0) }
        let posts: [Post] = ((o["tweets"] as? [[String: Any]]) ?? []).compactMap { t in
            guard let id = t["id"] as? String, id.allSatisfy(\.isNumber) else { return nil }
            let raw = (t["created_at"] as? String) ?? ""
            let frac = ISO8601DateFormatter(); frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let when = iso.date(from: raw) ?? frac.date(from: raw) ?? legacy.date(from: raw)   // X writes "…T14:04:00.000Z"
            guard let when else { return nil }
            let article = (t["article"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return Post(type: (t["reply"] as? Bool) == true ? "reply" : "post", text: (t["text"] as? String) ?? "",
                        url: "https://x.com/\(handle)/status/\(id)", created_at: iso.string(from: when),
                        impressions: int(t["views"]), likes: int(t["likes"]), replies: int(t["replies"]),
                        reposts: int(t["reposts"]), quotes: int(t["quotes"]), bookmarks: int(t["bookmarks"]),
                        replyTo: (t["reply_to"] as? String).flatMap(validHandle),
                        article: article?.isEmpty == false ? String(article!.prefix(200)) : nil)
        }
        let pinned = (o["pinned"] as? String).flatMap { $0.allSatisfy(\.isNumber) && !$0.isEmpty ? $0 : nil }
        var seenPinned: Set<String> = []
        let parsedPinnedIDs = ((o["pinned_ids"] as? [String]) ?? []).filter {
            !$0.isEmpty && $0.allSatisfy(\.isNumber) && seenPinned.insert($0).inserted
        }
        let pinnedIDs = parsedPinnedIDs.isEmpty ? (pinned.map { [$0] } ?? []) : parsedPinnedIDs
        return Read(followers: o["followers"] as? Int, following: o["following"] as? Int, posts: posts,
                    pinned: pinned ?? pinnedIDs.first, pinnedIDs: pinnedIDs)
    }

    /// X's "Replies" tab lists posts and replies together and the page no longer says which is which, but its "Posts" tab
    /// lists only originals. So a post on the Replies tab that the Posts tab does not list, and that is newer than the
    /// oldest original the Posts tab drew, is a reply. Older ones keep what the page said ("Replying to …").
    public static func classify(all: [Post], originals: [Post]) -> [Post] {
        let ids = Set(originals.map(\.url))
        guard let oldest = originals.map(\.created_at).min() else { return all }
        return all.map { p in
            var q = p
            if ids.contains(p.url) { q.type = "post" }
            else if p.created_at > oldest { q.type = "reply" }
            return q
        }
    }

    /// This read's posts on top of the earlier ones (a background tab only draws the newest few): a post seen now
    /// replaces its earlier copy; one not drawn this time keeps its last counts while it is in the 7-day window.
    public static func merge(fresh: [Post], previous: [Post], now: Date) -> [Post] {
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime]
        let frac = ISO8601DateFormatter(); frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let cutoff = now.addingTimeInterval(-7 * 86400)
        var byURL = Dictionary(previous.filter { (iso.date(from: $0.created_at) ?? frac.date(from: $0.created_at) ?? .distantPast) >= cutoff }.map { ($0.url, $0) },
                               uniquingKeysWith: { _, new in new })
        for p in fresh {
            var q = p
            if let old = byURL[p.url] {                 // never lose what an earlier read knew
                if q.replyTo == nil { q.replyTo = old.replyTo }
                if q.article == nil { q.article = old.article }
                if q.impressions == 0 && old.impressions > 0 { q.impressions = old.impressions }
                if q.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !old.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    q.text = old.text
                }
            }
            byURL[p.url] = q
        }
        return Array(byURL.values)
    }

    /// The posts of an earlier X file (the shape `file(...)` writes), so a read can build on it.
    public static func posts(fromFile any: Any, handle: String) -> [Post] {
        guard let list = (any as? [String: Any])?["posts"] as? [[String: Any]] else { return [] }
        func int(_ v: Any?) -> Int { (v as? Int) ?? Int((v as? String) ?? "") ?? 0 }
        return list.compactMap { d in
            guard let url = d["url"] as? String, url.hasPrefix("https://x.com/\(handle)/status/"),
                  let at = d["created_at"] as? String else { return nil }
            return Post(type: (d["type"] as? String) == "reply" ? "reply" : "post", text: (d["text"] as? String) ?? "", url: url,
                        created_at: at, impressions: int(d["impressions"]), likes: int(d["likes"]), replies: int(d["replies"]),
                        reposts: int(d["reposts"]), quotes: int(d["quotes"]), bookmarks: int(d["bookmarks"]),
                        replyTo: (d["reply_to"] as? String).flatMap(validHandle), article: d["article"] as? String)
        }
    }

    /// A post "takes off" when it earns this many times your average views (originals of the last 7 days)…
    public static let takeOffFactor = 3.0
    /// …and only once you have this many originals to compare with.
    public static let takeOffMinPosts = 3

    /// Your X at a glance: pinned post, latest X Article, a post that's taking off (or why none is) and your two
    /// most-viewed replies of the last 7 days. Same shape a bot may write (docs/X-FILE.md). Missing parts are left out.
    public static func glance(read: Read, now: Date) -> [String: Any] {
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime]
        let when: (Post) -> Date = { iso.date(from: $0.created_at) ?? .distantPast }
        let cutoff = now.addingTimeInterval(-7 * 86400)
        func title(_ p: Post) -> String {
            if let a = p.article { return a }
            let t = p.text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            return t.count > 90 ? String(t.prefix(89)) + "…" : t
        }
        func row(_ p: Post) -> [String: Any] {
            ["title": title(p), "kind": p.article != nil ? "article" : "post", "url": p.url,
             "views": p.impressions, "likes": p.likes, "replies": p.replies, "posted": p.created_at]
        }
        var g: [String: Any] = ["updated": iso.string(from: now)]
        let pinnedRows = read.pinnedIDs.compactMap { id in
            read.posts.first(where: { $0.url.hasSuffix("/status/\(id)") }).map(row)
        }
        if let firstPinned = pinnedRows.first { g["pinned"] = firstPinned }
        if !pinnedRows.isEmpty { g["pinned_items"] = pinnedRows }
        let articleRows = read.posts.filter { $0.article != nil }.sorted { when($0) > when($1) }.map(row)
        if let latestArticle = articleRows.first { g["latest_article"] = latestArticle }
        if !articleRows.isEmpty { g["articles"] = articleRows }
        let reliable = viewsReliable(read.posts)
        let originals = read.posts.filter { $0.type == "post" && when($0) >= cutoff }
        if !reliable {
            g["taking_off_reason"] = "Views weren't readable per-post from X on this read."
            g["top_replies"] = []
            return g
        }
        if originals.count >= takeOffMinPosts {
            let avg = Double(originals.reduce(0) { $0 + $1.impressions }) / Double(originals.count)
            let best = originals.max { $0.impressions < $1.impressions }!
            let bar = avg * takeOffFactor
            if avg > 0, Double(best.impressions) >= bar {
                g["taking_off"] = row(best)
                g["taking_off_reason"] = "\(best.impressions.formatted()) views, \(String(format: "%.1f", Double(best.impressions) / avg))× your average of \(Int(avg.rounded())) over \(originals.count) posts this week."
            } else {
                g["taking_off_reason"] = "Nothing yet: your best post this week has \(best.impressions.formatted()) views; taking off means \(Int(bar.rounded())) (3× your average of \(Int(avg.rounded())))."
            }
        } else {
            g["taking_off_reason"] = "Needs at least \(takeOffMinPosts) posts this week to compare (you have \(originals.count))."
        }
        g["top_replies"] = read.posts.filter { $0.type == "reply" && when($0) >= cutoff }
            .sorted { $0.impressions > $1.impressions }.prefix(2)
            .map { r -> [String: Any] in
                var item: [String: Any] = ["to": r.replyTo.map { "@\($0)" } ?? "a reply", "url": r.url, "views": r.impressions]
                let snippet = title(r)
                if !snippet.isEmpty { item["title"] = snippet }
                return item
            }
        return g
    }

    /// The X file: the last 7 days of posts, newest first, 7-day totals and the day-over-day follower change.
    /// `history`: day ("2026-11-14") -> followers; today's count is added and the last 60 days kept.
    public static func file(handle: String, read: Read, now: Date, today: String, history: inout [String: Int]) -> [String: Any] {
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime]
        let cutoff = now.addingTimeInterval(-7 * 86400)
        let week = read.posts.filter { (iso.date(from: $0.created_at) ?? .distantPast) >= cutoff }.sorted { $0.created_at > $1.created_at }
        let effectiveFollowers = read.followers ?? read.analytics?.followers
        if let f = effectiveFollowers { history[today] = f }
        history = Dictionary(uniqueKeysWithValues: history.sorted { $0.key < $1.key }.suffix(60).map { ($0.key, $0.value) })
        let earlier = history.keys.filter { $0 < today }.sorted().last
        let totals7d: [String: Any]
        if let a = read.analytics, a.impressions >= a.engagements {
            var t: [String: Any] = [
                "posts": week.count, "impressions": a.impressions, "engagements": a.engagements,
                "likes": a.likes, "replies": a.replies, "reposts": a.reposts, "bookmarks": a.bookmarks,
                "views_source": "account_analytics"
            ]
            if let r = a.engagementRate { t["engagement_rate"] = r }
            totals7d = t
        } else if viewsReliable(week) {
            totals7d = ["posts": week.count, "impressions": week.reduce(0) { $0 + $1.impressions }, "likes": week.reduce(0) { $0 + $1.likes },
                        "replies": week.reduce(0) { $0 + $1.replies }, "reposts": week.reduce(0) { $0 + $1.reposts }]
        } else {
            totals7d = ["posts": week.count, "likes": week.reduce(0) { $0 + $1.likes },
                        "replies": week.reduce(0) { $0 + $1.replies }, "reposts": week.reduce(0) { $0 + $1.reposts },
                        "views_status": "unavailable"]
        }
        var doc: [String: Any] = [
            "generated": iso.string(from: now), "source": read.analytics != nil ? "Hmunmawi Safari read (account_analytics + own X page)" : "Hmunmawi Safari read of your own X page",
            "posts": week.map { p in
                var row: [String: Any] = ["type": p.type, "text": p.text, "url": p.url, "created_at": p.created_at, "impressions": p.impressions,
                                          "likes": p.likes, "replies": p.replies, "reposts": p.reposts, "quotes": p.quotes, "bookmarks": p.bookmarks]
                if let replyTo = p.replyTo { row["reply_to"] = replyTo }
                if let article = p.article { row["article"] = article }
                return row
            },
            "totals_7d": totals7d,
        ]
        var account: [String: Any] = ["username": handle]
        if let f = effectiveFollowers { account["followers"] = f }
        if let f = read.following { account["following"] = f }
        doc["account"] = account
        doc["glance"] = glance(read: read, now: now)
        if let f = effectiveFollowers, let e = earlier, let was = history[e] { doc["followers_delta_1d"] = f - was }
        return doc
    }

    public struct Problem: Error, CustomStringConvertible { public let description: String; public init(_ d: String) { description = d } }
}
