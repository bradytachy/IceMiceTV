import Foundation

/// A read-only comparison of the production Watch reader with the public GameSheet schedule.
/// Run with a UTC reference and one or more SEASON:TEAM registrations.
@main private enum LiveTeamScheduleChecks {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func main() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        let iso = ISO8601DateFormatter(), fractional = ISO8601DateFormatter()
        fractional.formatOptions.insert(.withFractionalSeconds)
        guard let rawTime = args.first, let now = iso.date(from: rawTime), args.count >= 2 else {
            throw Failure("Usage: LiveTeamScheduleChecks UTC_REFERENCE SEASON:TEAM [SEASON:TEAM ...]")
        }
        for spec in args.dropFirst() {
            let components = spec.split(separator: ":")
            guard components.count == 2, let season = Int(components[0]), season > 0,
                  let team = Int(components[1]), team > 0,
                  let favorite = ScoreFavorite(kind: .team, name: "Schedule check",
                      link: "https://gamesheetstats.com/seasons/\(season)/teams/\(team)/preview") else {
                throw Failure("Invalid public season and team registration.")
            }
            // The independent check deliberately uses the team's entire small competition
            // schedule. The production lookup filters by venue calendar date and paginates.
            var url = URLComponents(string: "https://gamesheetstats.com/api/unified-games/\(season)")!
            url.queryItems = [URLQueryItem(name: "team", value: String(team)), URLQueryItem(name: "order", value: "desc"),
                              URLQueryItem(name: "limit", value: "100"), URLQueryItem(name: "offset", value: "0")]
            let bytes = try await GameSheetFinals.publicData(url.url!)
            guard let root = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                  let rows = root["data"] as? [[String: Any]], !rows.isEmpty, rows.count < 100 else {
                throw Failure("Choose a published competition registration with 1–99 games for this check.")
            }
            var expected: [String: (status: ScheduledTeamGame.Status, start: Date, location: String, opponent: String)] = [:]
            var published = 0
            for row in rows {
                guard let away = row["visitor"] as? [String: Any], let home = row["home"] as? [String: Any] else { continue }
                func digits(_ field: Any?) -> String { field.map { String(describing: $0) } ?? "" }
                guard digits(away["id"]) == String(team) || digits(home["id"]) == String(team) else { continue }
                published += 1
                let other = digits(away["id"]) == String(team) ? home : away
                guard let opponent = other["title"] as? String, let opponentID = Int(digits(other["id"])), opponentID > 0,
                      !opponent.lowercased().hasPrefix("tbd"), let raw = row["timeStampZulu"] as? String,
                      let start = iso.date(from: raw) ?? fractional.date(from: raw),
                      let status = row["status"] as? String else { continue }
                let instant = start.timeIntervalSince(now)
                guard (-129600...28 * 86400).contains(instant) else { continue }
                let classification: ScheduledTeamGame.Status
                switch status.lowercased() {
                case "scheduled", "upcoming":
                    guard instant >= -5400 else { continue }
                    classification = .scheduled
                case "live", "in_progress", "in progress", "in-progress":
                    guard (-21600...900).contains(instant) else { continue }
                    classification = .live
                case "final", "final/ot", "final/so", "completed": classification = .final
                case "postponed", "suspended": classification = .postponed
                case "canceled", "cancelled": classification = .canceled
                default: continue
                }
                let gameID = digits(row["gameId"] ?? row["id"])
                expected["\(season)/\(gameID)"] = (classification, start,
                    (row["location"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines), opponent)
            }
            let actual = try await GameSheetTeamSchedule.games(for: favorite, now: now)
            guard published > 0, Set(actual.map(\.id)) == Set(expected.keys), actual.allSatisfy({ game in
                guard let original = expected[game.id] else { return false }
                return original.start == game.startsAt && original.status == game.status
                    && original.location == game.location && original.opponent == game.opponent
            }) else { throw Failure("Watch results differ from the published team schedule for \(spec).") }
            if let next = GameSheetTeamSchedule.next(in: actual, now: now) {
                print("PASS · \(spec): \(published) published games, next \(next.id) vs \(next.opponent), \(next.location).")
            } else {
                print("PASS · \(spec): \(published) published games, no eligible current or upcoming game.")
            }
        }
    }
}
