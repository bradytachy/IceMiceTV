import Foundation

/// Public, read-only team game schedules on a club's Crossbar site.
enum CrossbarSchedule {
    enum LookupError: LocalizedError {
        case unavailable, unrecognized, unknownYear

        var errorDescription: String? {
            switch self {
            case .unavailable: return "The public club schedule could not be opened."
            case .unrecognized: return "This club’s team games page could not be read. Open the club schedule to check it."
            case .unknownYear: return "This club has not published enough date information to place these games in a season."
            }
        }
    }

    private static let byteLimit = 2_000_000
    private final class Redirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            guard let original = task.originalRequest?.url, let dest = request.url,
                  let page = ScoreFavorite.clubURL(dest.absoluteString), page.path == original.path else {
                completionHandler(nil)
                return
            }
            func domain(_ url: URL) -> String {
                let host = url.host?.lowercased() ?? ""
                return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            }
            completionHandler(domain(page) == domain(original) ? request : nil)
        }
    }

    static func games(for favorite: ScoreFavorite) async throws -> [ScheduledTeamGame] {
        guard let url = favorite.clubScheduleURL, let zone = favorite.clubTimeZone else { throw LookupError.unavailable }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        let session = URLSession(configuration: config, delegate: Redirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.mimeType?.lowercased() == "text/html", http.expectedContentLength <= byteLimit else {
            throw LookupError.unavailable
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < byteLimit else { throw LookupError.unavailable }
            data.append(byte)
        }
        try Task.checkCancellation()
        return try read(data, page: url, timeZone: zone)
    }

    private static func text(_ node: XMLNode?) -> String {
        (node?.stringValue ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func capture(_ pattern: String, _ string: String) -> [String]? {
        guard let range = string.range(of: pattern, options: .regularExpression) else { return nil }
        return string[range].components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty }
    }

    private static func map(_ row: XMLNode) throws -> (venue: String, address: String?) {
        for case let link as XMLElement in try row.nodes(forXPath: ".//*[local-name()='a' and @href]") {
            guard let value = link.attribute(forName: "href")?.stringValue,
                  let parts = URLComponents(string: value), parts.scheme == "https",
                  ["www.google.com","google.com","maps.google.com"].contains(parts.host?.lowercased() ?? ""),
                  ["/maps/search", "/maps/search/", "/maps", "/maps/"].contains(parts.path) else { continue }
            let venue = text(link)
            if venue.isEmpty || ["tbd", "tba", "tobedetermined"].contains(GameSheetFinals.nameKey(venue)) { return ("", nil) }
            // Google Maps search queries are application/x-www-form-urlencoded.
            let decoded = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%20")
            var query = URLComponents()
            query.percentEncodedQuery = decoded
            var address = query.queryItems?.first { ["q", "query"].contains($0.name) }?.value
                .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            if let full = address, let prefix = full.range(of: venue, options: [.anchored, .caseInsensitive]) {
                address = String(full[prefix.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if let full = address, let street = full.range(of: #"\b\d+[A-Za-z]?\s+\D"#, options: .regularExpression) {
                address = String(full[street.lowerBound...])
            }
            return (venue, address?.isEmpty == false ? address : nil)
        }
        return ("", nil)
    }

    static func read(_ data: Data, page: URL, timeZone: TimeZone) throws -> [ScheduledTeamGame] {
        let publicPage = ScoreFavorite.clubURL(page.absoluteString)
        guard !data.isEmpty, data.count <= byteLimit,
              let raw = String(data: data, encoding: .utf8), !raw.localizedCaseInsensitiveContains("<!ENTITY") else {
            throw LookupError.unrecognized
        }
        let document = try XMLDocument(data: data, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever])
        guard let heading = try document.nodes(forXPath: "//*[(local-name()='h3' or local-name()='h2') and normalize-space(.)='Game Schedule']").first else {
            throw LookupError.unrecognized
        }
        let matchups = try heading.nodes(forXPath: "following::*[local-name()='h2']").filter {
            let value = text($0).lowercased()
            return value.hasPrefix("vs.") || value.hasPrefix("vs ") || value.hasPrefix("@")
        }
        guard matchups.count <= 1000 else { throw LookupError.unrecognized }
        if matchups.isEmpty { return [] }
        // The public game headings omit the year. Use the club's posted season and the
        // chronology of all games, including completed games and practices around New Year.
        let context = try heading.nodes(forXPath: "preceding::text()").reversed()
        var years: [Int] = []
        for node in context {
            let description = text(node)
            if let values = capture(#"\b20\d{2}\s*[-–/]\s*(?:20)?\d{2}\b"#, description),
               let start = Int(values[0]), let endValue = Int(values[1]) {
                let end = endValue < 100 ? 2000 + endValue : endValue
                if end == start || end == start + 1 { years = [start, end]; break }
            } else if let values = capture(#"(?i)\b20\d{2}\b"#, description), let year = Int(values[0]),
                      description.count < 120, !description.contains("©") {
                years = [year, year]; break
            }
        }
        guard years.count == 2 else { throw LookupError.unknownYear }
        let months = ["jan","feb","mar","apr","may","jun","jul","aug","sep","oct","nov","dec"]
        var year = years[0], previousMonth = 0, games: [ScheduledTeamGame] = []
        var uniqueIDs = Set<String>()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        for matchup in matchups {
            try Task.checkCancellation()
            guard let row = try matchup.nodes(forXPath: "ancestor::*[contains(concat(' ',normalize-space(@class),' '),' row ')][1]").first else {
                throw LookupError.unrecognized
            }
            let dateParts = try row.nodes(forXPath: ".//*[local-name()='h1']").map { text($0) }
            guard dateParts.count == 2, let monthIndex = months.firstIndex(of: dateParts[0].prefix(3).lowercased()),
                  let day = Int(dateParts[1]), (1...31).contains(day) else { throw LookupError.unrecognized }
            let month = monthIndex + 1
            // A winter season that begins posting games in January can omit the autumn schedule.
            if previousMonth == 0, month <= 6 { year = years[1] }
            if month < previousMonth { year += 1 }
            previousMonth = month
            guard year <= years[1],
                  let base = calendar.date(from: DateComponents(year: year, month: month, day: day)),
                  calendar.component(.day, from: base) == day,
                  let dateOnly = calendar.dateInterval(of: .day, for: base) else { throw LookupError.unknownYear }
            let rowText = text(row).lowercased()
            if rowText.contains("(practice)") { continue }
            let title = text(matchup), away = title.hasPrefix("@")
            let opponent = String(title.dropFirst(away ? 1 : (title.lowercased().hasPrefix("vs.") ? 3 : 2)))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !opponent.isEmpty,
                  let timeHeading = try row.nodes(forXPath: ".//*[local-name()='h3']").first else { throw LookupError.unrecognized }
            let clock = text(timeHeading)
            var start: Date?, status = ScheduledTeamGame.Status.scheduled
            if rowText.range(of: #"\b(cancelled|canceled)\b"#, options: .regularExpression) != nil { status = .canceled }
            else if rowText.range(of: #"\bpostponed\b"#, options: .regularExpression) != nil { status = .postponed }
            else if clock.range(of: #"^\d+\s*[-–]\s*\d+\s*\([WLT]\)$"#, options: [.regularExpression,.caseInsensitive]) != nil {
                status = .final
            } else if let digits = capture(#"(?i)^(?:1[0-2]|[1-9]):[0-5]\d\s*[AP]M$"#, clock),
                      let hour = Int(digits[0]), let minute = Int(digits[1]) {
                let localHour = hour % 12 + (clock.uppercased().hasSuffix("PM") ? 12 : 0)
                if let instant = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: localHour, minute: minute)),
                   calendar.component(.hour, from: instant) == localHour { start = instant }
            } else if !["TBD", "TBA", ""].contains(clock.uppercased()) { throw LookupError.unrecognized }
            let place = try map(row)
            let key = [page.absoluteString, "\(year)-\(month)-\(day)", away ? "away" : "home",
                       opponent, clock, place.venue].joined(separator: "|")
            if uniqueIDs.insert(key).inserted {
                games.append(ScheduledTeamGame(id: key, opponent: opponent, startsAt: start,
                                               location: place.venue, address: place.address, status: status,
                                               scheduledDay: dateOnly, sourceURL: publicPage))
            }
        }
        return games
    }
}
