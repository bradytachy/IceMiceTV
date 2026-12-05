import Foundation

@main struct CrossbarScheduleChecks {
    static let zone = TimeZone(identifier: "America/Chicago")!
    static let url = URL(string: "https://hockey.example.org/team/123/games")!
    static func row(_ month: String, _ day: Int, _ team: String, time: String, type: String = "", venue: String = "North Arena",
                    address: String = "North+Arena+25+Main+St+Madison+WI", label: String = "") -> String {
        """
        <div class="box"><div class="row"><div class="col"><h1>\(month)</h1><h1>\(day)</h1></div>
        <div class="col-5"><h2>vs. \(team)</h2><small>\(type)</small>
        <a href="https://www.google.com/maps/search/?api=1&amp;query=\(address)">\(venue)</a></div>
        <div class="col"><h3>\(time)</h3><span>\(label)</span></div></div></div>
        """
    }
    static func page(_ rows: String, season: String = "2026-2027 YOUTH HOCKEY") -> Data {
        Data("<!doctype html><html><body><div>\(season)</div><h3>Game Schedule</h3>\(rows)</body></html>".utf8)
    }
    static func main() throws {
        let html = page(row("Dec", 5, "Away", time: "8:45 PM") + row("Dec", 6, "TBD", time: "TBD", type: "(Tournament)", venue: "TBD") +
            row("Dec", 7, "Training team", time: "7:15 PM", type: "(Practice)") +
            row("Dec", 8, "Previous opponent", time: "7 - 7 (T)", label: "Final") +
            row("Jan", 2, "Other team", time: "12:00 PM", label: "Canceled") +
            row("Mar", 14, "Changed", time: "TBD", venue: "Wilson Rink", address: "Wilson+Ice+Park+42+Center+Road+WI"))
        let games = try CrossbarSchedule.read(html, page: url, timeZone: zone)
        precondition(games.allSatisfy { $0.sourceURL == url })
        precondition(games.count == 5 && games.first?.address == "25 Main St Madison WI")
        precondition(games[0].startsAt == ISO8601DateFormatter().date(from: "2026-12-06T02:45:00Z"))
        precondition(games[1].startsAt == nil && games[1].scheduledDay?.start == ISO8601DateFormatter().date(from: "2026-12-06T06:00:00Z"))
        precondition(games[1].location.isEmpty && games[1].address == nil)
        precondition(games[2].status == .final && games[2].startsAt == nil)
        precondition(games[3].status == .canceled)
        precondition(games[4].scheduledDay?.duration == 23 * 3600 && games[4].address == "42 Center Road WI")
        let partial = try CrossbarSchedule.read(page(row("Nov", 9, "Fall", time: "12:00 AM")), page: url, timeZone: zone)
        precondition(partial[0].startsAt == ISO8601DateFormatter().date(from: "2026-11-09T06:00:00Z"))
        let spring = try CrossbarSchedule.read(page(row("Jan", 2, "Spring", time: "12:00 PM")), page: url, timeZone: zone)
        precondition(spring[0].startsAt == ISO8601DateFormatter().date(from: "2027-01-02T18:00:00Z"))
        for invalid in [Data("<h1>Member sign in</h1>".utf8), page(row("Dec", 9, "TBD", time: "TBD"), season: "Undated"),
                        page(row("Dec", 20, "Other", time: "Surprise")), Data("<!ENTITY x 'bad'>".utf8)] {
            do {
                _ = try CrossbarSchedule.read(invalid, page: url, timeZone: zone)
                fatalError("Malformed or undated schedules must fail explicitly.")
            } catch {}
        }
        print("PASS · Club game days, club time zones and rollover, TBD, final, canceled, practice, shortened season, addresses and malformed pages.")
    }
}
