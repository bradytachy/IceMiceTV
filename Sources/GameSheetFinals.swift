import Foundation

enum GameSheetFinals {
    struct Row: Equatable {
        let away: String, home: String
        let awayScore: Int, homeScore: Int
        let date: String, url: String, awayDivision: String, homeDivision: String
        var playedAt: Date? = nil
        var favoriteHome: Bool? = nil
        var isShootout = false
        var partialHistory = false
        var awayID: Int? = nil, homeID: Int? = nil
    }

    enum ReadError: Error { case unavailable, incomplete }
    private typealias Object = [String: Any]

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 5
        return URLSession(configuration: config)
    }()

    static func publicData(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https", http.url?.host == "gamesheetstats.com" else { throw ReadError.unavailable }
        return data
    }

    static func recent(season: Int, name: String, division: String? = nil, teamID: Int? = nil) async throws -> [Row] {
        try await read(season: season, name: name, division: division, teamID: teamID, fetch: publicData)
    }

    static func nameKey(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                      locale: Locale(identifier: "en_US_POSIX")).components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }

    private static func integer(_ value: Any?) -> Int? {
        let text = value as? String ?? (value as? NSNumber).flatMap { CFGetTypeID($0) == CFBooleanGetTypeID() ? nil : $0.stringValue }
        guard let text, !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int(text)
    }

    private struct Team {
        let name: String, division: String, id: Int?, goals: Int?
        init(_ value: Any?) throws {
            guard let team = value as? Object, let title = team["title"] as? String,
                  !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ReadError.incomplete }
            name = title.trimmingCharacters(in: .whitespacesAndNewlines)
            division = (team["division"] as? Object)?["title"] as? String ?? ""
            id = integer(team["id"])
            goals = integer(team["goals"])
        }

        func matches(nameKey: String, divisionKey: String, teamID: Int?) throws -> Bool {
            if let teamID {
                guard let id else { throw ReadError.incomplete }
                return id == teamID // A provider team ID identifies the selected team across name changes.
            }
            let teamKey = GameSheetFinals.nameKey(name), levelKey = GameSheetFinals.nameKey(division)
            if levelKey.isEmpty && !divisionKey.isEmpty {
                if teamKey == nameKey + divisionKey || (teamKey == nameKey && teamKey.hasSuffix(divisionKey)) { return true }
                if teamKey == nameKey { throw ReadError.incomplete }
                return false
            }
            return (teamKey == nameKey || teamKey + levelKey == nameKey) && (divisionKey.isEmpty || divisionKey == levelKey)
        }
    }

    // The public games page uses the season's unified-games list. Only this response's
    // scoreboard fields are read. The caller can use the public widget when the schema changes.
    static func read(season: Int, name: String? = nil, division: String? = nil, teamID: Int? = nil,
                     now: Date = Date(), pageSize: Int = 100, maxPages: Int = 5,
                     fetch: (URL) async throws -> Data) async throws -> [Row] {
        let nameKey = name.map(Self.nameKey), divisionKey = Self.nameKey(division ?? "")
        let searchWord = name?.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).first.map(String.init)
        guard season > 0, nameKey?.isEmpty != true, teamID.map({ $0 > 0 && nameKey != nil }) != false, pageSize > 0, maxPages > 0 else {
            throw ReadError.unavailable
        }
        let iso = ISO8601DateFormatter(), fractional = ISO8601DateFormatter()
        fractional.formatOptions.insert(.withFractionalSeconds)
        let localDay = DateFormatter()
        localDay.locale = Locale(identifier: "en_US_POSIX")
        // The endpoint uses venue-local calendar days. Include today at every UTC offset.
        localDay.timeZone = TimeZone(secondsFromGMT: 14 * 3600)
        localDay.dateFormat = "yyyy-MM-dd"
        let endDay = localDay.string(from: now.addingTimeInterval(86400))
        let deadline = ProcessInfo.processInfo.systemUptime + 12
        var offset = 0, previous: Date?, descending = true
        var finals: [Int: (Date, Row)] = [:]
        var firstIDs = Set<Int>()
        let nonfinal: Set<String> = ["scheduled", "upcoming", "live", "in_progress", "unofficial", "postponed",
                                     "cancelled", "canceled", "suspended", "incomplete", "pending"]
        for _ in 0..<maxPages {
            try Task.checkCancellation()
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw ReadError.unavailable }
            var url = URLComponents(string: "https://gamesheetstats.com/api/unified-games/\(season)")!
            var query = [URLQueryItem(name: "order", value: "desc"), URLQueryItem(name: "dateEnd", value: endDay),
                         URLQueryItem(name: "limit", value: String(pageSize)), URLQueryItem(name: "offset", value: String(offset))]
            // Keep the server search broad. The team might have a separate division in the
            // feed or punctuation in its title. A row still has to match the full selection.
            if let teamID {
                query.append(URLQueryItem(name: "team", value: String(teamID)))
            } else if let searchWord {
                query.append(URLQueryItem(name: "gameSearch", value: searchWord))
            }
            url.queryItems = query
            let data = try await fetch(url.url!)
            try Task.checkCancellation()
            guard let root = try JSONSerialization.jsonObject(with: data) as? Object,
                  root["status"] as? String != "error", let games = root["data"] as? [Object] else { throw ReadError.incomplete }
            let meta = root["meta"] as? Object
            let count = integer(meta?["filtered"]) ?? integer(meta?["total"])
            if let count, count < offset + games.count { throw ReadError.incomplete }
            if let first = games.first, let id = integer(first["gameId"]) ?? integer(first["id"]), !firstIDs.insert(id).inserted {
                throw ReadError.incomplete // Offset pagination did not advance.
            }
            for game in games {
                let stamp = (game["timeStampZulu"] as? String).flatMap { iso.date(from: $0) ?? fractional.date(from: $0) }
                if let stamp {
                    if let previous, stamp > previous { descending = false }
                    previous = stamp
                } else { descending = false }
                guard let status = (game["status"] as? String)?.lowercased() else { throw ReadError.incomplete }
                if nonfinal.contains(status) { continue }
                let away = try Team(game["visitor"]), home = try Team(game["home"])
                var favoriteHome: Bool?
                if let nameKey {
                    let a = try away.matches(nameKey: nameKey, divisionKey: divisionKey, teamID: teamID)
                    let h = try home.matches(nameKey: nameKey, divisionKey: divisionKey, teamID: teamID)
                    guard a || h else { continue }
                    if a != h { favoriteHome = h }
                }
                guard ["final", "final/ot", "final/so", "completed"].contains(status),
                      let stamp, let id = integer(game["gameId"]) ?? integer(game["id"]), id > 0,
                      let a = away.goals, let h = home.goals else { throw ReadError.incomplete }
                let label = [game["date"], game["time"]].compactMap { $0 as? String }.filter { !$0.isEmpty }.joined(separator: " ")
                let row = Row(away: away.name, home: home.name, awayScore: a, homeScore: h,
                              date: label.isEmpty ? DateFormatter.localizedString(from: stamp, dateStyle: .medium, timeStyle: .short) : label,
                              url: "https://gamesheetstats.com/seasons/\(season)/games/\(id)",
                              awayDivision: away.division, homeDivision: home.division, playedAt: stamp,
                              favoriteHome: favoriteHome, isShootout: status == "final/so", awayID: away.id, homeID: home.id)
                finals[id] = (stamp, row)
            }
            offset += games.count
            let ranked = finals.sorted { $0.value.0 == $1.value.0 ? $0.key > $1.key : $0.value.0 > $1.value.0 }
            let atEnd = count.map { offset >= $0 } ?? (games.count < pageSize)
            // Cross a timestamp boundary before stopping so tied games have a stable ID ordering.
            if atEnd || (descending && ranked.count >= 3 && previous.map { $0 < ranked[2].value.0 } == true) {
                return ranked.prefix(3).map { $0.value.1 }
            }
            if games.isEmpty { throw ReadError.incomplete }
        }
        throw ReadError.incomplete
    }
}
