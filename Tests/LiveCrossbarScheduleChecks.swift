import Foundation

@main struct LiveCrossbarScheduleChecks {
    static func main() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count >= 2, let zone = TimeZone(identifier: args[0]) else {
            fatalError("Supply the club's IANA time zone, followed by its public Crossbar team games URL(s).")
        }
        for page in args.dropFirst() {
            guard let favorite = ScoreFavorite(kind: .team, name: "Public schedule check",
                        link: "https://gamesheetstats.com/seasons/1/teams/1", clubScheduleLink: page, clubTimeZone: zone) else {
                fatalError("Invalid club team games URL.")
            }
            let games = try await CrossbarSchedule.games(for: favorite)
            precondition(!games.isEmpty && games.contains { $0.startsAt != nil && !$0.location.isEmpty })
            precondition(Set(games.map(\.id)).count == games.count)
            let dayOnly = games.filter { $0.status == .scheduled && $0.startsAt == nil && $0.scheduledDay != nil }
            let addresses = games.filter { $0.address?.first?.isNumber == true }
            print("PASS · \(page) · \(games.count) games · \(dayOnly.count) date-only · \(addresses.count) street addresses")
            if let sample = games.first(where: { $0.opponent == "LDC" && $0.location.contains("New Richmond") }) {
                print("Published sample · \(sample.opponent) · \(sample.location) · \(sample.address ?? "") · \(String(describing: sample.startsAt))")
            }
        }
    }
}
