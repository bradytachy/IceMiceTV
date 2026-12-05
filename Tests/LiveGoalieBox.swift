import AppKit

@main enum LiveGoalieBox {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let now = ISO8601DateFormatter().date(from: "2026-12-06T02:00:00Z")!
        for (season,id) in [(17096,604602),(16881,602127)] {
            let rows = try await GameSheetFinals.read(season: season, name: "SHAW", teamID: id, now: now,
                                                     fetch: GameSheetFinals.publicData)
            let selected = rows.first(where: { $0.url.hasSuffix("/3224064") }) ?? rows.first
            guard let game = selected else { fatalError("No confirmed final for this registration") }
            let snapshot = try await GameSheetGoalies.read(game)
            if game.url.hasSuffix("/3224064") {
                precondition(snapshot.shots.first?.contains("for 15 · against 40") == true)
                precondition(snapshot.shots.contains("Team saves · 33 of 40 (82.5%)"))
                precondition(snapshot.goalies.contains(where: { $0.hasPrefix("SHAW · ") && $0.contains("45:00") }))
            }
            print("PASS public box score \(game.url): \(snapshot.shots.count) team statistic lines, \(snapshot.goalies.count) goalie lines.")
        }
    }
}
