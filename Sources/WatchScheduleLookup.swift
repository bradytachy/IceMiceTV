import AppKit

/// Owns one picker request. A late provider response can never change a newer selection.
@MainActor
final class WatchScheduleLookup {
    typealias Load = (ScoreFavorite, Date) async throws -> [ScheduledTeamGame]
    private let resolver: ScheduledRinkResolver
    private let load: Load
    private let preferences: UserDefaults?
    private var request: UUID?
    private var task: Task<Void, Never>?

    init(resolver: ScheduledRinkResolver, preferences: UserDefaults? = nil, load: @escaping Load = WatchSchedules.games) {
        self.resolver = resolver
        self.preferences = preferences
        self.load = load
    }

    func cancel() {
        request = nil
        task?.cancel()
        task = nil
    }

    func start(_ favorite: ScoreFavorite, now: Date = Date(), present: @escaping (RinkChooser.TeamContext) -> Void) {
        cancel()
        let token = UUID()
        request = token
        present(.init(title: favorite.name, detail: "Checking the team’s schedule…", match: .loading))
        task = Task { [weak self, load] in
            do {
                let games = try await load(favorite, now)
                guard let self, self.request == token, !Task.isCancelled else { return }
                switch WatchSchedules.featured(in: games, now: now) {
                case .game(let game):
                    present(self.context(for: game, favorite: favorite))
                case .conflicting:
                    present(.init(title: favorite.name, detail: "The schedules list different games at the same time. Check the opponent and choose the rink.", match: .manual))
                case .empty:
                    present(.init(title: favorite.name, detail: "No live or upcoming game was found in the next four weeks. You can still choose a rink.", match: .manual))
                }
            } catch {
                guard let self, self.request == token, !Task.isCancelled else { return }
                present(.init(title: favorite.name, detail: "Schedule unavailable. " + error.localizedDescription, match: .manual))
            }
        }
    }

    /// Scores already resolved the schedule; use that same fixture without a second request.
    func start(_ favorite: ScoreFavorite, game: ScheduledTeamGame) -> RinkChooser.TeamContext {
        cancel()
        request = UUID()
        return context(for: game, favorite: favorite, fromScores: true)
    }

    private func context(for game: ScheduledTeamGame, favorite: ScoreFavorite, fromScores: Bool = false) -> RinkChooser.TeamContext {
        var lines: [String] = []
        if let time = game.displayTime(in: favorite.clubTimeZone ?? .current) {
            lines.append((game.status == .live ? "Live · " : "Scheduled · ") + time)
        }
        let venue = resolver.match(location: game.location, address: game.address, sheet: game.sheet)
        if !venue.displayLocation.isEmpty { lines.append(venue.displayLocation) }
        let match: RinkChooser.TeamContext.Match
        var preference: RinkChooser.TeamContext.SheetPreference?
        switch venue.resolution {
        case .exact(let id):
            // With a pending time, a published sheet still identifies the right feed.
            let dateOnlyBuilding = !fromScores && game.startsAt == nil && venue.preferenceVenueKey != nil
            match = dateOnlyBuilding ? .candidates([id]) : .exact(id)
        case .candidates(let ids):
            match = .candidates(ids)
            if let venueKey = venue.preferenceVenueKey {
                preference = sheetPreference(favorite: favorite.id, venueKey: venueKey, candidates: ids)
            }
            lines.append(preference?.savedID == nil ? "Confirm the ice sheet for this game." : "Your saved sheet is selected.")
        case .unmatched:
            match = .manual
            lines.append(game.location.isEmpty ? "The rink hasn’t been posted. Choose a rink if you know it." : "No matching live feed was found. You can search all rinks.")
        }
        return .init(title: favorite.name + " vs. " + game.opponent,
                     detail: lines.joined(separator: "\n"), match: match, sheetPreference: preference,
                     search: venue.venueName == nil ?
                        [game.location.isEmpty ? game.address ?? "" : game.location, game.sheet ?? ""].filter { !$0.isEmpty }.joined(separator: " ") :
                        venue.displayLocation)
    }

    private func sheetPreference(favorite: String, venueKey: String, candidates: [Int]) -> RinkChooser.TeamContext.SheetPreference? {
        guard let preferences, let token = request else { return nil }
        let key = "watch.preferredSheets"
        let records = preferences.dictionary(forKey: key) as? [String: [String: Int]] ?? [:]
        let saved = records[favorite]?[venueKey].flatMap { candidates.contains($0) ? $0 : nil }
        return .init(savedID: saved) { [weak self] id in
            guard self?.request == token else { return }
            if let id, !candidates.contains(id) { return }
            var records = preferences.dictionary(forKey: key) as? [String: [String: Int]] ?? [:]
            var venues = records[favorite] ?? [:]
            venues[venueKey] = id
            records[favorite] = venues.isEmpty ? nil : venues
            if records.isEmpty { preferences.removeObject(forKey: key) }
            else { preferences.set(records, forKey: key) }
        }
    }
}

enum WatchSchedules {
    enum Featured { case game(ScheduledTeamGame), conflicting, empty }

    static func featured(in games: [ScheduledTeamGame], now: Date) -> Featured {
        guard let game = GameSheetTeamSchedule.next(in: games, now: now) else { return .empty }
        let conflict = games.contains {
            $0.id != game.id && game.startsAt != nil && $0.startsAt == game.startsAt &&
                GameSheetTeamSchedule.next(in: [$0], now: now) != nil
        }
        return conflict ? .conflicting : .game(game)
    }

    typealias Fetch = (ScoreFavorite, Date) async throws -> [ScheduledTeamGame]

    static func games(_ favorite: ScoreFavorite, _ now: Date) async throws -> [ScheduledTeamGame] {
        try await games(favorite, now, gameSheet: { try await GameSheetTeamSchedule.games(for: $0, now: $1) },
                        club: { favorite, _ in try await CrossbarSchedule.games(for: favorite) })
    }

    static func games(_ favorite: ScoreFavorite, _ now: Date, gameSheet: @escaping Fetch,
                      club: @escaping Fetch) async throws -> [ScheduledTeamGame] {
        @Sendable func registeredGames() async throws -> [ScheduledTeamGame] {
            var games: [ScheduledTeamGame] = [], lastError: Error?
            for source in favorite.sources {
                try Task.checkCancellation()
                do { games = reconcile(games, try await gameSheet(source, now)) }
                catch { lastError = error }
            }
            try Task.checkCancellation()
            if GameSheetTeamSchedule.next(in: games, now: now) == nil, let lastError { throw lastError }
            return games
        }
        guard favorite.clubScheduleURL != nil else { return try await registeredGames() }
        async let primary = result { try await registeredGames() }
        async let secondary = result { try await club(favorite, now) }
        let sources = await (primary, secondary)
        try Task.checkCancellation()
        switch sources {
        case let (.success(registered), .success(season)):
            return reconcile(registered, season)
        case let (.success(available), .failure(error)), let (.failure(error), .success(available)):
            guard GameSheetTeamSchedule.next(in: available, now: now) != nil else { throw error }
            return available
        case let (.failure(error), .failure(_)):
            throw error
        }
    }

    private static func result(_ operation: () async throws -> [ScheduledTeamGame]) async -> Result<[ScheduledTeamGame], Error> {
        do { return .success(try await operation()) } catch { return .failure(error) }
    }

    /// Match the same opponent and kickoff before combining two independent schedules.
    /// A published final, postponement, or cancellation supersedes the club's original fixture.
    static func reconcile(_ registered: [ScheduledTeamGame], _ season: [ScheduledTeamGame]) -> [ScheduledTeamGame] {
        func venueWords(_ name: String) -> [Substring] {
            name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                         locale: Locale(identifier: "en_US_POSIX"))
                .split { !$0.isLetter && !$0.isNumber }
        }
        var remaining = season
        var games: [ScheduledTeamGame] = []
        for game in registered {
            guard let time = game.startsAt else { games.append(game); continue }
            let opponent = teamKeys(game.opponent)
            let matches = remaining.indices.filter { i in
                let club = remaining[i]
                guard !opponent.isDisjoint(with: teamKeys(club.opponent)) else { return false }
                if let clubTime = club.startsAt { return abs(clubTime.timeIntervalSince(time)) <= 300 }
                // Clubs can replace the kickoff with a final score. Only pair that date-only
                // result when this opponent played exactly once that day on both schedules.
                guard [.final, .canceled, .postponed].contains(club.status),
                      let day = club.scheduledDay, time >= day.start, time < day.end else { return false }
                let clubMeetings = season.filter {
                    $0.scheduledDay == day && !opponent.isDisjoint(with: teamKeys($0.opponent))
                }
                let registeredMeetings = registered.filter {
                    guard let kickoff = $0.startsAt else { return false }
                    return kickoff >= day.start && kickoff < day.end && !opponent.isDisjoint(with: teamKeys($0.opponent))
                }
                return clubMeetings.count == 1 && registeredMeetings.count == 1
            }
            guard matches.count == 1, let index = matches.first else { games.append(game); continue }
            let club = remaining.remove(at: index)
            let finished = [ScheduledTeamGame.Status.final, .postponed, .canceled].contains(club.status)
            // For the same fixture, either provider can expand the city or arena with its sheet.
            // Retain GameSheet's spelling when the published locations disagree.
            let primary = venueWords(game.location), secondary = venueWords(club.location)
            let expandsLocation = secondary.count > primary.count && secondary.starts(with: primary)
            games.append(ScheduledTeamGame(id: game.id, opponent: game.opponent, startsAt: time,
                                            location: expandsLocation ? club.location : game.location,
                                            address: game.address ?? club.address,
                                            status: finished && game.status != .live ? club.status : game.status,
                                            sourceURL: game.sourceURL ?? club.sourceURL, sheet: game.sheet ?? club.sheet))
        }
        return games + remaining
    }

    static func registrationEvidenceGames(_ team: ScoreFavorite) async throws -> [ScheduledTeamGame] {
        async let scheduled = try? GameSheetTeamSchedule.games(for: team)
        async let completed = try? team.recent()
        let (games, finals) = await (scheduled, completed)
        guard games != nil || finals != nil else { throw GameSheetFinals.ReadError.unavailable }
        var result = games ?? []
        var known = Set(result.compactMap(\.sourceURL))
        for row in finals ?? [] {
            guard let home = row.favoriteHome, let date = row.playedAt, let url = URL(string: row.url),
                  known.insert(url).inserted else { continue }
            result.append(ScheduledTeamGame(id: row.url, opponent: home ? row.away : row.home, startsAt: date,
                          location: "", address: nil, status: .final, sourceURL: url))
        }
        return result
    }

    static func evidence(_ tournament: [ScheduledTeamGame], _ club: [ScheduledTeamGame]) -> [ScheduledTeamGame] {
        tournament.filter { game in
            guard let time = game.startsAt else { return false }
            return club.contains { other in
                guard let clubTime = other.startsAt, abs(time.timeIntervalSince(clubTime)) <= 300 else { return false }
                return !teamKeys(game.opponent).isDisjoint(with: teamKeys(other.opponent))
            }
        }
    }

    private static func teamKeys(_ name: String) -> Set<String> {
        let words = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased().split { !$0.isLetter && !$0.isNumber }
        var keys: Set<String> = [words.joined()]
        if words.count >= 3 { keys.insert(String(words.compactMap(\.first))) }
        keys.remove("")
        return keys
    }
}
