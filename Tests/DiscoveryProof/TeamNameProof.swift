import AppKit
import WebKit

// Research prototype; searches the same public league/tournament text box a spectator sees.
// No tournament name, season ID, or rink enters candidate discovery.
private struct Event: Hashable {
    let id: Int
    let title: String
}
private struct Result {
    let event: Event
    let match: GameSheetTeamSearch.Match
}
private struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
private struct Options {
    var team = "SHAW"
    var date = Date()
    var verify = false
    init() throws {
        let flags = Array(CommandLine.arguments.dropFirst())
        verify = flags.contains("--verify")
        let input = flags.filter { $0 != "--verify" }
        guard input.count <= 2 else { throw Failure("Usage: TeamNameProof [team] [yyyy-MM-dd] [--verify]") }
        if let first = input.first { team = first }
        let formatter = Self.format("yyyy-MM-dd")
        if input.count == 2 {
            guard let value = formatter.date(from: input[1]) else { throw Failure("Invalid date.") }
            date = value
        } else if verify { date = formatter.date(from: "2026-12-05")! }
    }
    static func format(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f
    }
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
private func queries(_ options: Options) -> [String] {
    let formats = ["MMM d","MMMM d"].map(Options.format)
    let year = Options.format("yyyy")
    let day = Options.format("d")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    var terms = [options.team], seen: Set<String> = [options.team.lowercased()]
    func add(_ term: String) { if seen.insert(term.lowercased()).inserted { terms.append(term) } }
    for offset in [-1, 0, -2, 1] {
        let d = calendar.date(byAdding: .day, value: offset, to: options.date)!
        for f in formats {
            for length in [1, 2] {
                let end = calendar.date(byAdding: .day, value: length, to: d)!
                add(f.string(from:d) + "-" + day.string(from:end) + ", " + year.string(from:end))
            }
            add(f.string(from:d))
        }
    }
    return terms
}
private func currentYearMatch(_ title: String, on day: Date) -> Bool {
    let year = Options.format("yyyy").string(from: day)
    if title.contains(year) { return true }
    return title.range(of: #"\b20[0-9][0-9]\b"#, options: .regularExpression) == nil
}
private func matches(_ events: [Event], team: String) async -> ([Result], Int) {
    var found: [Result] = []
    var failures = 0
    await withTaskGroup(of: (Event, [GameSheetTeamSearch.Match]?).self) { group in
        var it = events.makeIterator()
        func next() {
            guard let event = it.next() else { return }
            group.addTask {
                let results = try? await GameSheetTeamSearch.teams(season: event.id, query: team, pageSize: 100,
                                                                    maxPages: 2, fetch: GameSheetFinals.publicData)
                return (event, results)
            }
        }
        for _ in 0..<3 { next() }
        for await (event, items) in group {
            if let items {
                found.append(contentsOf: items.map { Result(event: event, match: $0) })
            } else { failures += 1 }
            next()
        }
    }
    found.sort { ($0.event.title, $0.match.name, $0.match.division) < ($1.event.title, $1.match.name, $1.match.division) }
    return (found, failures)
}
@main enum TeamNameProof {
    @MainActor private static func run() async throws {
        let options = try Options()
        let service = Directory(size: CGSize(width: 960, height: 640))
        print("Public GameSheet team-name proof · \(options.team) · \(Options.format("yyyy-MM-dd").string(from:options.date))")
        try await service.load()
        var candidates: [Event] = [], ids = Set<Int>()
        let maxEvents = 54
        for term in queries(options) {
            let links = try await service.search(term)
            for event in links where currentYearMatch(event.title, on: options.date) {
                if ids.insert(event.id).inserted { candidates.append(event) }
            }
        }
        // Prefer event titles explicitly dated in the requested year over undated entries.
        let year = Options.format("yyyy").string(from: options.date)
        candidates = Array((candidates.filter { $0.title.contains(year) } + candidates.filter { !$0.title.contains(year) }).prefix(maxEvents))
        print("Checking \(candidates.count) distinct competition(s) from directory links (maximum \(maxEvents)).")
        guard !candidates.isEmpty else { throw Failure("No public season links discovered; team-only proof did not pass.") }
        let testNames: [String] = options.verify ? [options.team, "Waterloo"] : [options.team]
        for idx in testNames.indices {
            let query = testNames[idx]
            let (found, errors) = await matches(candidates, team: query)
            for row in found {
                print("\(row.match.name) | \(row.match.division) | \(row.event.title) | \(row.match.url.absoluteString)")
            }
            print("\(query): \(found.count) matching team entries, \(errors) season request(s) unavailable.")
            guard !found.isEmpty else { throw Failure("No \(query) matches in the discovered competitions.") }
            if options.verify {
                let required = idx == 0 ? [("SHAW","Pee Wee","/seasons/17096/teams/604602/preview"),
                                            ("SHAW","Squirt B-WI, B2-MN","/seasons/16881/teams/602127/preview")]
                                        : [("Waterloo Black","Squirt B-WI, B2-MN","/seasons/16881/teams/602129/preview")]
                for (name, division, path) in required {
                    guard found.contains(where: { $0.match.name == name && $0.match.division == division && $0.match.url.path == path }) else {
                        throw Failure("Expected \(name) (\(division)) was not discovered from the public directory.")
                    }
                }
            }
        }
        print("PASS · Verified the displayed public team link(s) starting from a team name.")
    }
    @MainActor static func main() {
        setbuf(stdout, nil)
        DispatchQueue.global().asyncAfter(deadline: .now() + 250) {
            fputs("FAIL · Timed out checking the public directory and matching scores.\n", stderr)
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
