import Foundation

/// A public team registration is scoped to one GameSheet season or tournament.
struct GameSheetTeamCatalog: Equatable {
    struct Match: Equatable {
        let name: String
        let division: String
        let competition: String
        let url: URL
    }

    private struct Snapshot: Decodable {
        struct Event: Decodable {
            struct Team: Decodable {
                let id: Int
                let name: String
                let division: String
            }
            let id: Int
            let title: String
            let teams: [Team]
        }
        let version: Int
        let date: String
        let events: [Event]
    }

    private enum Invalid: Error { case catalog, response }
    static let maximumBytes = 8 * 1024 * 1024
    let date: String
    private let registrations: [Match]

    init(data: Data) throws {
        guard data.count <= Self.maximumBytes else { throw Invalid.catalog }
        let snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
        let calendar = Self.calendarDates()
        guard snapshot.version == 1, snapshot.date.count == 10,
              let day = calendar.date(from: snapshot.date), calendar.string(from: day) == snapshot.date,
              snapshot.events.count <= 4096 else { throw Invalid.catalog }
        var seasonIDs = Set<Int>()
        var entries: [Match] = []
        for event in snapshot.events {
            guard event.id > 0, seasonIDs.insert(event.id).inserted,
                  Self.valid(event.title, max: 240), event.teams.count <= 65_536 - entries.count else { throw Invalid.catalog }
            var teamIDs = Set<Int>()
            for team in event.teams {
                guard team.id > 0, teamIDs.insert(team.id).inserted,
                      Self.valid(team.name, max: 120), Self.valid(team.division, max: 120, empty: true) else { throw Invalid.catalog }
                let link = URL(string: "https://gamesheetstats.com/seasons/\(event.id)/teams/\(team.id)/preview")!
                entries.append(Match(name: team.name, division: team.division, competition: event.title, url: link))
            }
        }
        guard !entries.isEmpty else { throw Invalid.catalog }
        date = snapshot.date
        registrations = entries
    }

    func matches(_ text: String) -> [Match] {
        guard text.count <= 120, let query = CatalogMatch.Query(text) else { return [] }
        var ranked: [(score: Int, item: Match)] = []
        for item in registrations {
            if let score = query.score(name: item.name, division: item.division, competition: item.competition) {
                ranked.append((score, item))
            }
        }
        ranked.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            if a.item.name != b.item.name { return a.item.name < b.item.name }
            if a.item.division != b.item.division { return a.item.division < b.item.division }
            if a.item.competition != b.item.competition { return a.item.competition < b.item.competition }
            return a.item.url.absoluteString < b.item.url.absoluteString
        }
        return ranked.map(\.item)
    }

    private static func valid(_ label: String, max: Int, empty: Bool = false) -> Bool {
        (empty || !label.isEmpty) && label.count <= max && label == label.trimmingCharacters(in: .whitespacesAndNewlines)
            && label.rangeOfCharacter(from: .controlCharacters) == nil
    }

    fileprivate static func calendarDates() -> DateFormatter {
        let format = DateFormatter()
        format.calendar = Calendar(identifier: .gregorian)
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "yyyy-MM-dd"
        format.isLenient = false
        return format
    }

    fileprivate static func read(_ url: URL, limit: Int = maximumBytes) -> Data? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let bytes = try? file.read(upToCount: limit + 1), bytes.count <= limit else { return nil }
        return bytes
    }

    private static let base: GameSheetTeamCatalog? = {
        guard let url = Bundle.main.url(forResource: "gamesheet-teams", withExtension: "json", subdirectory: "data"),
              let data = read(url) else { return nil }
        return try? Self(data: data)
    }()

    static func bundled() -> GameSheetTeamCatalog? { base }

    private static let updates = TeamCatalogUpdates(
        folder: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("IceMiceTV/GameSheet", isDirectory: true),
        fetch: fetchSnapshot
    )

    static func latest() async -> GameSheetTeamCatalog? {
        await updates.latest(baseline: bundled())
    }

    private static func fetchSnapshot() async throws -> Data {
        let source = URL(string: "https://raw.githubusercontent.com/bradytachy/IceMiceTV/main/Resources/data/gamesheet-teams.json")!
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        // The same fixed file is requested for every user. Team searches run locally.
        let (stream, response) = try await session.bytes(from: source)
        guard let http = response as? HTTPURLResponse, http.url == source, http.statusCode == 200,
              http.expectedContentLength <= Int64(maximumBytes) else { throw Invalid.response }
        var data = Data()
        if http.expectedContentLength > 0 { data.reserveCapacity(Int(http.expectedContentLength)) }
        for try await byte in stream {
            guard data.count < maximumBytes else { throw Invalid.response }
            data.append(byte)
        }
        return data
    }
}

/// Date-named, atomic files keep an older refresh from overwriting a newer one, even across app processes.
actor TeamCatalogUpdates {
    private let folder: URL?
    private let fetch: () async throws -> Data
    private var inFlight: Task<GameSheetTeamCatalog?, Never>?
    private var lastAttempt: Date?
    private var latestInMemory: GameSheetTeamCatalog?

    init(folder: URL?, fetch: @escaping () async throws -> Data) {
        self.folder = folder
        self.fetch = fetch
    }

    func latest(baseline: GameSheetTeamCatalog?, now: Date = Date()) async -> GameSheetTeamCatalog? {
        if let inFlight { return await inFlight.value }
        let task = Task { await refresh(baseline: baseline, now: now) }
        inFlight = task
        let result = await task.value
        inFlight = nil
        return result
    }

    private func refresh(baseline: GameSheetTeamCatalog?, now: Date) async -> GameSheetTeamCatalog? {
        var best = baseline
        if let memory = latestInMemory, memory.date >= (best?.date ?? "") { best = memory }
        let format = GameSheetTeamCatalog.calendarDates()
        let tomorrow = format.string(from: now.addingTimeInterval(86_400))
        let files = folder.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? []
        for file in files.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) where file.pathExtension == "json" {
            let day = file.deletingPathExtension().lastPathComponent
            guard day >= (best?.date ?? ""), day <= tomorrow,
                  let bytes = GameSheetTeamCatalog.read(file), let cached = try? GameSheetTeamCatalog(data: bytes),
                  cached.date == day else { continue }
            best = cached
            break
        }
        latestInMemory = best
        let stamp = folder?.appendingPathComponent("last-check")
        if let stamp, let data = GameSheetTeamCatalog.read(stamp, limit: 64),
           let time = Double(String(decoding: data, as: UTF8.self)), time.isFinite {
            let recorded = Date(timeIntervalSince1970: time)
            if recorded <= now, recorded > (lastAttempt ?? .distantPast) { lastAttempt = recorded }
        }
        if let previous = lastAttempt, previous <= now, now.timeIntervalSince(previous) < 86_400 { return best }
        lastAttempt = now
        if let folder, let stamp {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? Data(String(now.timeIntervalSince1970).utf8).write(to: stamp, options: .atomic)
        }
        guard let data = try? await fetch(), let incoming = try? GameSheetTeamCatalog(data: data),
              incoming.date >= (best?.date ?? ""), incoming.date <= tomorrow, incoming != best else { return best }
        latestInMemory = incoming
        if let folder {
            do {
                try data.write(to: folder.appendingPathComponent(incoming.date + ".json"), options: .atomic)
                for file in files where file.pathExtension == "json" {
                    let day = file.deletingPathExtension().lastPathComponent
                    if day < incoming.date, day.count == 10, let parsed = format.date(from: day), format.string(from: parsed) == day {
                        try? FileManager.default.removeItem(at: file)
                    }
                }
            } catch { /* The validated in-memory update is usable when the cache is read-only. */ }
        }
        return incoming
    }
}

/// Matches a name and optional hockey level against one public team registration.
enum CatalogMatch {
    struct Query {
        fileprivate let words: [String]
        fileprivate let age: String?
        fileprivate let grade: String?

        init?(_ input: String) {
            let terms = CatalogMatch.tokens(input)
            let levels = terms.filter(CatalogMatch.isAge)
            guard Set(levels).count <= 1 else { return nil }
            age = levels.first
            var words = terms
            var grade: String?
            if let age, let index = words.firstIndex(of: age) {
                words.remove(at: index)
                if words.indices.contains(index), let parsed = CatalogMatch.grade(words[index]) {
                    grade = parsed
                    words.remove(at: index)
                }
            }
            guard age != nil && words.isEmpty || words.contains(where: { $0.count > 1 }) else { return nil }
            self.words = words
            self.grade = grade
        }

        func score(name: String, division: String, competition: String) -> Int? {
            let team = CatalogMatch.tokens(name)
            var exact = 0
            for word in words {
                if team.contains(word) { exact += 1 }
                else if word.count < 2 || !team.contains(where: { $0.hasPrefix(word) }) { return nil }
            }
            // A club name must match the team itself. A venue or tournament title cannot supply it.
            var rank = words.isEmpty ? 0 : team == words ? 100 : (exact == words.count ? 75 : 40)
            guard let age else { return rank }
            let div = CatalogMatch.tokens(division)
            let ages = Set(div.filter(CatalogMatch.isAge) + team.filter(CatalogMatch.isAge))
            guard ages.contains(age) else { return nil }
            rank += 8
            guard let grade else { return rank }
            var grades = CatalogMatch.grades(for: age, in: div).union(CatalogMatch.grades(for: age, in: team))
            // A registration can publish its age in the team name and its grade alone as the division.
            if grades.isEmpty, div.count == 1, let level = CatalogMatch.grade(div[0]) { grades.insert(level) }
            if !grades.isEmpty { return grades.contains(grade) ? rank + 12 : nil }
            // A bare age division ("Pee Wee") can be qualified by an explicit, unambiguous
            // age-and-grade phrase in the competition title. Another age group's grade is irrelevant.
            let titleGrades = CatalogMatch.grades(for: age, in: CatalogMatch.tokens(competition))
            return titleGrades == Set([grade]) ? rank + 4 : nil
        }
    }

    static func clubQuery(_ name: String) -> String {
        Query(name)?.words.joined(separator: " ") ?? name
    }

    static func divisionConflicts(favorite: String, candidate: String, division: String) -> Bool {
        let ours = tokens(favorite), theirs = tokens(candidate + " " + division)
        let wanted = Set(ours.filter(isAge)), offered = Set(theirs.filter(isAge))
        if !wanted.isEmpty && !offered.isEmpty && wanted.isDisjoint(with: offered) { return true }
        for age in wanted {
            let expected = grades(for: age, in: ours)
            var found = grades(for: age, in: theirs)
            let divisionWords = tokens(division)
            if found.isEmpty, divisionWords.count == 1, let tier = grade(divisionWords[0]) { found.insert(tier) }
            if !expected.isEmpty && !found.isEmpty && expected.isDisjoint(with: found) { return true }
        }
        return false
    }

    static func score(query: String, name: String, division: String, competition: String) -> Int? {
        Query(query)?.score(name: name, division: division, competition: competition)
    }

    private static let aliases = ["peewee": "12u", "peewees": "12u", "squirt": "10u", "squirts": "10u"]
    private static let grades: Set<String> = ["aaa", "aa", "a", "a1", "a2", "b", "b1", "b2", "c", "c1", "c2"]

    private static func grade(_ token: String) -> String? {
        // A Wisconsin designation such as "1A" adds the association division before the grade.
        let value = String(token.drop(while: { $0.isNumber }))
        return grades.contains(value) ? value : nil
    }

    private static func isAge(_ token: String) -> Bool {
        token.last == "u" && Int(token.dropLast()).map { (4...24).contains($0) } == true
    }

    private static func tokens(_ text: String) -> [String] {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                  locale: Locale(identifier: "en_US_POSIX"))
        let raw = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        var output: [String] = []
        var i = 0
        while i < raw.count {
            var word = raw[i]
            i += 1
            if word == "pee", i < raw.count, ["wee", "wees"].contains(raw[i]) {
                word = "peewee"
                i += 1
            }
            if let alias = aliases[word] { output.append(alias); continue }
            // Normalize U12, 12U and compact registrations such as 12U1A, 10UB or U12AA.
            let prefixed = word.first == "u"
            let body = prefixed ? word.dropFirst() : word[...]
            let digits = body.prefix(while: { $0.isNumber })
            let tail = body.dropFirst(digits.count)
            if let n = Int(digits), (4...24).contains(n), prefixed || tail.first == "u" {
                let rest = String(prefixed ? tail : tail.dropFirst())
                if rest.isEmpty || grade(rest) != nil {
                    output.append("\(n)u")
                    if !rest.isEmpty { output.append(rest) }
                    continue
                }
            }
            output.append(word)
        }
        return output
    }

    private static func grades(for age: String, in terms: [String]) -> Set<String> {
        var found = Set<String>()
        for index in terms.indices where terms[index] == age {
            var tail = terms[(index + 1)...]
            guard let first = tail.first, let g = grade(first) else { continue }
            found.insert(g)
            tail = tail.dropFirst()
            // Shared brackets can be printed as "Squirt B-WI, B2-MN" or "12U A / B".
            while let word = tail.first {
                if let g = grade(word) { found.insert(g) }
                else if !["wi", "mn", "and", "or"].contains(word) { break }
                tail = tail.dropFirst()
            }
        }
        return found
    }
}
