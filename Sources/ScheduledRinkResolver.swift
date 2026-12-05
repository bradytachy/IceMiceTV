import Foundation

/// Maps the game's published location to the hockey surfaces available in the local player.
struct ScheduledRinkResolver {
    enum Resolution: Equatable {
        case exact(Int)
        case candidates([Int])
        case unmatched

        var surfaceID: Int? {
            guard case .exact(let id) = self else { return nil }
            return id
        }

        var candidateIDs: [Int] {
            switch self {
            case .exact(let id): return [id]
            case .candidates(let ids): return ids
            case .unmatched: return []
            }
        }
    }

    private struct Directory: Decodable {
        struct Site: Decodable {
            struct Feed: Decodable {
                let id: Int
                let name, sports, modes: String
            }
            let name: String
            let city, state, address: String?
            let surfaces: [Feed]
        }
        let venues: [Site]
    }

    private struct Sheet {
        let id: Int
        let canTune: Bool
        let names: [[String]]

        func matches(_ input: [String]) -> Bool {
            let words = ScheduledRinkResolver.sheetWords(input)
            guard !words.isEmpty else { return false }
            if names.contains(words) { return true }
            // "Cardinal" can identify "Cardinal Rink" inside an already identified venue.
            let nouns = ["ice", "rink", "arena"]
            let distinctive = words.filter { !nouns.contains($0) }
            return !distinctive.isEmpty && names.contains { $0.filter { !nouns.contains($0) } == distinctive }
        }
    }

    private struct Site {
        let names: [[String]]
        let city, state, street: [String]
        let sheets: [Sheet]
    }

    private let sites: [Site]

    /// The same surface IDs must exist in both catalog files before they can be offered to the player.
    init(surfaces: [Surface], catalogData: Data? = nil) {
        let data = catalogData ?? Bundle.main.url(forResource: "catalog", withExtension: "js", subdirectory: "data")
            .flatMap { try? Data(contentsOf: $0) }
        guard let data, let directory = Self.directory(data) else { sites = []; return }
        let allowed = Set(surfaces.map(\.id))
        sites = directory.venues.compactMap { venue in
            let sheets: [Sheet] = venue.surfaces.compactMap { feed in
                guard feed.id > 0, Self.words(feed.sports).contains("hockey") else { return nil }
                let canTune = allowed.contains(feed.id) && Self.words(feed.modes).contains("live")
                let aliases = [feed.name] + feed.name.components(separatedBy: " - ")
                return Sheet(id: feed.id, canTune: canTune, names: aliases.map { Self.sheetWords(Self.words($0)) })
            }
            guard !sheets.isEmpty else { return nil }
            let name = Self.words(venue.name)
            guard !name.isEmpty else { return nil }
            let city = Self.words(venue.city ?? ""), state = Self.words(venue.state ?? "")
            let street = Self.streetWords(venue.address ?? "")
            var names = [name]
            // The tournament host publishes this facility name and street at
            // https://www.nryha.net/program/squirt-a-b-mn-b1-c/13777. Both providers must
            // still identify this building. Never associate the alias with a particular team.
            if name == ["new", "richmond", "youth", "hockey", "association"], city == ["new", "richmond"],
               state == ["wisconsin"], street == ["450", "sports", "center", "rd"] {
                names.append(["new", "richmond", "sports", "center"])
            }
            return Site(names: names, city: city, state: state, street: street, sheets: sheets)
        }
    }

    func resolve(location: String, address: String? = nil) -> Resolution {
        guard location.count <= 512, (address?.count ?? 0) <= 512 else { return .unmatched }
        let place = Self.words(location)
        let address = Self.streetWords(address ?? "")
        guard !place.isEmpty || address.first?.first?.isNumber == true else { return .unmatched }
        let hasStreet = address.first?.first?.isNumber == true
        let publishedRegion = Self.region(in: address)
        var named: [(site: Site, sheet: [String])] = []
        var nearby: [Site] = []
        for site in sites {
            let sameStreet = hasStreet && !site.street.isEmpty && address.starts(with: site.street)
            let addressPlace = sameStreet ? Array(address.dropFirst(site.street.count)) : address
            let cityConfirmed = Self.contains(addressPlace, phrase: site.city)
            if hasStreet && !sameStreet { continue }
            if let publishedRegion, publishedRegion != site.state.joined(separator: " ") { continue }
            // If the fixture explicitly supplies a different town, an identical facility name
            // or street does not establish that this is its rink.
            if !addressPlace.isEmpty && !cityConfirmed && !Self.isRegionOnly(addressPlace) { continue }
            if let name = site.names.first(where: { place.starts(with: $0) }) {
                named.append((site, Array(place.dropFirst(name.count))))
            } else if sameStreet && cityConfirmed {
                // A known civic address can identify an alternative building name. Preserve any
                // explicit sheet qualifier, including an unknown one, to avoid tuning the wrong ice.
                if let marker = place.lastIndex(where: { ["rink", "sheet", "pad"].contains($0) }), marker + 1 < place.count {
                    named.append((site, Array(place[marker...])))
                } else if place.isEmpty || place == site.city ||
                    (place.starts(with: site.city) && ["arena", "center", "centre", "complex"].contains(place.last ?? "")) {
                    named.append((site, []))
                } else {
                    named.append((site, place))
                }
            } else if !site.city.isEmpty, place.starts(with: site.city),
                      cityConfirmed || site.city.count > 1 || place.count > site.city.count {
                nearby.append(site)
            }
        }
        guard named.count == 1, let match = named.first else {
            if named.isEmpty { return Self.choices(nearby) }
            let matchingSheets = named.flatMap { site, sheet in
                sheet.isEmpty ? site.sheets : site.sheets.filter { $0.matches(sheet) }
            }
            return matchingSheets.isEmpty ? Self.choices(named.map(\.site)) : Self.choices(matchingSheets)
        }
        let venue = match.site
        let matches = match.sheet.isEmpty ? venue.sheets : venue.sheets.filter { $0.matches(match.sheet) }
        if matches.count == 1, let sheet = matches.first { return sheet.canTune ? .exact(sheet.id) : .unmatched }
        if matches.isEmpty { return Self.choices([venue]) }
        return Self.choices(matches)
    }

    private static func choices(_ sites: [Site]) -> Resolution { choices(sites.flatMap(\.sheets)) }

    private static func choices(_ sheets: [Sheet]) -> Resolution {
        let ids = Set(sheets.filter(\.canTune).map(\.id)).sorted()
        return ids.isEmpty ? .unmatched : .candidates(ids)
    }

    private static func contains(_ words: [String], phrase: [String]) -> Bool {
        guard !phrase.isEmpty, words.count >= phrase.count else { return false }
        return (0...(words.count - phrase.count)).contains { words[$0...].starts(with: phrase) }
    }

    private static func region(in address: [String]) -> String? {
        let place = address.filter { !$0.allSatisfy(\.isNumber) && !["us", "usa", "canada"].contains($0) }
        guard let last = place.last else { return nil }
        if last.count == 2 { return regionsByCode[last] }
        return (1...min(3, place.count)).reversed().map { place.suffix($0).joined(separator: " ") }
            .first { regionCodes[$0] != nil }
    }

    private static func isRegionOnly(_ words: [String]) -> Bool {
        guard let state = region(in: words) else { return false }
        return words.joined(separator: " ") == state || (words.count == 1 && words.first == regionCodes[state])
    }

    private static func directory(_ data: Data) -> Directory? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let prefix = "const catalog = "
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)[...]
        if body.hasPrefix(prefix), body.hasSuffix(";") { body = body.dropFirst(prefix.count).dropLast() }
        return try? JSONDecoder().decode(Directory.self, from: Data(body.utf8))
    }

    private static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func sheetWords(_ input: [String]) -> [String] {
        input.map { ["rinks", "sheet", "sheets", "pad", "pads"].contains($0) ? "rink" : $0 }
    }

    private static func streetWords(_ text: String) -> [String] {
        let shorten = ["road": "rd", "street": "st", "avenue": "ave", "boulevard": "blvd", "drive": "dr"]
        return words(text).map { shorten[$0] ?? $0 }
    }

    private static let regionsByCode = Dictionary(uniqueKeysWithValues: regionCodes.map { ($1, $0) })

    private static let regionCodes: [String: String] = [
        "alabama":"al", "alaska":"ak", "arizona":"az", "arkansas":"ar", "california":"ca", "colorado":"co",
        "connecticut":"ct", "delaware":"de", "district of columbia":"dc", "florida":"fl", "georgia":"ga", "hawaii":"hi",
        "idaho":"id", "illinois":"il", "indiana":"in", "iowa":"ia", "kansas":"ks", "kentucky":"ky",
        "louisiana":"la", "maine":"me", "maryland":"md", "massachusetts":"ma", "michigan":"mi", "minnesota":"mn",
        "mississippi":"ms", "missouri":"mo", "montana":"mt", "nebraska":"ne", "nevada":"nv", "new hampshire":"nh",
        "new jersey":"nj", "new mexico":"nm", "new york":"ny", "north carolina":"nc", "north dakota":"nd",
        "ohio":"oh", "oklahoma":"ok", "oregon":"or", "pennsylvania":"pa", "rhode island":"ri",
        "south carolina":"sc", "south dakota":"sd", "tennessee":"tn", "texas":"tx", "utah":"ut", "vermont":"vt",
        "virginia":"va", "washington":"wa", "west virginia":"wv", "wisconsin":"wi", "wyoming":"wy",
        "alberta":"ab", "british columbia":"bc", "manitoba":"mb", "new brunswick":"nb", "newfoundland and labrador":"nl",
        "northwest territories":"nt", "nova scotia":"ns", "nunavut":"nu", "ontario":"on", "prince edward island":"pe",
        "quebec":"qc", "saskatchewan":"sk", "yukon":"yt"
    ]
}
