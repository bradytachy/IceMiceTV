import AppKit

/// Owns one picker request. A late provider response can never change a newer selection.
@MainActor
final class WatchScheduleLookup {
    typealias Load = (ScoreFavorite, Date) async throws -> [ScheduledTeamGame]
    private let resolver: ScheduledRinkResolver
    private let load: Load
    private var request: UUID?
    private var task: Task<Void, Never>?

    init(resolver: ScheduledRinkResolver, load: @escaping Load = WatchSchedules.games) {
        self.resolver = resolver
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
                if let game = GameSheetTeamSchedule.next(in: games, now: now) {
                    let overlapping = games.filter {
                        $0.id != game.id && game.startsAt != nil && $0.startsAt == game.startsAt &&
                            GameSheetTeamSchedule.next(in: [$0], now: now) != nil
                    }
                    if overlapping.isEmpty {
                        present(self.context(for: game, favorite: favorite))
                    } else {
                        present(.init(title: favorite.name, detail: "The schedules list different games at the same time. Check the opponent and choose the rink.", match: .manual))
                    }
                } else {
                    present(.init(title: favorite.name, detail: "No live or upcoming game was found in the next four weeks. You can still choose a rink.", match: .manual))
                }
            } catch {
                guard let self, self.request == token, !Task.isCancelled else { return }
                present(.init(title: favorite.name, detail: "Schedule unavailable. " + error.localizedDescription, match: .manual))
            }
        }
    }

    private func context(for game: ScheduledTeamGame, favorite: ScoreFavorite) -> RinkChooser.TeamContext {
        var lines: [String] = []
        if let date = game.startsAt {
            let stamp = DateFormatter()
            stamp.dateStyle = .medium
            stamp.timeStyle = .short
            lines.append((game.status == .live ? "Live · " : "Scheduled · ") + stamp.string(from: date))
        }
        if let day = game.scheduledDay, game.startsAt == nil {
            let stamp = DateFormatter()
            stamp.timeZone = favorite.clubTimeZone ?? .current
            stamp.dateStyle = .medium
            lines.append(stamp.string(from: day.start) + " · Time TBD")
        }
        if !game.location.isEmpty { lines.append(game.location) }
        let match: RinkChooser.TeamContext.Match
        switch resolver.resolve(location: game.location, address: game.address) {
        case .exact(let id):
            match = game.startsAt == nil ? .candidates([id]) : .exact(id)
        case .candidates(let ids):
            match = .candidates(ids)
            lines.append("Confirm the ice sheet for this game.")
        case .unmatched:
            match = .manual
            lines.append(game.location.isEmpty ? "The rink hasn’t been posted. Choose a rink if you know it." : "No matching live feed was found. You can search all rinks.")
        }
        return .init(title: favorite.name + " vs. " + game.opponent,
                     detail: lines.joined(separator: "\n"), match: match)
    }
}

enum WatchSchedules {
    typealias Fetch = (ScoreFavorite, Date) async throws -> [ScheduledTeamGame]

    static func games(_ favorite: ScoreFavorite, _ now: Date) async throws -> [ScheduledTeamGame] {
        try await games(favorite, now, gameSheet: { try await GameSheetTeamSchedule.games(for: $0, now: $1) },
                        club: { favorite, _ in try await CrossbarSchedule.games(for: favorite) })
    }

    static func games(_ favorite: ScoreFavorite, _ now: Date, gameSheet: @escaping Fetch,
                      club: @escaping Fetch) async throws -> [ScheduledTeamGame] {
        guard favorite.clubScheduleURL != nil else { return try await gameSheet(favorite, now) }
        async let primary = result { try await gameSheet(favorite, now) }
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
            // Club pages can supply a street address while GameSheet identifies an individual sheet.
            games.append(ScheduledTeamGame(id: game.id, opponent: game.opponent, startsAt: time,
                                            location: game.location.isEmpty ? club.location : game.location,
                                            address: game.address ?? club.address,
                                            status: finished && game.status != .live ? club.status : game.status))
        }
        return games + remaining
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
