import Foundation
@main enum Check {
  static func main() async throws {
    let ref = ISO8601DateFormatter().date(from: "2026-12-05T21:15:00Z")!
    let dir=URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources")
    let surfaces=try JSONDecoder().decode([Surface].self,from: Data(contentsOf: dir.appendingPathComponent("surfaces.json")))
    let resolver=ScheduledRinkResolver(surfaces: surfaces,catalogData: try Data(contentsOf: dir.appendingPathComponent("data/catalog.js")))
    for (s,t,c) in [(17096,604602,255707),(16881,602127,255714)] {
      let favorite=ScoreFavorite(kind: .team,name:"Public example",link:"https://gamesheetstats.com/seasons/\(s)/teams/\(t)/preview",clubScheduleLink:"https://www.shawhockey.org/team/\(c)/games",clubTimeZone:TimeZone(identifier:"America/Chicago")!)!
      let club = try await CrossbarSchedule.games(for: favorite)
      print("Club",c,club.count, "games without practices")
      guard club.count >= 25 else { throw URLError(.cannotParseResponse) }
      let next=GameSheetTeamSchedule.next(in:try await WatchSchedules.games(favorite,ref),now:ref)!
      let resolution=resolver.resolve(location:next.location,address:next.address)
      print("Watch",t,next.opponent,next.startsAt as Any,next.scheduledDay as Any,next.location,next.address as Any,resolution)
      if t==602127 { precondition(resolution.surfaceID == 860) }
      if t==604602 { precondition(next.scheduledDay != nil || next.startsAt != nil) }
    }
  }
}
