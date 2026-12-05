import Foundation

private typealias Record = [String: Any]
private let placeWords = ["location","rink","arena","facility","venue","surface","padname","icesheet","fieldname","livebarn","building","court"]
private let placeLabels = Set(["id","name","title","label","shortname","displayname","abbreviation","shorttitle","city","town","region","state","province","stateprovince","country","timezone","timezoneid","code"])
private let clockWords = Set(["date","time","gametime","gamedate","startdate","starttime","enddate","endtime","timezone","timezonename","tz","timezoneid","timestamp","timestampzulu","scheduledstart","scheduledend","scheduledstarttime","scheduledendtime","endtimestamp","endtimestampzulu","endtimezulu","starttimestamp","starttimestampzulu","starttimezulu","timezoneoffset","tzoffset","status","period"])
private func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
private func isPlace(_ k: String) -> Bool { let k = key(k); return placeWords.contains(where: k.contains) }
private func place(_ any: Any) -> Any {
    if let object = any as? Record {
        var result: Record = ["_keys":object.keys.sorted()]
        for (k,v) in object where placeLabels.contains(key(k)) || isPlace(k) { result[k] = place(v) }
        return result
    }
    if let items = any as? [Any] { return items.prefix(5).map(place) }
    if let s = any as? String, s.contains("://") || s.hasPrefix("//") {
        return ["url_host": URLComponents(string:s)?.host ?? "unavailable"]
    }
    return any
}
private func team(_ any: Any?) -> Record {
    guard let r = any as? Record else { return [:] }
    var result: Record = [:]
    result["id"] = r["id"]; result["name"] = r["title"]; result["division"] = (r["division"] as? Record)?["title"]
    return result
}
private func id(_ any: Any?) -> Int? {
    if let n = any as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return Int(n.stringValue) }
    if let s = any as? String { return Int(s) }
    return nil
}
private struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
private func emit(_ o: Record) throws {
    print(String(decoding: try JSONSerialization.data(withJSONObject:o, options:[.sortedKeys,.withoutEscapingSlashes]), as: UTF8.self))
}
@main private enum ScheduleProbe {
    static func run(season: Int, wanted: Int, at reference: Date) async throws {
        let ordinary = ISO8601DateFormatter(), fractional = ISO8601DateFormatter()
        fractional.formatOptions.insert(.withFractionalSeconds)
        var games:[Record] = [], seen=Set<Int>(), offset=0, complete=false
        for _ in 0..<5 {
            var u=URLComponents(string:"https://gamesheetstats.com/api/unified-games/\(season)")!
            u.queryItems=[URLQueryItem(name:"order",value:"desc"), URLQueryItem(name:"team",value:String(wanted)),
                          URLQueryItem(name:"limit",value:"100"),URLQueryItem(name:"offset",value:String(offset))]
            let bytes=try await GameSheetFinals.publicData(u.url!)
            guard let root=try JSONSerialization.jsonObject(with:bytes) as? Record,
                  let batch=root["data"] as? [Record], root["status"] as? String != "error" else { throw Failure("Unrecognized public schedule") }
            for g in batch {
                guard let i=id(g["gameId"]) ?? id(g["id"]), seen.insert(i).inserted else { throw Failure("Missing or repeated game ID") }
            }
            games += batch; offset += batch.count
            if let total=id((root["meta"] as? Record)?["filtered"]) {
                if offset>total { throw Failure("Inconsistent public schedule total") }
                if offset==total { complete=true; break }
            } else if batch.count<100 { complete=true; break }
            if batch.isEmpty { throw Failure("Missing public schedule page") }
        }
        guard complete else { throw Failure("Public schedule exceeds proof limit") }
        let matched=games.filter { g in ["home","visitor"].contains { id((g[$0] as? Record)?["id"]) == wanted } }
        var statusCounts:[String:Int]=[:], rows:[(Double,Record)]=[]
        try emit(["season":season,"team":wanted,"all_rows":games.count,"verified_rows":matched.count,
                  "game_keys":Set(matched.flatMap(\.keys)).sorted()])
        for g in matched {
            let status=g["status"] as? String ?? "unknown"
            statusCounts[status,default:0] += 1
            let stamp=(g["timeStampZulu"] as? String).flatMap { ordinary.date(from:$0) ?? fractional.date(from:$0) }
            var clock:Record=[:]
            for (k,v) in g where clockWords.contains(key(k)) && (v is String || v is NSNumber) { clock[k]=v }
            var o:Record=["season":season,"team":wanted,"game":id(g["gameId"]) ?? id(g["id"]) ?? -1,
                          "status":status,"home":team(g["home"]), "visitor":team(g["visitor"]), "clock":clock,
                          "place":g.filter { isPlace($0.key) }.mapValues(place)]
            if let stamp {
                o["asUTC"]=ordinary.string(from:stamp)
                let display=DateFormatter()
                display.locale=Locale(identifier:"en_US_POSIX");display.timeZone=TimeZone(identifier:"America/Chicago")!
                display.dateFormat="yyyy-MM-dd HH:mm zzz"; o["central_test_display"]=display.string(from:stamp)
            }
            rows.append((stamp.map { abs($0.timeIntervalSince(reference)) } ?? Double.greatestFiniteMagnitude, o))
        }
        try emit(["season":season,"team":wanted,"statuses":statusCounts])
        for item in rows.sorted(by: { $0.0<$1.0 }).prefix(10) { try emit(item.1) }
    }
    static func main() async {
        let args=Array(CommandLine.arguments.dropFirst())
        let iso=ISO8601DateFormatter()
        guard let when=args.first,let reference=iso.date(from:when),args.count>=2 else {
            fputs("Usage: ScheduleProbe ISO-UTC SEASON:TEAM [SEASON:TEAM …]\n",stderr);exit(2)
        }
        var errors=0
        for s in args.dropFirst() {
            let bits=s.split(separator:":")
            guard bits.count==2,let season=Int(bits[0]),let t=Int(bits[1]),season>0,t>0 else { exit(2) }
            do { try await run(season:season,wanted:t,at:reference) } catch {
                fputs("Public schedule \(s): \(error.localizedDescription)\n",stderr);errors += 1
            }
        }
        exit(errors==0 ? 0 : 1)
    }
}
