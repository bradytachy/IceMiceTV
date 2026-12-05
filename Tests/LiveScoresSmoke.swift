import AppKit
import WebKit

// Run via Tests/run-score-smoke.sh from a Mac checkout. Both modes use the
// production rink association, widget URL, and score reader. No sign-in is needed.
private enum Smoke {
    static func fail(_ code: Int32, _ message: String) -> Never {
        FileHandle.standardError.write(Data(("FAIL: " + message + "\n").utf8))
        exit(code)
    }

    static func hasExpectedTeam(_ team: RinkTeam, away: String, home: String) -> Bool {
        let expected = team.name.lowercased()
        return [away, home].map { $0.lowercased() }.contains {
            $0 == expected || $0.hasPrefix(expected + " ")
        }
    }

    static let bounds = NSRect(x: 0, y: 0, width: 1000, height: 720)
    static let fixtureTeams = [
        ("SHAW", 0, 7, "Sun Prairie", "Pee Wee"),
        ("Sheboygan", 3, 9, "Fond du Lac", "Pee Wee"),
        ("Onalaska", 2, 3, "Sheboygan", "Squirt"),
        ("Dubuque", 3, 6, "SHAW", "Pee Wee")
    ]

    static func testFixture(_ source: String, _ team: RinkTeam) {
        // In-process WebKit also works on build hosts without a WebContent service.
        let view = WebView(frame: bounds, frameName: nil, groupName: nil)!
        let rows = fixtureTeams.enumerated().map { index, game in
            """
            <tr><td>Dec 5, 2026</td><td><b>\(game.0)</b><small>\(game.4)</small></td>
            <td><a href="/seasons/17096/games/\(100 + index)">\(game.1)-\(game.2)</a></td>
            <td><b>\(game.3)</b><small>\(game.4)</small></td></tr>
            """
        }.joined()
        let headings = "<thead><tr><th>Date ↑</th><th>Visitor</th><th></th><th>Home</th></tr></thead>"
        let html = """
        <!doctype html><meta charset="utf-8"><style>small{display:block}</style>
        <h2>Completed Games</h2><table>\(headings)<tbody>\(rows)</tbody></table>
        <h2>Live Games</h2><table>\(headings)<tbody>
        <tr><td>Dec 6, 2026</td><td>SHAW</td><td>1-1</td><td>Dubuque</td></tr>
        </tbody></table>
        """
        view.mainFrame.loadHTMLString(html, baseURL: team.gamesURL)
        let deadline = Date().addingTimeInterval(5)
        while view.stringByEvaluatingJavaScript(from: "document.querySelectorAll('tbody tr').length") != "5" {
            if Date() >= deadline { fail(2, "Local WebKit did not render the test page.") }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        _ = view.stringByEvaluatingJavaScript(from: source)
        let lookups = [(team.name, "", [0]), ("SHAW", "", [0, 3]), ("Sheboygan", "Pee Wee", [1]),
                       ("Sheboygan", "Squirt", [2]), ("Onalaska", "", [2]), ("Unknown", "", [])]
        for (name, division, indexes) in lookups {
            let input = try! JSONSerialization.data(withJSONObject: [name, division])
            let args = String(decoding: input, as: UTF8.self)
            let expression = "JSON.stringify(window.iceMiceTVScores.extract(...\(args)))"
            guard let output = view.stringByEvaluatingJavaScript(from: expression),
                  let data = output.data(using: .utf8),
                  let snapshot = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  snapshot["ready"] as? Bool == true, let games = snapshot["games"] as? [[String: Any]],
                  games.count == indexes.count else { fail(3, "Unexpected result for \(name), \(division).") }
            for index in indexes {
                let (away, awayScore, homeScore, home, _) = fixtureTeams[index]
                guard games.contains(where: {
                    $0["away"] as? String == away && $0["home"] as? String == home
                        && $0["awayScore"] as? Int == awayScore && $0["homeScore"] as? Int == homeScore
                        && team.boxScore($0["url"] as? String ?? "")?.lastPathComponent == String(100 + index)
                }) else { fail(3, "Missing final or bad box score link: \(away)–\(home).") }
            }
        }
        print("PASS: WebKit read all four screenshot finals, matched home/away and divisions, validated the box score URLs, and excluded the live game.")
    }
}

private final class LiveProbe: NSObject, WKNavigationDelegate {
    let view: WKWebView
    var navigationCompleted = false

    init(script: String) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(
            source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        view = WKWebView(frame: Smoke.bounds, configuration: configuration)
        super.init()
        view.navigationDelegate = self
    }

    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) { navigationCompleted = true }
    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Smoke.fail(2, "Could not reach GameSheet: \(error.localizedDescription)")
    }
    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Smoke.fail(2, "GameSheet navigation failed: \(error.localizedDescription)")
    }
    func webViewWebContentProcessDidTerminate(_ view: WKWebView) { Smoke.fail(2, "WebKit's web process stopped.") }
    func webView(_ view: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if response.isForMainFrame, let http = response.response as? HTTPURLResponse, http.statusCode >= 400 {
            Smoke.fail(2, "GameSheet returned HTTP \(http.statusCode).")
        }
        decisionHandler(.allow)
    }

    func load(_ url: URL) {
        navigationCompleted = false
        view.load(URLRequest(url: url, timeoutInterval: 20))
        let deadline = Date().addingTimeInterval(25)
        while !navigationCompleted {
            if Date() >= deadline { Smoke.fail(2, "WebKit could not load \(url.host ?? "GameSheet") within 25 seconds.") }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
    }

    func evaluate(_ script: String, arguments: [String: Any] = [:]) -> [String: Any]? {
        var response: Result<Any, Error>?
        view.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .defaultClient) { response = $0 }
        let deadline = Date().addingTimeInterval(4)
        while response == nil && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        return (try? response?.get()) as? [String: Any]
    }

    func check(team: RinkTeam) {
        print("Testing \(team.title) in GameSheet season \(team.season)…")
        load(team.gamesURL)
        let deadline = Date().addingTimeInterval(20)
        var ready = false
        var confirmedEmpty = false
        var games: [[String: Any]] = []
        repeat {
            let snapshot = evaluate("return window.iceMiceTVScores.extract(team, division);",
                                    arguments: ["team": team.name, "division": team.division])
            ready = snapshot?["ready"] as? Bool == true
            confirmedEmpty = snapshot?["confirmedEmpty"] as? Bool == true
            games = snapshot?["games"] as? [[String: Any]] ?? []
            if ready && !games.isEmpty { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        } while Date() < deadline
        guard ready else { Smoke.fail(3, "The page loaded, but the completed-games table could not be read.") }
        guard !games.isEmpty else {
            if confirmedEmpty { Smoke.fail(4, "GameSheet's table is accessible but contains no matching published finals.") }
            Smoke.fail(3, "The table loaded, but its published finals could not be confirmed.")
        }
        for game in games {
            guard let away = game["away"] as? String, let home = game["home"] as? String,
                  let awayScore = game["awayScore"] as? Int, let homeScore = game["homeScore"] as? Int,
                  Smoke.hasExpectedTeam(team, away: away, home: home) else {
                Smoke.fail(3, "Final has missing scores or an unexpected team.")
            }
            print("Final: \(away) \(awayScore) – \(homeScore) \(home)")
        }
        if let game = games.first(where: { team.boxScore($0["url"] as? String ?? "") != nil }),
           let url = team.boxScore(game["url"] as? String ?? "") {
            load(url)
            let until = Date().addingTimeInterval(12)
            repeat {
                let result = evaluate("""
                    const text = document.body.innerText.toLowerCase();
                    return {valid: /\\bfinal\\b/i.test(text) && text.includes(away.toLowerCase()) && text.includes(home.toLowerCase())};
                    """, arguments: ["away": game["away"]!, "home": game["home"]!])
                if result?["valid"] as? Bool == true {
                    print("PASS: Live tournament finals and linked box score at \(url.absoluteString)")
                    return
                }
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            } while Date() < until
            Smoke.fail(3, "A linked box score loaded but did not show FINAL and both teams.")
        }
        print("PASS: Live tournament finals. GameSheet supplied no individual box score links for these rows.")
    }
}

@main
private enum Main {
    static func verifyScoreboard(_ teams: [RinkTeam]) {
        // Pump the main run loop so this can run as a terminal executable and so
        // the same executable can also drive a WebKit navigation.
        var completed = false
        let task = Task { @MainActor in
            for team in teams {
                do {
                    let games = try await GameSheetFinals.recent(season: team.season, name: team.name,
                                                                division: team.division, teamID: team.teamID)
                    guard !games.isEmpty else {
                        Smoke.fail(4, "The scoreboard has no published finals for \(team.title).")
                    }
                    for game in games {
                        guard Smoke.hasExpectedTeam(team, away: game.away, home: game.home),
                              !game.away.isEmpty, !game.home.isEmpty, game.awayScore >= 0, game.homeScore >= 0,
                              team.boxScore(game.url) != nil else { Smoke.fail(3, "The scoreboard returned an incomplete final.") }
                        print("Scoreboard: \(team.title) · \(game.away) \(game.awayScore) – \(game.homeScore) \(game.home)")
                    }
                } catch {
                    let code: Int32 = (error as NSError).domain == NSURLErrorDomain ? 2 : 3
                    Smoke.fail(code, "Scoreboard lookup for \(team.title) failed: \(error.localizedDescription)")
                }
            }
            completed = true
        }
        let deadline = Date().addingTimeInterval(65)
        while !completed {
            if Date() >= deadline { task.cancel(); Smoke.fail(2, "The public scoreboard did not respond in time.") }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        print("PASS: Both linked rink teams supplied recent finals from the public scoreboard.")
    }

    static func main() {
        guard CommandLine.arguments.count == 2, ["--scoreboard", "--widget", "--fixture"].contains(CommandLine.arguments[1]) else {
            Smoke.fail(1, "Usage: Tests/run-score-smoke.sh [--fixture]")
        }
        let links = RinkTeamLinks(defaults: UserDefaults(suiteName: "org.icemicetv.test." + UUID().uuidString)!)
        guard let team = links.team(for: 1830), team == links.team(for: 1831) else {
            Smoke.fail(1, "The two Sun Prairie rink associations are missing or inconsistent.")
        }
        let path = "Resources/web/scores-results.js"
        guard let script = try? String(contentsOfFile: path, encoding: .utf8) else { Smoke.fail(1, "Cannot read \(path).") }
        if CommandLine.arguments.contains("--fixture") {
            Smoke.testFixture(script, team)
        } else {
            guard let shaw = links.team(for: 2517) else { Smoke.fail(1, "Wilson Park’s team association is missing.") }
            if CommandLine.arguments.contains("--scoreboard") {
                verifyScoreboard([team, shaw])
            } else {
                let probe = LiveProbe(script: script)
                probe.check(team: team)
                probe.check(team: shaw)
                print("PASS: Both selected-rink team feeds supplied published finals through the web widget.")
            }
        }
    }
}
