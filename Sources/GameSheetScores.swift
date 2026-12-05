import Foundation

enum GameSheetScores {
    static let directory = URL(string: "https://www.gamesheetinc.com/stats")!
    static let sunPrairie = URL(string: "https://gamesheetstats.com/seasons/17096/games?filter%5Bstatus%5D=completed")!
    static let sunPrairieTournamentPage = URL(string: "https://www.gamesheetinc.com/stats?seasonId=17096-sun-prairie-squirt-a-peewee-a-groundhog-games-tournament-dec-5-6-2026&title=Sun%20Prairie%20-%20Squirt%20A%20%2F%20PeeWee%20A%20Groundhog%20Games%20Tournament%20-%20Dec%205-6%2C%202026")!

    private static let statsHosts: Set<String> = ["gamesheetstats.com", "www.gamesheetstats.com", "next.gamesheetstats.com"]

    static func alternatePage(for url: URL) -> URL? {
        guard allowsNavigation(to: url), url.path == sunPrairie.path,
              url.query == nil || url.query == sunPrairie.query else { return nil }
        return sunPrairieTournamentPage
    }

    private static func number(_ text: String) -> Int? {
        guard !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }),
              let value = Int(text), value > 0 else { return nil }
        return value
    }

    /// Recognize public directory links, score widgets and individual game links.
    static func destination(for url: URL) -> URL? {
        guard allowsNavigation(to: url), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = parts.host?.lowercased() else { return nil }
        if !statsHosts.contains(host) {
            for (key, group) in [("seasonId", "seasons"), ("leagueId", "leagues")] {
                guard let item = parts.queryItems?.first(where: { $0.name == key }) else { continue }
                guard let raw = item.value, let id = number(String(raw.prefix(while: { $0 != "-" }))) else { return nil }
                return URL(string: "https://gamesheetstats.com/\(group)/\(id)/games?filter%5Bstatus%5D=completed")
            }
            return url
        }

        let path = parts.path.split(separator: "/").map(String.init)
        guard path.count >= 2, ["seasons", "leagues"].contains(path[0]), let id = number(path[1]),
              !path.contains(".."), !path.contains(".") else { return nil }
        // Keep a shared box score or team page and any filters. A season's landing
        // page, standings, or schedule should open on its results.
        if path.count == 2 || (path.count == 3 && ["schedule", "standings", "scores"].contains(path[2])) {
            parts.path = "/\(path[0])/\(id)/games"
        } else if path[2] == "games" {
            guard path.count == 3 || number(path[3]) != nil else { return nil }
        } else {
            guard path[2] == "teams", path.count >= 4, number(path[3]) != nil else { return nil }
        }
        return parts.url
    }

    static func pastedLink(_ text: String) -> URL? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: value) else { return nil }
        return destination(for: url)
    }

    /// Allow GameSheet's tabs and links when browsing an open stats page.
    static func allowsNavigation(to url: URL) -> Bool {
        guard let host = url.host?.lowercased(), url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return false }
        if statsHosts.contains(host) { return true }
        guard ["gamesheetinc.com", "www.gamesheetinc.com"].contains(host) else { return false }
        let path = url.path.split(separator: "/")
        return path == ["stats"] || path == ["fr", "stats"]
    }
}
