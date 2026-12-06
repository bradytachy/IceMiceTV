import Foundation

struct ScheduledTeamGame: Equatable {
    enum Status { case live, scheduled, final, postponed, canceled }
    let id: String
    let opponent: String
    let startsAt: Date?
    let location: String
    let address: String?
    let status: Status
    /// Bounds of the venue-local calendar day when an organizer has not published a kickoff time.
    var scheduledDay: DateInterval? = nil
    var sourceURL: URL? = nil
    var sheet: String? = nil

    func displayTime(in zone: TimeZone) -> String? {
        guard let date = startsAt ?? scheduledDay?.start else { return nil }
        let stamp = DateFormatter()
        stamp.timeZone = zone
        stamp.dateStyle = .medium
        stamp.timeStyle = startsAt == nil ? .none : .short
        if startsAt == nil { return stamp.string(from: date) + " · Time TBD" }
        return stamp.string(from: date) + " " + (zone.abbreviation(for: date) ?? zone.identifier)
    }
}

enum GameSheetTeamSchedule {
    enum LookupError: LocalizedError {
        case teamLinkRequired, ambiguousTeam, incomplete

        var errorDescription: String? {
            switch self {
            case .teamLinkRequired: return "Choose a team in a GameSheet season or tournament and save its team link to use Watch."
            case .ambiguousTeam: return "Several teams match this favorite. Edit it in Scores and choose its specific GameSheet team link."
            case .incomplete: return "GameSheet returned an incomplete team schedule. Try again or choose a rink manually."
            }
        }
    }

    private typealias Object = [String: Any]
    private static let horizon: TimeInterval = 28 * 86_400
    private static let liveLookback: TimeInterval = 6 * 3_600

    static func games(for favorite: ScoreFavorite, now: Date = Date()) async throws -> [ScheduledTeamGame] {
        try await read(favorite, now: now, fetch: GameSheetFinals.publicData)
    }

    static func next(in games: [ScheduledTeamGame], now: Date = Date()) -> ScheduledTeamGame? {
        games.filter { eligible($0, now: now) }.min(by: precedes)
    }

    private static func eligible(_ game: ScheduledTeamGame, now: Date) -> Bool {
        guard let start = game.startsAt else {
            guard game.status == .scheduled, let day = game.scheduledDay else { return false }
            return day.end > now && day.start.timeIntervalSince(now) <= horizon
        }
        let delay = start.timeIntervalSince(now)
        switch game.status {
        case .live: return (-liveLookback...900).contains(delay)
        case .scheduled: return (-90 * 60...horizon).contains(delay)
        default: return false
        }
    }

    private static func precedes(_ a: ScheduledTeamGame, _ b: ScheduledTeamGame) -> Bool {
        func priority(_ game: ScheduledTeamGame) -> Int {
            switch game.status { case .live: return 0; case .scheduled: return 1; default: return 2 }
        }
        if priority(a) != priority(b) { return priority(a) < priority(b) }
        // A known start within the same local day precedes a time that is still TBD.
        let aTime = a.startsAt ?? a.scheduledDay?.end ?? .distantFuture
        let bTime = b.startsAt ?? b.scheduledDay?.end ?? .distantFuture
        if aTime != bTime { return aTime < bTime }
        if (a.startsAt == nil) != (b.startsAt == nil) { return a.startsAt == nil }
        return a.id < b.id
    }

    private static func integer(_ raw: Any?) -> Int? {
        let s = (raw as? String) ?? (raw as? NSNumber).flatMap {
            CFGetTypeID($0) == CFBooleanGetTypeID() ? nil : $0.stringValue
        }
        guard let s, !s.isEmpty, s.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int(s)
    }

    private struct Side {
        let id: Int
        let name: String
        let division: String

        init?(_ value: Any?) throws {
            if value is NSNull { return nil }
            guard let raw = value as? Object else { throw LookupError.incomplete }
            let title = (raw["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let key = GameSheetFinals.nameKey(title)
            if key.hasPrefix("tbd") || key == "tba" || key == "tobedetermined" { return nil }
            if title.isEmpty, (integer(raw["id"]) ?? 0) == 0 { return nil }
            guard !title.isEmpty, let id = integer(raw["id"]), id > 0 else { throw LookupError.incomplete }
            self.id = id
            name = title
            division = (raw["division"] as? Object)?["title"] as? String ?? ""
        }

        func matches(id wanted: Int?, name wantedName: String, division wantedDivision: String) -> Bool {
            if let wanted { return id == wanted }
            let team = GameSheetFinals.nameKey(name), level = GameSheetFinals.nameKey(division)
            if !wantedDivision.isEmpty, level.isEmpty { return team == wantedName + wantedDivision }
            return (wantedDivision.isEmpty || level == wantedDivision)
                && (team == wantedName || team + level == wantedName)
        }
    }

    static func read(_ favorite: ScoreFavorite, now: Date, pageSize: Int = 100, maxPages: Int = 5,
                     fetch: (URL) async throws -> Data) async throws -> [ScheduledTeamGame] {
        let link = favorite.gamesURL
        let parts = link.path.split(separator: "/")
        guard favorite.kind == .team, parts.count == 3, parts[0] == "seasons", let season = Int(parts[1]) else {
            throw LookupError.teamLinkRequired
        }
        let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let teamID = items.first(where: { $0.name == "filter[team]" })?.value.flatMap { Int($0) }
        let name = GameSheetFinals.nameKey(favorite.name), division = GameSheetFinals.nameKey(favorite.division)
        let word = favorite.name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).first.map(String.init)
        guard pageSize > 0, maxPages > 0, teamID != nil || word != nil else { throw LookupError.incomplete }

        let iso = ISO8601DateFormatter(), fractional = ISO8601DateFormatter()
        fractional.formatOptions.insert(.withFractionalSeconds)
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = TimeZone(secondsFromGMT: 14 * 3_600)
        day.dateFormat = "yyyy-MM-dd"
        // GameSheet filters calendar days in venue time. Compare actual UTC instants after reading.
        var query = [URLQueryItem(name: "order", value: "desc"),
                     URLQueryItem(name: "dateEnd", value: day.string(from: now.addingTimeInterval(horizon))),
                     URLQueryItem(name: "limit", value: String(pageSize))]
        query.append(teamID.map { URLQueryItem(name: "team", value: String($0)) }
                     ?? URLQueryItem(name: "gameSearch", value: word))
        let deadline = ProcessInfo.processInfo.systemUptime + 18
        var offset = 0, expected: Int?
        var seen = Set<Int>(), registrations = Set<Int>(), found: [ScheduledTeamGame] = []
        for _ in 0..<maxPages {
            try Task.checkCancellation()
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw LookupError.incomplete }
            var url = URLComponents(string: "https://gamesheetstats.com/api/unified-games/\(season)")!
            url.queryItems = query + [URLQueryItem(name: "offset", value: String(offset))]
            let data = try await fetch(url.url!)
            try Task.checkCancellation()
            guard let root = try JSONSerialization.jsonObject(with: data) as? Object,
                  root["status"] as? String != "error", let rows = root["data"] as? [Object], rows.count <= pageSize else {
                throw LookupError.incomplete
            }
            let meta = root["meta"] as? Object
            if let raw = meta?["filtered"] ?? meta?["total"] {
                guard let total = integer(raw), total >= offset + rows.count,
                      expected == nil || total == expected else { throw LookupError.incomplete }
                expected = total
            }
            for row in rows {
                guard let gameID = integer(row["gameId"]) ?? integer(row["id"]), gameID > 0,
                      seen.insert(gameID).inserted, let status = row["status"] as? String else { throw LookupError.incomplete }
                let statusKey = GameSheetFinals.nameKey(status)
                let state: ScheduledTeamGame.Status
                switch statusKey {
                case "live", "inprogress": state = .live
                case "scheduled", "upcoming": state = .scheduled
                case "final", "finalot", "finalso", "completed": state = .final
                case "postponed", "suspended": state = .postponed
                case "canceled", "cancelled": state = .canceled
                default: continue
                }
                let selectable = state == .live || state == .scheduled
                let stamp = (row["timeStampZulu"] as? String).flatMap { iso.date(from: $0) ?? fractional.date(from: $0) }
                // Keep recent final and cancellation records for club-calendar reconciliation.
                // None of these records are selectable by next(in:now:).
                if let stamp, !(-36 * 3600...horizon).contains(stamp.timeIntervalSince(now)) { continue }
                let away = try Side(row["visitor"]), home = try Side(row["home"])
                let ours = [away, home].compactMap { $0 }.filter { $0.matches(id: teamID, name: name, division: division) }
                guard let side = ours.first else { continue }
                guard ours.count == 1 else { throw LookupError.ambiguousTeam }
                guard let opponent = away?.id == side.id ? home : away else { continue }
                guard let starts = stamp else {
                    if selectable { throw LookupError.incomplete }
                    continue
                }
                let game = ScheduledTeamGame(id: "\(season)/\(gameID)", opponent: opponent.name, startsAt: starts,
                    location: (row["location"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    address: row["address"] as? String, status: state,
                    sourceURL: URL(string: "https://gamesheetstats.com/seasons/\(season)/games/\(gameID)"), sheet: row["sheet"] as? String)
                if selectable, !eligible(game, now: now) { continue }
                registrations.insert(side.id)
                if registrations.count > 1 { throw LookupError.ambiguousTeam }
                found.append(game)
            }
            offset += rows.count
            if expected.map({ offset == $0 }) ?? (rows.count < pageSize) { return found.sorted(by: precedes) }
            if rows.isEmpty { throw LookupError.incomplete }
        }
        throw LookupError.incomplete
    }
}
