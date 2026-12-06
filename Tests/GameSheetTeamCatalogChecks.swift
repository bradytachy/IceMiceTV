import Foundation

@main
enum GameSheetTeamCatalogChecks {
    private typealias Record = [String: Any]
    private static let day = "2026-12-05"
    private static let peewee: Record = ["id": 604602, "name": "SHAW", "division": "Pee Wee"]
    private static let squirt: Record = ["id": 602127, "name": "SHAW", "division": "Squirt B-WI, B2-MN"]

    private static func event(_ id: Int, _ title: String, _ teams: [Record]) -> Record {
        ["id": id, "title": title, "teams": teams]
    }

    private static func snapshot(_ events: [Record], date: String = day, version: Int = 1) -> Data {
        try! JSONSerialization.data(withJSONObject: ["version": version, "date": date, "events": events])
    }

    private static func registrations() throws {
        let one = event(17096, "Sun Prairie - Squirt A / PeeWee A Groundhog Games", [peewee])
        let two = event(16881, "Joe Swanda Memorial", [squirt])
        let three = event(3400, "North 12U B / 10U A Invitational", [
            ["id": 604602, "name": "SHAW", "division": "Pee Wee"],
            ["id": 19, "name": "Shawinigan", "division": "12U A"],
            ["id": 21, "name": "Étoile de l'Est", "division": "12U A"],
        ])
        let index = try GameSheetTeamCatalog(data: snapshot([three, two, one]))
        for input in ["SHAW Peewee A", "SHAW Pee Wee A", "SHAW 12U A", "SHAW U12 A", "SHAW 12UA"] {
            precondition(index.matches(input).first?.url.absoluteString == "https://gamesheetstats.com/seasons/17096/teams/604602/preview")
        }
        for input in ["SHAW Squirt B", "SHAW U10B", "SHAW 10U B2"] {
            precondition(index.matches(input).map(\.url.absoluteString) == ["https://gamesheetstats.com/seasons/16881/teams/602127/preview"])
        }
        let all = index.matches("SHAW")
        precondition(all.count == 4 && all.last?.name == "Shawinigan")
        precondition(Set(all.filter { $0.name == "SHAW" }.map(\.competition)).count == 3)
        precondition(index.matches("etoile").first?.name == "Étoile de l'Est")
        precondition(index.matches("Unrelated Club").isEmpty && index.matches("").isEmpty)
        precondition(index.matches("Sun Prairie").isEmpty && index.matches("A").isEmpty)
        precondition(index.matches("Pee-Wee A").contains { $0.url.absoluteString == "https://gamesheetstats.com/seasons/17096/teams/604602/preview" })
        precondition(index.matches("Squirt B").contains { $0.url.absoluteString == "https://gamesheetstats.com/seasons/16881/teams/602127/preview" })
        precondition(CatalogMatch.score(query: "SHAW 12U A", name: "SHAW", division: "12U", competition: "12U B / 10U A Cup") == nil)
        precondition(CatalogMatch.score(query: "SHAW 12U A", name: "SHAW", division: "12U", competition: "12U A/B Invitational") == nil)
        precondition(CatalogMatch.score(query: "SHAW 12U A", name: "SHAW", division: "12U B", competition: "12U A Cup") == nil)
        precondition(CatalogMatch.score(query: "SHAW 12U A", name: "SHAW Youth 12U 1A", division: "Division 1 - 12UA", competition: "WAHA") != nil)

        let invalid = [
            snapshot([one], date: "2026-02-29"), snapshot([one], version: 2), snapshot([]), snapshot([one, one]),
            snapshot([event(1, "League", [peewee, peewee])]), snapshot([event(0, "League", [peewee])]),
            snapshot([event(1, "   ", [peewee])]), snapshot([event(1, "League", [["id": -1, "name": "Club", "division": "U12"]])]),
            Data(repeating: 0, count: GameSheetTeamCatalog.maximumBytes + 1)
        ]
        for bytes in invalid { precondition((try? GameSheetTeamCatalog(data: bytes)) == nil) }
    }

    private static func checkedInCatalog() throws {
        let source = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/data/gamesheet-teams.json")
        let bytes = try Data(contentsOf: source)
        let catalog = try GameSheetTeamCatalog(data: bytes)
        if let package = ProcessInfo.processInfo.environment["ICEMICE_TEST_BUNDLE"] {
            let url = URL(fileURLWithPath: package).appendingPathComponent("Contents/Resources/data/gamesheet-teams.json")
            let packaged = try Data(contentsOf: url)
            precondition(packaged == bytes)
        }
        let root = try JSONSerialization.jsonObject(with: bytes) as! Record
        let competitions = root["events"] as! [Record]
        var confirmed = 0
        for event in competitions.prefix(8) {
            let teams = event["teams"] as! [Record]
            // Verify real saved-link IDs against the public records in each bundled event.
            guard let team = teams.first, let name = team["name"] as? String, let id = team["id"] as? Int,
                  let season = event["id"] as? Int, let title = event["title"] as? String else { continue }
            let target = "https://gamesheetstats.com/seasons/\(season)/teams/\(id)/preview"
            precondition(catalog.matches(name).contains { $0.url.absoluteString == target && $0.competition == title })
            confirmed += 1
        }
        precondition(confirmed > 0 && catalog.matches("No Such Club 7a328d04").isEmpty)
        print("PASS · Published catalog dated \(catalog.date) contains routable team registrations.")
    }

    private actor Feed {
        var calls = 0
        var data: Data?
        init(_ data: Data?) { self.data = data }
        func read() throws -> Data {
            calls += 1
            guard let data else { throw URLError(.notConnectedToInternet) }
            return data
        }
        func replace(_ value: Data?) { data = value }
    }

    private static func refresh() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let event = event(1, "League", [peewee])
        let base = try GameSheetTeamCatalog(data: snapshot([event], date: "2026-12-03"))
        let start = ISO8601DateFormatter().date(from: "2026-12-05T12:00:00Z")!
        let feed = Feed(snapshot([event]))
        let updater = TeamCatalogUpdates(folder: directory, fetch: { try await feed.read() })
        async let first = updater.latest(baseline: base, now: start)
        async let simultaneous = updater.latest(baseline: base, now: start)
        let both = await [first, simultaneous]
        precondition(both.compactMap { $0?.date } == [day, day])
        let later = TeamCatalogUpdates(folder: directory, fetch: { try await feed.read() })
        let cached = await later.latest(baseline: base, now: start.addingTimeInterval(86_399))
        let firstCalls = await feed.calls
        precondition(cached?.date == day && firstCalls == 1)
        await feed.replace(snapshot([event], date: "2026-12-04"))
        let old = await later.latest(baseline: base, now: start.addingTimeInterval(86_400))
        let secondCalls = await feed.calls
        precondition(old?.date == day && secondCalls == 2)
        let correctedEvent = self.event(1, "League", [["id": 604602, "name": "Corrected Club", "division": "Pee Wee"]])
        await feed.replace(snapshot([correctedEvent]))
        let corrected = await later.latest(baseline: base, now: start.addingTimeInterval(2 * 86_400))
        precondition(corrected?.date == day && corrected != old && corrected?.matches("Corrected Club").count == 1)
        let reopened = TeamCatalogUpdates(folder: directory, fetch: { try await feed.read() })
        let sameDayCache = await reopened.latest(baseline: old, now: start.addingTimeInterval(2 * 86_400))
        precondition(sameDayCache == corrected)
        await feed.replace(snapshot([event], date: "2030-12-10"))
        let future = await later.latest(baseline: base, now: start.addingTimeInterval(3 * 86_400))
        precondition(future == corrected)
        await feed.replace(nil)
        let offline = await later.latest(baseline: base, now: start.addingTimeInterval(4 * 86_400))
        precondition(offline == corrected)
        let freshOffline = TeamCatalogUpdates(folder: nil, fetch: { try await feed.read() })
        let bundled = await freshOffline.latest(baseline: base, now: start)
        precondition(bundled?.date == base.date)
    }

    static func main() async throws {
        try registrations()
        try checkedInCatalog()
        try await refresh()
        print("PASS · Catalog ranking, age and grade disambiguation, bounded validated data, atomic cache, offline fallback and daily refresh.")
    }
}
