import Foundation

// Optional network check against public GameSheet tournament records.
@main
struct LiveFinderSmoke {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private static func check(season: Int, query: String, name: String, division: String, teamID: Int) async throws {
        let matches = try await GameSheetTeamSearch.teams(season: season, query: query)
        let expected = "/seasons/\(season)/teams/\(teamID)"
        let found = matches.filter { match in
            let path = match.url.path
            return (path == expected || path == expected + "/preview") &&
                match.name == name && match.division == division
        }
        guard found.count == 1, let match = found.first else {
            throw Failure("Searching for '\(query)' in season \(season) should find \(name) (\(division)) once with team ID \(teamID).")
        }
        guard let favorite = ScoreFavorite(kind: .team, name: match.name, link: match.url.absoluteString, division: match.division),
              favorite.id == "seasons/\(season)/teams/\(teamID)" else {
            throw Failure("The favorite editor could not save the discovered GameSheet team link.")
        }
        print("PASS · \(name) (\(division)) found in season \(season), team ID \(teamID).")
    }

    static func main() async {
        do {
            try await check(season: 16881, query: "Waterloo", name: "Waterloo Black", division: "Squirt B-WI, B2-MN", teamID: 602129)
            try await check(season: 16881, query: "SHAW", name: "SHAW", division: "Squirt B-WI, B2-MN", teamID: 602127)
            try await check(season: 17096, query: "SHAW", name: "SHAW", division: "Pee Wee", teamID: 604602)
        } catch {
            FileHandle.standardError.write(Data("FAIL · \(error.localizedDescription)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }
}
