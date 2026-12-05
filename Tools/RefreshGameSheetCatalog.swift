import AppKit
import WebKit

// Only public competition titles, dates, team IDs, names and divisions enter the catalog.
private struct Event {
    let id: Int
    let title: String
}

private struct Team: Codable, Equatable {
    let id: Int
    let name: String
    let division: String
}

private struct Competition: Codable, Equatable {
    let id: Int
    let title: String
    let teams: [Team]
}

private struct Catalog: Codable {
    let version: Int
    let date: String
    let events: [Competition]
}

// Observe the site's own lookup after entering the search term in its visible form. The
// website owns the request. Restrict collection to the public season ID and event title.
// A confirmed empty reply is different from stale suggestions or a failed request.
private let directoryObserver = #"""
(() => {
  const reports = Object.create(null);
  window.iceDirectoryResults = reports;
  function searchTerm(input) {
    try {
      const url = new URL(typeof input === 'string' || input instanceof URL ? input : input.url, location.href);
      if (url.origin === 'https://gateway.gamesheet.io' && url.pathname === '/stats/seasons/search') {
        return url.searchParams.get('filter[query]');
      }
    } catch (_) {}
    return null;
  }
  function report(term, data) {
    if (!Array.isArray(data?.data) || data.status === 'error') throw Error('Unknown public season format');
    if (data.data.length > 220) throw Error('Search returned too many events for one refresh');
    const total = data.meta?.filtered ?? data.meta?.pagination?.total;
    if ((total != null && Number(total) > data.data.length) || data.links?.next) throw Error('Search response was paginated');
    reports[term] = {rows: data.data.map(row => ({id: row.id, title: row.title}))};
  }
  const fetchPage = window.fetch;
  window.fetch = function(input) {
    const term = searchTerm(input);
    const pending = fetchPage.apply(this, arguments);
    if (term) pending.then(async response => {
      if (!response.ok) throw Error('HTTP ' + response.status);
      report(term, await response.clone().json());
    }).catch(error => { reports[term] = {error: String(error)}; });
    return pending;
  };
  const open = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function(method, url) {
    const term = searchTerm(url);
    if (term) this.addEventListener('loadend', () => {
      try {
        if (this.status < 200 || this.status >= 300) throw Error('HTTP ' + this.status);
        report(term, this.responseType === 'json' ? this.response : JSON.parse(this.responseText));
      } catch (error) { reports[term] = {error: String(error)}; }
    }, {once:true});
    return open.apply(this, arguments);
  };
})();
"""#

private struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
private func format(_ pattern: String) -> DateFormatter {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.calendar = Calendar(identifier: .gregorian)
    f.timeZone = TimeZone(secondsFromGMT: 0)!
    f.dateFormat = pattern
    return f
}
@MainActor private final class Directory: NSObject, WKNavigationDelegate {
    let web: WKWebView
    var error: String?
    init(size: CGSize) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(WKUserScript(source: directoryObserver, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        web = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: config)
        super.init()
        web.navigationDelegate = self
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { self.error = error.localizedDescription }
    }
    func webView(_ webView: WKWebView, didFail n: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { self.error = error.localizedDescription }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { error = "WebKit web content process ended" }

    let input = "Array.from(document.querySelectorAll('input')).find(e => /league|tournament/i.test(e.placeholder) && e.getClientRects().length)"
    func js(_ body: String, _ args: [String: Any] = [:]) async throws -> Any? {
        try await withCheckedThrowingContinuation { continuation in
            var done = false
            func reply(_ result: Swift.Result<Any?, Error>) {
                guard !done else { return }
                done = true
                continuation.resume(with: result)
            }
            web.callAsyncJavaScript(body, arguments: args, in: nil, in: .page) { result in
                reply(result.map { Optional($0) })
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                reply(.failure(Failure("WebKit did not return a directory snapshot.")))
            }
        }
    }
    func load() async throws {
        web.load(URLRequest(url: URL(string: "https://www.gamesheetinc.com/stats")!, timeoutInterval: 15))
        let until = Date(timeIntervalSinceNow: 18)
        while Date() < until {
            if let error { throw Failure("Directory unavailable: \(error)") }
            if (try? await js("return !!(\(input));")) as? Bool == true { return }
            try await Task.sleep(nanoseconds: 280_000_000)
        }
        throw Failure("The public directory's league/tournament search box did not load in WebKit.")
    }
    func search(_ term: String) async throws -> [Event] {
        let triggered = try await js("""
            const input = \(input);
            if (!input || !window.iceDirectoryResults) return false;
            const reports = window.iceDirectoryResults;
            delete reports[term];
            Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, term);
            input.dispatchEvent(new Event('input', {bubbles:true}));
            input.dispatchEvent(new Event('change', {bubbles:true}));
            input.dispatchEvent(new KeyboardEvent('keyup', {key: term.slice(-1), bubbles: true}));
            return true;
            """, ["term": term])
        guard triggered as? Bool == true else { throw Failure("The public directory search could not start.") }
        let until = Date(timeIntervalSinceNow: 12)
        while Date() < until {
            if let error { throw Failure(error) }
            if let report = try await js("return window.iceDirectoryResults[term] || null;", ["term": term]) as? [String: Any] {
                guard let rows = report["rows"] as? [[String: Any]] else {
                    throw Failure("Directory search failed for '\(term)': \(report["error"] ?? "unknown response")")
                }
                let found = try rows.map { row -> Event in
                    guard let id = number(row["id"]), id > 0, let title = row["title"] as? String,
                          !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw Failure("A public directory result is missing its event identity.")
                    }
                    return Event(id: id, title: title)
                }
                print("Directory '\(term)': \(found.count) public events")
                return found
            }
            try await Task.sleep(nanoseconds: 220_000_000)
        }
        throw Failure("The public directory did not finish the search for '\(term)'.")
    }

}
private func weekendSearch(date: Date) -> [String] {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let day = calendar.startOfDay(for: date)
    let sinceMonday = (calendar.component(.weekday, from: day) + 5) % 7
    let monday = calendar.date(byAdding: .day, value: -sinceMonday, to: day)!
    var terms: [String] = []
    let year = format("yyyy"), shortDay = format("d")
    let spans = [(4,6), (5,6), (3,6), (4,5)]
    for (start, end) in spans {
        let first = calendar.date(byAdding: .day, value: start, to: monday)!
        let last = calendar.date(byAdding: .day, value: end, to: monday)!
        for pattern in ["MMM d", "MMMM d"] {
            let f = format(pattern)
            let crossesMonth = calendar.component(.month, from: first) != calendar.component(.month, from: last)
            let rangeEnd = "-" + (crossesMonth ? f : shortDay).string(from: last)
            let term = f.string(from: first) + rangeEnd + ", " + year.string(from: last)
            if !terms.contains(term) { terms.append(term) }
        }
    }
    return terms
}

private func number(_ value: Any?) -> Int? {
    if let n = value as? Int, !(value is Bool) { return n }
    if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), let i = Int(n.stringValue) { return i }
    if let s = value as? String, !s.isEmpty, s.utf8.allSatisfy({ (48...57).contains($0) }) { return Int(s) }
    return nil
}
private func eventTeams(_ season: Int, pageSize: Int = 100, maxPages: Int = 20,
                        fetch: (URL) async throws -> Data = GameSheetFinals.publicData) async throws -> [Team] {
    typealias Object = [String: Any]
    var byID: [Int: Team] = [:]
    var seenGames: Set<Int> = []
    var offset = 0, expected: Int?
    for _ in 0..<maxPages {
        try Task.checkCancellation()
        var u = URLComponents(string: "https://gamesheetstats.com/api/unified-games/\(season)")!
        u.queryItems = [URLQueryItem(name: "limit", value: String(pageSize)), URLQueryItem(name: "offset", value: String(offset)),
                        URLQueryItem(name: "order", value: "desc")]
        let payload = try await fetch(u.url!)
        guard let root = try JSONSerialization.jsonObject(with: payload) as? Object,
              root["status"] as? String != "error", let games = root["data"] as? [Object] else { throw Failure("unknown public games response") }
        let meta = root["meta"] as? Object
        if let count = number(meta?["filtered"]) ?? number(meta?["total"]) {
            guard count >= offset + games.count, expected == nil || expected == count else {
                throw Failure("inconsistent totals during pagination")
            }
            expected = count
        }
        if games.count > pageSize { throw Failure("page exceeded requested size") }
        for game in games {
            guard let gameID = number(game["gameId"]) ?? number(game["id"]), gameID > 0,
                  seenGames.insert(gameID).inserted else { throw Failure("missing or repeated game ID") }
            guard game["home"] != nil, game["visitor"] != nil else { throw Failure("missing team fields") }
            for key in ["home", "visitor"] {
                // An upcoming bracket game can have an unassigned home/visitor slot.
                guard let raw = game[key] as? Object, let id = number(raw["id"]), id > 0 else { continue }
                guard let title = raw["title"] as? String else { throw Failure("team with ID but missing title") }
                let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { throw Failure("team with ID but empty title") }
                let level = ((raw["division"] as? Object)?["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if let older = byID[id], !older.division.isEmpty || level.isEmpty { continue }
                byID[id] = Team(id: id, name: name, division: level)
            }
        }
        offset += games.count
        if expected.map({ offset == $0 }) ?? (games.count < pageSize) {
            return byID.values.sorted { $0.id < $1.id }
        }
        if games.isEmpty { throw Failure("empty intermediate game page") }
    }
    throw Failure("season exceeded pagination limit")
}

private func fetchCompetitions(_ events: [Event]) async throws -> [Competition] {
    try await withThrowingTaskGroup(of: Competition.self) { group in
        var remaining = events.makeIterator()
        func next() {
            guard let event = remaining.next() else { return }
            group.addTask {
                do { return Competition(id: event.id, title: event.title, teams: try await eventTeams(event.id)) }
                catch { throw Failure("Season \(event.id), \(event.title): \(error.localizedDescription)") }
            }
        }
        for _ in 0..<3 { next() }
        var finished: [Competition] = []
        for try await competition in group {
            finished.append(competition)
            next()
        }
        return finished
    }
}

private func titleKey(_ title: String) -> String {
    // Separate individual dates so "Jan 24" cannot match "Jan 2–4".
    let parts = title.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    return " " + parts.joined(separator: " ") + " "
}

private func discover(_ day: Date, search: (String) async throws -> [Event]) async throws -> [Event] {
    let terms = weekendSearch(date: day)
    let dates = terms.map(titleKey)
    var events: [Int: Event] = [:]
    var excluded: Set<Int> = []
    for term in terms {
        for event in try await search(term) {
            let title = titleKey(event.title)
            guard dates.contains(where: title.contains) else {
                excluded.insert(event.id)
                continue
            }
            events[event.id] = event
        }
        guard events.count <= 220 else { throw Failure("Weekend exceeds the 220-event refresh limit; no partial export.") }
    }
    print("Directory matched \(events.count) weekend events and excluded \(excluded.subtracting(events.keys).count) unrelated suggestions.")
    return events.values.sorted { $0.id < $1.id }
}

private func checked(_ events: [Competition]) throws -> [Int: Competition] {
    var result: [Int: Competition] = [:]
    for event in events {
        guard event.id > 0, !event.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              result[event.id] == nil,
              Set(event.teams.map(\.id)).count == event.teams.count,
              event.teams.allSatisfy({ $0.id > 0 && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw Failure("Duplicate or invalid event/team identity in season \(event.id).")
        }
        result[event.id] = event
    }
    return result
}

// Each event in this catalog was discovered by a dated weekend in its title.
// Match whole date ranges, allowing different punctuation and spacing in published titles.
private func merged(previous: Catalog?, fresh: [Competition], day: Date) throws -> Catalog? {
    let stamp = format("yyyy-MM-dd")
    let today = stamp.string(from: day)
    if let previous {
        guard previous.version == 1, let prevDate = stamp.date(from: previous.date),
              stamp.string(from: prevDate) == previous.date, previous.date <= today else {
            throw Failure("Unsupported, invalid or newer existing catalog; keeping it untouched.")
        }
    }
    let existing = try checked(previous?.events ?? [])
    let updates = try checked(fresh)
    guard !updates.isEmpty else { return nil } // No new events: leave the last complete catalog intact.
    let currentWeek = weekendSearch(date: day).map(titleKey)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let recentDates = (0..<13).flatMap { weeks in
        weekendSearch(date: calendar.date(byAdding: .day, value: -7 * weeks, to: day)!).map(titleKey)
    }
    var result = existing.filter { _, event in
        let title = titleKey(event.title)
        return recentDates.contains(where: title.contains)
    }
    for (id, event) in updates {
        let key = titleKey(event.title)
        guard currentWeek.contains(where: key.contains) else {
            throw Failure("Season \(id) does not name this week's event dates. Refusing to replace the catalog.")
        }
        var teams = Dictionary(uniqueKeysWithValues: (existing[id]?.teams ?? []).map { ($0.id, $0) })
        guard teams.isEmpty || !event.teams.isEmpty else {
            throw Failure("Previously populated season \(id) returned no teams. Keeping the previous catalog.")
        }
        for team in event.teams {
            // An earlier game may leave the public schedule after correction or rescheduling.
            let division = team.division.isEmpty ? (teams[team.id]?.division ?? "") : team.division
            teams[team.id] = Team(id: team.id, name: team.name, division: division)
        }
        result[id] = Competition(id: id, title: event.title, teams: teams.values.sorted { $0.id < $1.id })
    }
    let events = result.values.sorted { $0.id < $1.id }
    guard events != previous?.events else { return nil }
    return Catalog(version: 1, date: today, events: events)
}

private func checks() async throws {
    let stamp = format("yyyy-MM-dd")
    let day = stamp.date(from:"2026-01-03")!
    let thisWeek = weekendSearch(date: day)
    let priorWeek = stamp.date(from: "2025-12-28")!
    let expiredWeek = stamp.date(from: "2025-09-01")!
    let a = Team(id: 8, name: "Blues", division: "U12")
    let b = Team(id: 9, name: "Reds", division: "U12")
    let renamed = Team(id: 8, name: "Navy Blues", division: "")
    func competition(_ id: Int, _ date: Date, _ teams: [Team]) -> Competition {
        Competition(id: id, title: "Example Cup · " + weekendSearch(date: date)[0], teams: teams)
    }
    let old = Catalog(version: 1, date: "2026-01-02", events: [
        competition(4, expiredWeek, [a]), competition(5, priorWeek, [a]), competition(6, day, [a])
    ])
    let updates = [competition(6, day, [b, renamed])]
    guard thisWeek.count == 8, thisWeek.contains("Jan 2-4, 2026"), thisWeek.contains("January 3-4, 2026"),
          weekendSearch(date: stamp.date(from:"2027-12-31")!).contains("Dec 31-Jan 2, 2028"),
          let merge = try merged(previous: old, fresh: updates, day: day),
          merge.events.map(\.id) == [5,6], merge.events.last?.teams.map(\.id) == [8,9],
          merge.events.last?.teams.first?.division == "U12", merge.events.last?.teams.first?.name == "Navy Blues",
          try merged(previous: merge, fresh: updates, day: day) == nil,
          try merged(previous: old, fresh: [], day: day) == nil,
          try merged(previous: nil, fresh: [competition(2, day, [a])], day: day)?.events.count == 1 else {
        throw Failure("Catalog initialization, retention, label correction, idempotence or empty-week checks failed.")
    }
    let hits = try await discover(day) { _ in
        [Event(id: 1, title: "Example Open · Jan. 2–4 , 2026"),
         Event(id: 2, title: "Unrelated Open · Jan 24, 2026"),
         Event(id: 3, title: "Upcoming Open · Jan 9–11, 2026")]
    }
    guard hits.map(\.id) == [1] else { throw Failure("A fuzzy suggestion slipped into weekend discovery or excluded a real event.") }
    do {
        _ = try await discover(day) { _ in throw Failure("Example directory failure") }
        throw Failure("A failed directory request was silently accepted.")
    } catch let error as Failure where error.errorDescription == "Example directory failure" { }
    do {
        _ = try merged(previous: old, fresh: [competition(6, day, [])], day: day)
        throw Failure("An empty replacement for a populated season was accepted.")
    } catch let error as Failure where error.errorDescription?.contains("Previously populated") == true { }
    func page(_ offset: Int) throws -> Data {
        let game: [String: Any] = ["id": offset+25, "home": ["id":"8","title":"Blues"], "visitor": ["id":9,"title":"Reds"]]
        return try JSONSerialization.data(withJSONObject: ["data":[game],"meta":["filtered":2]])
    }
    let teams = try await eventTeams(6, pageSize: 1) { url in
        let params = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        guard let raw = params?.first(where: { $0.name == "offset" })?.value, let offset = Int(raw) else { throw Failure("Offset missing") }
        return try page(offset)
    }
    guard teams.map(\.id) == [8,9] else { throw Failure("Team pagination or deduplication failed.") }
    do {
        _ = try await eventTeams(6, pageSize: 1) { _ in try page(0) }
        throw Failure("Repeated page accepted.")
    } catch let error as Failure where error.errorDescription == "missing or repeated game ID" { }
    print("PASS · Date selection, fuzzy suggestions, complete pagination, partial-data rejection, initialization, retention, merge, empty week and no-change runs.")
}

@main private enum RefreshGameSheetCatalog {
    @MainActor static func run() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["--self-test"] { try await checks(); return }
        let stamp = format("yyyy-MM-dd")
        guard args.count == 2, let day = stamp.date(from: args[0]), stamp.string(from: day) == args[0] else {
            throw Failure("Usage: RefreshGameSheetCatalog YYYY-MM-DD path/to/gamesheet-teams.json | --self-test")
        }
        let url = URL(fileURLWithPath: args[1])
        let prior: Catalog? = FileManager.default.fileExists(atPath: url.path)
            ? try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url)) : nil
        let directory = Directory(size: CGSize(width: 960, height: 640))
        try await directory.load()
        let events = try await discover(day, search: directory.search)
        let fresh = try await fetchCompetitions(events)
        guard let catalog = try merged(previous: prior, fresh: fresh, day: day) else {
            print(events.isEmpty ? "No public events returned for this weekend. Kept the existing catalog." : "Catalog content is already current.")
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(catalog)
        // Verify the same file readers will download using the shipped app's decoder and limits.
        _ = try GameSheetTeamCatalog(data: data)
        try data.write(to: url, options: .atomic)
        let total = catalog.events.reduce(0) { $0 + $1.teams.count }
        print("Updated catalog with \(catalog.events.count) competitions and \(total) event-specific team entries.")
    }

    @MainActor static func main() {
        setbuf(stdout, nil)
        if CommandLine.arguments.dropFirst().first != "--self-test" {
            NSApplication.shared.setActivationPolicy(.accessory)
        }
        Task { @MainActor in
            do { try await run(); exit(EXIT_SUCCESS) }
            catch { fputs("Catalog refresh failed: \(error.localizedDescription)\n", stderr); exit(EXIT_FAILURE) }
        }
        RunLoop.main.run()
    }
}
