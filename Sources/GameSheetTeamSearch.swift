import Foundation

/// Team identities published in the selected season's public GameSheet schedule.
enum GameSheetTeamSearch {
    struct Match: Equatable {
        let name: String
        let division: String
        let url: URL
    }

    enum SearchError: LocalizedError {
        case invalidQuery, unavailable, tooBroad

        var errorDescription: String? {
            switch self {
            case .invalidQuery: return "Enter a team name with at least one letter or number."
            case .unavailable: return "GameSheet couldn’t return the teams in this season."
            case .tooBroad: return "Too many games matched. Search for a more specific team name."
            }
        }
    }

    private typealias Object = [String: Any]

    static func teams(season: Int, query: String) async throws -> [Match] {
        try await teams(season: season, query: query, fetch: GameSheetFinals.publicData)
    }

    private static func number(_ value: Any?) -> Int? {
        let text: String
        if let string = value as? String {
            text = string
        } else if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            text = number.stringValue
        } else { return nil }
        guard !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int(text)
    }

    // Age groups and common competition levels are often stored only in division.title.
    // They can narrow a match locally, but cannot reliably drive a team-name search.
    private static func isDivisionTerm(_ key: String) -> Bool {
        let levels: Set<String> = ["a", "aa", "aaa", "b", "bb", "c", "d", "pee", "wee", "peewee",
                                   "squirt", "bantam", "mite", "midget", "division", "tier"]
        if levels.contains(key) || key.allSatisfy(\.isNumber) { return true }
        if key.hasPrefix("u"), key.count > 1, key.dropFirst().allSatisfy(\.isNumber) { return true }
        if key.hasSuffix("u"), key.count > 1, key.dropLast().allSatisfy(\.isNumber) { return true }
        return false
    }

    static func teams(season: Int, query: String, pageSize: Int = 100, maxPages: Int = 15,
                      fetch: (URL) async throws -> Data) async throws -> [Match] {
        let terms = query.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard season > 0, pageSize > 0, maxPages > 0, query.count <= 120, !terms.isEmpty else {
            throw SearchError.invalidQuery
        }
        let keys = terms.map(GameSheetFinals.nameKey)
        // Keep a published level such as “Squirt B-WI, B2-MN” together, including its
        // regional suffixes. Users can also enter a level before the team name.
        let afterLevel = terms.drop { isDivisionTerm(GameSheetFinals.nameKey($0)) }
        let nameWords = afterLevel.prefix { !isDivisionTerm(GameSheetFinals.nameKey($0)) }
        let searchable = nameWords.isEmpty ? terms : Array(nameWords)
        let nameKeys = searchable.map(GameSheetFinals.nameKey)
        let first = searchable[0]
        let alternative = searchable.dropFirst().filter { GameSheetFinals.nameKey($0) != nameKeys[0] }
            .max { $0.count < $1.count }
        var found: [Int: Match] = [:]

        // Both passes use a required word of the team name. A complete second pass
        // therefore covers all name matches, even when the first word hits the page limit.
        func collect(_ search: String) async throws -> Bool {
            var offset = 0
            var previousPageIDs = Set<Int>()
            for _ in 0..<maxPages {
                try Task.checkCancellation()
                var request = URLComponents(string: "https://gamesheetstats.com/api/unified-games/\(season)")!
                request.queryItems = [URLQueryItem(name: "gameSearch", value: search), URLQueryItem(name: "order", value: "desc"),
                                      URLQueryItem(name: "limit", value: String(pageSize)), URLQueryItem(name: "offset", value: String(offset))]
                let data = try await fetch(request.url!)
                try Task.checkCancellation()
                guard let root = try JSONSerialization.jsonObject(with: data) as? Object,
                      root["status"] as? String != "error", let games = root["data"] as? [Object] else { throw SearchError.unavailable }
                if let game = games.first, let id = number(game["gameId"]) ?? number(game["id"]),
                   !previousPageIDs.insert(id).inserted { throw SearchError.unavailable }
                for game in games {
                    for side in ["home", "visitor"] {
                        guard let team = game[side] as? Object, let id = number(team["id"]), id > 0,
                              let title = team["title"] as? String else { continue }
                        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        let division = ((team["division"] as? Object)?["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        let nameKey = GameSheetFinals.nameKey(name)
                        let searchKey = nameKey + GameSheetFinals.nameKey(division)
                        guard !nameKey.isEmpty, nameKeys.allSatisfy(nameKey.contains), keys.allSatisfy(searchKey.contains) else { continue }
                        if let old = found[id], !old.division.isEmpty || division.isEmpty { continue }
                        let url = URL(string: "https://gamesheetstats.com/seasons/\(season)/teams/\(id)/preview")!
                        found[id] = Match(name: name, division: division, url: url)
                    }
                }
                offset += games.count
                let filteredCount = number((root["meta"] as? Object)?["filtered"])
                let atEnd = filteredCount.map { offset >= $0 } ?? (games.count < pageSize)
                if atEnd { return true }
                if games.isEmpty { throw SearchError.unavailable }
                // If the server already reports more pages than this pass can read,
                // switch terms now. Keep IDs and division information seen on this page.
                if let total = filteredCount, total > 0, (total - 1) / pageSize >= maxPages { return false }
            }
            return false
        }

        var complete = try await collect(first)
        if !complete, let alternative { complete = try await collect(alternative) }
        guard complete else { throw SearchError.tooBroad }
        return found.values.sorted { lhs, rhs in
            let names = lhs.name.localizedStandardCompare(rhs.name)
            if names != .orderedSame { return names == .orderedAscending }
            let divisions = lhs.division.localizedStandardCompare(rhs.division)
            if divisions != .orderedSame { return divisions == .orderedAscending }
            return lhs.url.absoluteString < rhs.url.absoluteString
        }
    }
}
