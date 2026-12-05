import AppKit
import WebKit

// Standalone pre-integration proof. Inputs to discovery are a calendar date and 
// GameSheet's public directory. Team IDs appear only in the final assertions.
private struct Event: Hashable {
    let id: Int
    let title: String
}
private struct Team: Codable, Equatable {
    let id: Int
    let name: String
    let division: String
}
private struct Competition: Codable {
    let id: Int
    let title: String
    let teams: [Team]?
}
private struct Catalog: Codable {
    let version: Int
    let date: String
    let events: [Competition]
    func teams(named name: String) -> [(Competition, Team)] {
        let query = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        var result: [(Competition, Team)] = []
        for event in events {
            for team in event.teams ?? [] {
                if team.name.compare(query, options: .caseInsensitive) == .orderedSame { result.append((event, team)) }
            }
        }
        return result
    }
}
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
        let hasInput = try await js("""
            const input = \(input); if (!input) return false;
            Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, term);
            input.dispatchEvent(new Event('input', {bubbles:true}));
            input.dispatchEvent(new Event('change', {bubbles:true}));
            input.dispatchEvent(new KeyboardEvent('keyup', {key: term.slice(-1), bubbles: true}));
            return true;
            """, ["term": term])
        guard hasInput as? Bool == true else { throw Failure("Directory input disappeared.") }
        // Allow debounced results to arrive. Check rendered links without inventing an API.
        try await Task.sleep(nanoseconds: 900_000_000)
        var found: [Event] = []
        for _ in 0..<5 {
            if let error { throw Failure(error) }
            let rows = try await js("""
                const txt = node => (node.innerText || node.textContent || '').trim().slice(0,400);
                const out = [];
                for (const a of document.querySelectorAll('a[href]')) {
                  if (!a.getClientRects().length) continue;
                  let u; try { u = new URL(a.getAttribute('href'), location.href); } catch { continue; }
                  if (u.protocol !== 'https:' || u.username || u.password) continue;
                  let id;
                  if (['www.gamesheetinc.com','gamesheetinc.com'].includes(u.hostname) && /^\\/(?:fr\\/)?stats\\/?$/.test(u.pathname)) {
                    id = (u.searchParams.get('seasonId')||'').match(/^(\\d+)(?:-|$)/)?.[1];
                  } else if (['gamesheetstats.com','www.gamesheetstats.com'].includes(u.hostname)) {
                    id = u.pathname.match(/^\\/seasons\\/(\\d+)(?:\\/|$)/)?.[1];
                  }
                  if (id) out.push([id, u.searchParams.get('title') || txt(a)]);
                }
                return out;
                """) as? [[String]] ?? []
            let current = rows.compactMap { v -> Event? in
                guard v.count == 2, let id = Int(v[0]), id > 0, !v[1].isEmpty else { return nil }
                return Event(id: id, title: v[1])
            }
            if !current.isEmpty && current == found { break }
            found = current
            try await Task.sleep(nanoseconds: 240_000_000)
        }
        print("Directory '\(term)': \(found.count) public season links")
        return found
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
    let spans: [(Int, Int)] = [(4,6), (5,6), (3,6), (4,5)]
    for (start, end) in spans {
        let first = calendar.date(byAdding: .day, value: start, to: monday)!
        let last = calendar.date(byAdding: .day, value: end, to: monday)!
        for pattern in ["MMM d", "MMMM d"] {
            let f = format(pattern)
            let crossesMonth = calendar.component(.month, from: first) != calendar.component(.month, from: last)
            let term = f.string(from: first) + "-" + (crossesMonth ? f : shortDay).string(from: last) + ", " + year.string(from: last)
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

private func build(_ sources: [Event], date: String) async -> Catalog {
    var output: [Competition] = []
    await withTaskGroup(of: (Event, [Team]?, String?).self) { group in
        var it = sources.makeIterator()
        func next() {
            guard let e = it.next() else { return }
            group.addTask {
                do { return (e, try await eventTeams(e.id), nil) }
                catch { return (e, nil, error.localizedDescription) }
            }
        }
        for _ in 0..<3 { next() }
        for await (e, teams, reason) in group {
            if let reason { print("Unavailable: season \(e.id) · \(e.title) · \(reason)") }
            output.append(Competition(id: e.id, title: e.title, teams: teams))
            if output.count.isMultiple(of: 20) { print("Checked \(output.count)/\(sources.count) competitions.") }
            next()
        }
    }
    return Catalog(version: 1, date: date, events: output.sorted { $0.id < $1.id })
}
private func tests(_ catalog: Catalog) throws {
    // Assertions only. These identities cannot influence the discovered competitions or teams.
    let expected: [(String, String, Int, Int)] = [
        ("sHaW", "Pee Wee", 17096, 604602),
        ("sHaW", "Squirt B-WI, B2-MN", 16881, 602127),
        ("Waterloo Black", "Squirt B-WI, B2-MN", 16881, 602129)
    ]
    for (query, division, season, id) in expected {
        let found = catalog.teams(named: query)
        guard let hit = found.first(where: { $0.0.id == season && $0.1.id == id && $0.1.division == division }) else {
            throw Failure("Missing independently known entry: \(query) · \(division) · season \(season)")
        }
        print("PASS · \(hit.1.name) | \(hit.1.division) | \(hit.0.title) | https://gamesheetstats.com/seasons/\(hit.0.id)/teams/\(hit.1.id)/preview")
    }
    guard catalog.teams(named: "No Such IceMice Test Team 000000").isEmpty,
          catalog.teams(named: "SHA").allSatisfy({ $0.1.name.lowercased() == "sha" }) else { throw Failure("Exact/no-result team matching failed") }
    print("PASS · Case-insensitive exact-name and absent-team checks")
}
private func offlineChecks() async throws {
    let date = format("yyyy-MM-dd").date(from: "2026-12-05")!
    let terms = weekendSearch(date: date)
    guard terms.count == 8, terms.contains("Dec 4-6, 2026"), terms.contains("December 5-6, 2026") else { throw Failure("date range generation") }
    func page(_ offset: Int) throws -> Data {
        let teams = [["id": "123", "title":"Cubs", "division":["title":"One"]], ["id":"124","title":"Cubs","division":["title":"Two"]]]
        let game: [String:Any] = ["gameId": offset + 3, "home": teams[0], "visitor": teams[1]]
        return try JSONSerialization.data(withJSONObject: ["data":[game],"meta":["filtered":2]])
    }
    let got = try await eventTeams(22, pageSize: 1) { link in
        let n = Int(URLComponents(url: link, resolvingAgainstBaseURL:false)!.queryItems!.first { $0.name == "offset" }!.value!)!
        return try page(n)
    }
    guard got.count == 2, got.first?.id == 123, got.last?.division == "Two" else { throw Failure("pagination/deduplication") }
    do { _ = try await eventTeams(22, pageSize: 1) { _ in try page(0) }; throw Failure("repeated page accepted") }
    catch let error as Failure where error.errorDescription == "missing or repeated game ID" { }
    print("PASS · Date ranges, distinct teams and divisions, pagination and repeated-page detection")
}
@main private enum TeamCatalogProof {
    @MainActor static func run() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["--self-test"] { try await offlineChecks(); return }
        let verify = args.contains("--verify")
        let evaluateOnly = args.contains("--read")
        let positional = args.filter { $0 != "--verify" && $0 != "--read" }
        guard positional.count == 2, let date = format("yyyy-MM-dd").date(from: positional[0]) else {
            throw Failure("Usage: TeamCatalogProof YYYY-MM-DD output.json [--verify] [--read] | --self-test")
        }
        let outputURL = URL(fileURLWithPath: positional[1])
        let catalog: Catalog
        if evaluateOnly { catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: outputURL)) }
        else {
            let directory = Directory(size: CGSize(width: 960, height: 640))
            try await directory.load()
            var events: [Int: Event] = [:]
            for term in weekendSearch(date: date) {
                for e in try await directory.search(term) { events[e.id] = e }
            }
            guard !events.isEmpty else { throw Failure("The official directory supplied no public season links.") }
            let maximum = 220
            guard events.count <= maximum else { throw Failure("Discovered \(events.count) competitions, exceeding the \(maximum)-competition limit. No partial results exported.") }
            print("Checking every one of \(events.count) distinct competition(s) returned by the weekend directory searches.")
            catalog = await build(events.values.sorted { $0.id < $1.id }, date: positional[0])
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let encoded = try encoder.encode(catalog)
            try encoded.write(to: outputURL, options: .atomic)
            print("Saved \(encoded.count)-byte catalog to \(outputURL.lastPathComponent)")
        }
        guard catalog.date == positional[0] && catalog.version == 1 else { throw Failure("Unexpected catalog date/version") }
        let missing = catalog.events.filter { $0.teams == nil }.count
        let total = catalog.events.compactMap(\.teams).reduce(0) { $0 + $1.count }
        print("Coverage: \(catalog.events.count - missing)/\(catalog.events.count) discovered events, \(total) event-scoped team identities, \(missing) unavailable.")
        if verify { try tests(catalog) }
        guard missing == 0 else { throw Failure("Incomplete public event coverage; unavailable events have no teams field in the export.") }
    }
    @MainActor static func main() {
        setbuf(stdout, nil)
        // The directory/WebKit callback and each season/page fetch also have shorter timeouts.
        DispatchQueue.global().asyncAfter(deadline: .now() + 600) {
            fputs("FAIL · Timed out building the public team catalog.\n", stderr)
            exit(EXIT_FAILURE)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); exit(EXIT_SUCCESS) }
            catch { fputs("FAIL · \(error.localizedDescription)\n", stderr); exit(EXIT_FAILURE) }
        }
        RunLoop.main.run()
    }
}
