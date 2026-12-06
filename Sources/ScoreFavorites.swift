import Foundation

struct ScoreFavorite: Equatable, Identifiable {
    enum Kind: String { case team, league }
    struct Registration: Codable, Equatable {
        let season: Int, team: Int
        let title: String
        var id: String { "seasons/\(season)/teams/\(team)" }
        var url: URL { URL(string: "https://gamesheetstats.com/\(id)/preview")! }
        init?(url: URL, title: String) {
            guard let clean = GameSheetScores.destination(for: url) else { return nil }
            let path = clean.pathComponents
            guard path.count >= 5, path[1] == "seasons", path[3] == "teams", !title.isEmpty,
                  let season = Int(path[2]), season > 0, let team = Int(path[4]), team > 0 else { return nil }
            self.season = season
            self.team = team
            self.title = String(title.prefix(240))
        }
        var valid: Bool { season > 0 && team > 0 && !title.isEmpty && title.count <= 240 }
    }
    var additional: [Registration] = []
    var sourceIDs: Set<String> { Set([id] + additional.map(\.id)) }
    var sources: [ScoreFavorite] {
        var primary = self
        primary.additional = []
        return [primary] + additional.compactMap { ScoreFavorite(kind: .team, name: name, link: $0.url.absoluteString, division: division) }
    }
    private enum Scope: String { case seasons, leagues }

    let kind: Kind
    let name: String
    let division: String
    let clubScheduleURL: URL?
    let clubTimeZone: TimeZone?
    private let scope: Scope
    private let scopeID: Int
    private let teamID: Int?
    var hasTeamID: Bool { teamID != nil }

    init?(kind: Kind, name: String, link: String, division: String = "",
          clubScheduleLink: String = "", clubTimeZone: TimeZone = .current) {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let level = kind == .team ? division.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        guard !label.isEmpty, label.count <= 120, level.count <= 120,
              !(label + level).unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              let url = GameSheetScores.pastedLink(link) else { return nil }
        let path = url.path.split(separator: "/")
        guard path.count >= 2, let scope = Scope(rawValue: String(path[0])),
              let scopeID = Int(path[1]), scopeID > 0 else { return nil }
        var teamID: Int?
        if kind == .team {
            guard !GameSheetFinals.nameKey(label).isEmpty else { return nil }
            let filters = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let rawID = path.count >= 4 && path[2] == "teams" ? String(path[3]) : filters.first { $0.name == "filter[team]" }?.value
            if let rawID {
                guard !rawID.isEmpty, rawID.utf8.allSatisfy({ (48...57).contains($0) }),
                      let id = Int(rawID), id > 0 else { return nil }
                teamID = id
            }
        }
        self.kind = kind
        self.name = label
        self.division = level
        self.scope = scope
        self.scopeID = scopeID
        self.teamID = teamID
        let clubLink = clubScheduleLink.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clubLink.isEmpty {
            guard kind == .team, let url = Self.clubURL(clubLink) else { return nil }
            self.clubScheduleURL = url
            self.clubTimeZone = clubTimeZone
        } else {
            self.clubScheduleURL = nil
            self.clubTimeZone = nil
        }
    }

    /// Crossbar clubs have custom domains. Keep only a public team games path.
    static func clubURL(_ link: String) -> URL? {
        guard link.utf8.count <= 1024, !link.contains("\\"),
              let parts = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443, parts.query == nil, parts.fragment == nil,
              let host = parts.host?.lowercased(), host.utf8.count <= 253 else { return nil }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let last = labels.last, last.utf8.allSatisfy({ (97...122).contains($0) }),
              last.count >= 2, !["local", "localhost", "internal", "test", "invalid", "onion"].contains(String(last)),
              labels.allSatisfy({ label in
                  !label.isEmpty && label.count <= 63 && label.first != "-" && label.last != "-" &&
                  label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
              }) else { return nil }
        let path = parts.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
        let route = path.last == "" ? Array(path.dropLast()) : path
        guard route.count == 3 || (route.count == 4 && route[3] == "games"),
              route[0].isEmpty, route[1] == "team", !route[2].isEmpty,
              route[2].utf8.allSatisfy({ (48...57).contains($0) }), let id = Int(route[2]), id > 0 else { return nil }
        return URL(string: "https://\(host)/team/\(id)/games")
    }

    var id: String {
        let source = "\(scope.rawValue)/\(scopeID)"
        guard kind == .team else { return source }
        if let teamID { return "\(source)/teams/\(teamID)" }
        return "\(source)/names/\(GameSheetFinals.nameKey(name))/\(GameSheetFinals.nameKey(division))"
    }

    var gamesURL: URL {
        var page = URLComponents(string: "https://gamesheetstats.com/\(scope.rawValue)/\(scopeID)/games")!
        var fields = [URLQueryItem(name: "filter[status]", value: "completed")]
        if kind == .team {
            fields.append(teamID.map { URLQueryItem(name: "filter[team]", value: String($0)) }
                ?? URLQueryItem(name: "filter[query]", value: name))
        }
        page.queryItems = fields
        page.percentEncodedQuery = page.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return page.url!
    }

    struct TickerEntry {
        let key: String
        let title: String
        let url: URL

        var gamesURL: URL {
            var page = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            page.path = page.path.replacingOccurrences(of: "/ticker", with: "/games")
            return page.url!
        }
    }

    var tickerEntries: [TickerEntry] {
        guard kind == .team else { return [] }
        return sources.compactMap { registration in
            guard registration.scope == .seasons, let team = registration.teamID else { return nil }
            let key = registration.id
            var page = URLComponents(string: "https://gamesheetstats.com/seasons/\(registration.scopeID)/ticker")!
            page.queryItems = [URLQueryItem(name: "filter[team]", value: String(team))]
            let title = additional.first(where: { $0.id == key })?.title ?? "Primary registration · Season \(registration.scopeID)"
            return TickerEntry(key: key, title: title, url: page.url!)
        }
    }

    private struct FinalIdentity: Hashable { let time: Date, opponent: String, scored: Int, allowed: Int }

    func recent() async throws -> [GameSheetFinals.Row] {
        try await recent(fetch: GameSheetFinals.publicData)
    }

    func recent(fetch: (URL) async throws -> Data) async throws -> [GameSheetFinals.Row] {
        if !additional.isEmpty {
            var rows: [GameSheetFinals.Row] = [], lastError: Error?
            for registration in sources {
                try Task.checkCancellation()
                do { rows += try await registration.recent(fetch: fetch) }
                catch { lastError = error }
            }
            try Task.checkCancellation()
            if rows.isEmpty, let lastError { throw lastError }
            if lastError != nil { for i in rows.indices { rows[i].partialHistory = true } }
            var urls = Set<String>(), fixtures = Set<FinalIdentity>()
            return Array(rows.sorted {
                if $0.playedAt == $1.playedAt { return $0.url < $1.url }
                return ($0.playedAt ?? .distantPast) > ($1.playedAt ?? .distantPast)
            }.filter { row in
                guard urls.insert(row.url).inserted else { return false }
                guard let time = row.playedAt, let home = row.favoriteHome else { return true }
                return fixtures.insert(FinalIdentity(time: time, opponent: GameSheetFinals.nameKey(home ? row.away : row.home),
                    scored: home ? row.homeScore : row.awayScore, allowed: home ? row.awayScore : row.homeScore)).inserted
            }.prefix(3))
        }
        let team = kind == .team ? name : nil
        if scope == .seasons {
            return try await GameSheetFinals.read(season: scopeID, name: team, division: division, teamID: teamID, fetch: fetch)
        }
        // A league can contain several concurrent seasons. Its public directory lists
        // season IDs. The game feed and box scores are always addressed by season.
        let directory = URL(string: "https://gamesheetstats.com/api/leagues/\(scopeID)/seasons")!
        let data = try await fetch(directory)
        struct Season: Decodable {
            let id: Int
            let start: String?
            let end: String?
            let isPublic: Bool?
            private enum CodingKeys: String, CodingKey { case id, start, end, isPublic }
            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                if let parsed = try? values.decode(String.self, forKey: .id), let id = Int(parsed) { self.id = id }
                else { id = try values.decode(Int.self, forKey: .id) }
                start = try values.decodeIfPresent(String.self, forKey: .start)
                end = try values.decodeIfPresent(String.self, forKey: .end)
                if let raw = try? values.decode(String.self, forKey: .isPublic) {
                    isPublic = ["1", "true"].contains(raw.lowercased())
                } else if let raw = try? values.decode(Int.self, forKey: .isPublic) {
                    isPublic = raw == 1
                } else { isPublic = try values.decodeIfPresent(Bool.self, forKey: .isPublic) }
            }
        }
        struct Directory: Decodable { var data: [Season]; var status: String? }
        let response = try JSONDecoder().decode(Directory.self, from: data)
        guard response.status != "error" else { throw GameSheetFinals.ReadError.unavailable }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = TimeZone(secondsFromGMT: 0)
        day.dateFormat = "yyyy-MM-dd"
        // A local end date is over everywhere 36 hours after midnight UTC.
        let latestLocalDate = Date().addingTimeInterval(14 * 3600)
        let seasons = response.data.compactMap { season -> (id: Int, until: Date)? in
            guard season.isPublic != false else { return nil }
            // At UTC+14 the season's first local day can already have begun.
            if let start = season.start.flatMap({ day.date(from: String($0.prefix(10))) }), start > latestLocalDate { return nil }
            let lastDay = season.end.flatMap { day.date(from: String($0.prefix(10))) }
            return (season.id, lastDay?.addingTimeInterval(36 * 3600) ?? .distantFuture)
        }.sorted { $0.until > $1.until }
        var seen = Set<Int>()
        var finals: [GameSheetFinals.Row] = []
        for season in seasons {
            try Task.checkCancellation()
            if finals.count == 3, let third = finals.last?.playedAt, season.until < third { break }
            guard season.id > 0 else { throw GameSheetFinals.ReadError.incomplete }
            guard seen.insert(season.id).inserted else { continue }
            finals += try await GameSheetFinals.read(season: season.id, name: team, division: division, teamID: teamID, fetch: fetch)
            finals.sort {
                if $0.playedAt == $1.playedAt { return $0.url > $1.url }
                return ($0.playedAt ?? .distantPast) > ($1.playedAt ?? .distantPast)
            }
            finals = Array(finals.prefix(3))
        }
        return finals
    }
}

struct ScoreFavorites {
    let defaults: UserDefaults
    private let key = "scores.favorites"

    var all: [ScoreFavorite] {
        let stored = defaults.array(forKey: key) ?? []
        var ids = Set<String>()
        return stored.compactMap { entry in
            guard let item = entry as? [String: String], let type = item["kind"], let kind = ScoreFavorite.Kind(rawValue: type),
                  let name = item["name"], let link = item["link"] else { return nil }
            let level = item["division"] ?? ""
            let linked = item["clubTimeZone"].flatMap(TimeZone.init(identifier:)).flatMap { zone in
                ScoreFavorite(kind: kind, name: name, link: link, division: level,
                              clubScheduleLink: item["clubSchedule"] ?? "", clubTimeZone: zone)
            }
            guard var favorite = linked ?? ScoreFavorite(kind: kind, name: name, link: link, division: level),
                  ids.insert(favorite.id).inserted else { return nil }
            if kind == .team, let raw = item["registrations"]?.data(using: .utf8),
               let entries = try? JSONDecoder().decode([ScoreFavorite.Registration].self, from: raw) {
                var known: Set<String> = [favorite.id]
                favorite.additional = entries.filter { $0.valid && known.insert($0.id).inserted }
            }
            return favorite
        }
    }

    func save(_ favorite: ScoreFavorite, replacing oldID: String? = nil) {
        var items = all
        guard !items.contains(where: { $0.id != oldID && $0.id != favorite.id && !$0.sourceIDs.isDisjoint(with: favorite.sourceIDs) }) else { return }
        let index = items.prefix { $0.id != (oldID ?? favorite.id) }.filter { $0.id != favorite.id }.count
        items.removeAll { $0.id == oldID || $0.id == favorite.id }
        items.insert(favorite, at: min(index, items.count))
        write(items)
    }

    func remove(_ id: String) { write(all.filter { $0.id != id }) }

    private func write(_ items: [ScoreFavorite]) {
        defaults.set(items.map { favorite in
            var item = ["kind": favorite.kind.rawValue, "name": favorite.name, "division": favorite.division,
                        "link": favorite.gamesURL.absoluteString]
            if !favorite.additional.isEmpty, let data = try? JSONEncoder().encode(favorite.additional) {
                item["registrations"] = String(decoding: data, as: UTF8.self)
            }
            item["clubSchedule"] = favorite.clubScheduleURL?.absoluteString
            item["clubTimeZone"] = favorite.clubTimeZone?.identifier
            return item
        }, forKey: key)
    }
}
