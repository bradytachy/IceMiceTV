import Foundation

@main enum ScheduledRinkResolverChecks {
    static func main() throws {
        let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources")
        let catalog = try Data(contentsOf: base.appendingPathComponent("data/catalog.js"))
        let surfaces = try JSONDecoder().decode([Surface].self, from: Data(contentsOf: base.appendingPathComponent("surfaces.json")))
        let live = ScheduledRinkResolver(surfaces: surfaces, catalogData: catalog)
        func check(_ location: String, _ result: ScheduledRinkResolver.Resolution, address: String? = nil) {
            let found = live.resolve(location: location, address: address)
            precondition(found == result, "\(location) with \(address ?? "no address"): \(found) != \(result)")
        }
        // Locations published in the Groundhog Games and Joe Swanda Memorial schedules.
        check("Sun Prairie Ice Arena Rink A - Cardinal Rink", .exact(1830))
        check("Sun Prairie Ice Arena · Tubbs Rink", .exact(1831))
        check("Sun Prairie Ice Arena / Sheet B", .exact(1831))
        check("Sun Prairie Ice Arena", .candidates([1830, 1831]))
        check("Sun Prairie", .candidates([1830, 1831]), address: "Sun Prairie, WI")
        check("Sun Prairie Ice Arena - Rink 9", .candidates([1830, 1831]))
        check("New Richmond Sports Center", .exact(860))
        check("New Richmond Sports Complex", .exact(860), address: "450 Sports Center Road, New Richmond, WI 54017")
        check("New Richmond Sports Complex - Sheet 2", .candidates([860]), address: "450 Sports Center Rd, New Richmond, WI")
        check("New Richmond Sports Center", .unmatched, address: "New Richmond, Ohio")
        check("New Richmond Sports Center", .unmatched, address: "440 Other Road, New Richmond, WI")
        check("Andover Community Center", .candidates([1784, 1785])) // Basketball courts share the venue name.
        check("Andover Community Center / Sports Complex", .exact(1785))
        for generic in ["", "TBD", "Main Rink", "Rink A", "Cardinal", "Unlisted Practice Facility"] {
            check(generic, .unmatched)
        }

        let records: [[String: Any]] = [
            ["name": "Memorial Arena", "city": "Springfield", "state": "Massachusetts", "address": "10 Maple St",
             "surfaces": [["id": 1, "name": "Rink 1", "sports": "Hockey", "modes": "Live, VOD"],
                          ["id": 2, "name": "Rink 2", "sports": "Hockey", "modes": "VOD"],
                          ["id": 3, "name": "Court A", "sports": "Basketball", "modes": "Live"]]],
            ["name": "Memorial Arena", "city": "Springfield", "state": "Illinois", "address": "10 Maple St",
             "surfaces": [["id": 4, "name": "Rink 1", "sports": "Hockey", "modes": "Live"]]],
            ["name": "Memorial Arena", "city": "Toronto", "state": "Ontario", "address": "100 Elm St",
             "surfaces": [["id": 5, "name": "Glace Olympique", "sports": "Hockey", "modes": "Live"]]],
            ["name": "New Richmond Youth Hockey Association", "city": "New Richmond", "state": "Wisconsin",
             "address": "123 Other Ave", "surfaces": [["id": 6, "name": "Main Rink", "sports": "Hockey", "modes": "Live"]]]
        ]
        let data = try JSONSerialization.data(withJSONObject: ["venues": records])
        let testSurfaces = (1...6).map { Surface(id: $0, label: "Test", location: nil) }
        let test = ScheduledRinkResolver(surfaces: testSurfaces, catalogData: data)
        precondition(test.resolve(location: "Memorial Arena Rink 1") == .candidates([1, 4]))
        precondition(test.resolve(location: "Memorial Arena", address: "10 Maple Street, Springfield") == .candidates([1, 4]))
        precondition(test.resolve(location: "Memorial Arena", address: "Springfield, IL") == .exact(4))
        precondition(test.resolve(location: "Memorial Arena", address: "Toronto, ON") == .exact(5))
        precondition(test.resolve(location: "Memorial Arena", address: "Springfield, MA") == .candidates([1]))
        precondition(test.resolve(location: "Memorial Arena Rink 2", address: "Springfield, MA") == .unmatched)
        precondition(test.resolve(location: "Memorial Arena", address: "Chicago, IL") == .unmatched)
        precondition(test.resolve(location: "New Richmond Sports Center") == .candidates([6])) // Alias requires its published address.
        let unavailable = ScheduledRinkResolver(surfaces: [], catalogData: data)
        precondition(unavailable.resolve(location: "Memorial Arena / Rink 1") == .unmatched)
        let damaged = ScheduledRinkResolver(surfaces: testSurfaces, catalogData: Data("invalid".utf8))
        precondition(damaged.resolve(location: "Memorial Arena") == .unmatched)
        print("PASS: schedule rink identities, alternate venue names and addresses, ambiguous sheets, duplicate towns, and coverage")
    }
}
