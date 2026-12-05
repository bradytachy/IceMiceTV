import Foundation

@main
struct GameSheetTeamSearchChecks {
    private typealias Record = [String: Any]

    static func main() async throws {
        func side(_ id: Any, _ name: String, _ division: String) -> Record {
            ["id": id, "title": name, "division": ["title": division]]
        }
        func game(_ id: Int, _ home: Record, _ visitor: Record) -> Record {
            ["gameId": id, "status": "scheduled", "home": home, "visitor": visitor]
        }
        let ten = side("21", "Harbour", "10U B"), twelve = side(17, "Harbour", "12U A")
        let other = side(101, "Bayside", "Harbour League")
        let rows = [game(1, side(21, "Harbour", ""), other), game(2, other, twelve),
                    game(3, other, ten), game(4, side(true, "Harbour", "Boolean ID"), side("-6", "Harbour", "Bad ID"))]
        func data(_ games: [Record], count: Int) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["data": games, "meta": ["filtered": count]])
        }
        var offsets: [Int] = []
        func fetch(_ url: URL) async throws -> Data {
            let items = Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value!) })
            precondition(url.host == "gamesheetstats.com" && url.path == "/api/unified-games/402")
            precondition(items["gameSearch"]?.lowercased() == "harbour" && items["dateEnd"] == nil)
            let offset = Int(items["offset"]!)!
            let size = Int(items["limit"]!)!
            offsets.append(offset)
            return try data(Array(rows.dropFirst(offset).prefix(size)), count: rows.count)
        }
        let matches = try await GameSheetTeamSearch.teams(season: 402, query: " harbour ", pageSize: 2, fetch: fetch)
        precondition(offsets == [0, 2] && matches.map(\.division) == ["10U B", "12U A"])
        precondition(matches.map(\.url.absoluteString) == ["https://gamesheetstats.com/seasons/402/teams/21/preview",
                                                           "https://gamesheetstats.com/seasons/402/teams/17/preview"])
        let filtered = try await GameSheetTeamSearch.teams(season: 402, query: "Harbour 12U A", fetch: fetch)
        precondition(filtered.count == 1 && filtered[0] == matches[1])
        let accented = try await GameSheetTeamSearch.teams(season: 88, query: "Etoile") { _ in
            try data([game(2, side(22, "Étoile", "Junior"), other)], count: 1)
        }
        precondition(accented.first?.name == "Étoile")
        let empty = try await GameSheetTeamSearch.teams(season: 402, query: "Harbour") { _ in try data([], count: 0) }
        precondition(empty.isEmpty)
        func searchWord(_ url: URL) -> String {
            URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "gameSearch" }!.value!
        }
        let red = side(27, "New Richmond Red", "Pee Wee A")
        let blue = side(39, "New Richmond Blue", "Pee Wee A")
        let different = side(42, "New Albany", "Richmond Pee Wee A")
        var passes: [String] = []
        let narrowed = try await GameSheetTeamSearch.teams(season: 402, query: "New Richmond Pee Wee A", pageSize: 2, maxPages: 1) { url in
            let word = searchWord(url)
            passes.append(word)
            switch word {
            case "New": return try data([game(40, red, different)], count: 10_000)
            case "Richmond": return try data([game(41, blue, different)], count: 1)
            default: fatalError("Used a division term to search for a team")
            }
        }
        precondition(passes == ["New", "Richmond"])
        precondition(Set(narrowed.map(\.name)) == ["New Richmond Red", "New Richmond Blue"])
        let byLevel = try await GameSheetTeamSearch.teams(season: 402, query: "SHAW Squirt B-WI, B2-MN") { url in
            precondition(searchWord(url) == "SHAW")
            return try data([game(70, side(30, "SHAW", "Squirt B-WI, B2-MN"), side(31, "Rink B", "SHAW Squirt B-WI, B2-MN"))], count: 1)
        }
        precondition(byLevel.map(\.name) == ["SHAW"])
        passes = []
        do {
            _ = try await GameSheetTeamSearch.teams(season: 402, query: "New Richmond", pageSize: 1, maxPages: 1) { url in
                passes.append(searchWord(url))
                return try data([game(42, red, blue)], count: 100)
            }
            fatalError("Returned partial results when both name terms exceeded the limit")
        } catch GameSheetTeamSearch.SearchError.tooBroad {}
        precondition(passes == ["New", "Richmond"])
        do {
            _ = try await GameSheetTeamSearch.teams(season: 402, query: "Harbour", pageSize: 1) { _ in try data([rows[0]], count: 2) }
            fatalError("Accepted a page whose offset did not advance")
        } catch GameSheetTeamSearch.SearchError.unavailable {}
        do {
            _ = try await GameSheetTeamSearch.teams(season: 402, query: "Harbour", pageSize: 1, maxPages: 1) { _ in try data([rows[0]], count: 2) }
            fatalError("Presented a truncated result as complete")
        } catch GameSheetTeamSearch.SearchError.tooBroad {}
        do {
            _ = try await GameSheetTeamSearch.teams(season: 0, query: "") { _ in fatalError("Unexpected request") }
            fatalError("Accepted invalid query")
        } catch GameSheetTeamSearch.SearchError.invalidQuery {}
        do {
            _ = try await GameSheetTeamSearch.teams(season: 402, query: "Harbour") { _ in Data(#"{"data":[],"status":"error"}"#.utf8) }
            fatalError("Presented an error as an empty result")
        } catch GameSheetTeamSearch.SearchError.unavailable {}
        print("PASS · Team finder checks for home and away teams, division disambiguation, scheduled games, pagination, and validated public links.")
    }
}
