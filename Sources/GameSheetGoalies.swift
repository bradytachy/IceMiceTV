import AppKit
import WebKit

/// Read the scorekeeper's published box score. Some leagues show team shots only.
@MainActor
enum GameSheetGoalies {
    struct Snapshot {
        var shots: [String] = []
        var goalies: [String] = []
        var lines: [String] { shots + goalies }
    }
    enum ReadError: Error { case unavailable }

    private static var readers = 0

    static func lines(_ game: GameSheetFinals.Row) async throws -> [String] {
        let result = try await read(game)
        return result.lines
    }

    static func read(_ game: GameSheetFinals.Row) async throws -> Snapshot {
        guard let url = URL(string: game.url), url.scheme == "https", url.host == "gamesheetstats.com",
              url.pathComponents.count == 5, url.pathComponents[1] == "seasons", Int(url.pathComponents[2]) != nil,
              url.pathComponents[3] == "games", Int(url.pathComponents[4]) != nil else { throw ReadError.unavailable }
        while readers >= 2 { try await Task.sleep(nanoseconds: 120_000_000) }
        try Task.checkCancellation()
        readers += 1
        defer { readers -= 1 }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let page = WKWebView(frame: CGRect(x: 0, y: 0, width: 1100, height: 800), configuration: config)
        defer { page.stopLoading() }
        page.load(URLRequest(url: url, timeoutInterval: 15))
        var settled = 0
        for _ in 0..<40 {
            try await Task.sleep(nanoseconds: 400_000_000)
            guard page.url?.host == url.host, page.url?.path == url.path else { continue }
            let result = try? await extract(page, game: game)
            if let result {
                if !result.lines.isEmpty { return result }
                settled += 1
                if settled >= 5 { return result }
            }
        }
        throw ReadError.unavailable
    }

    static func extract(_ page: WKWebView, game: GameSheetFinals.Row) async throws -> Snapshot? {
        let raw = try await page.callAsyncJavaScript(script, arguments: [
            "away": game.away, "home": game.home, "awayScore": game.awayScore, "homeScore": game.homeScore, "awayID": game.awayID ?? 0, "homeID": game.homeID ?? 0,
            "shootout": game.isShootout,
            "favorite": game.favoriteHome.map { $0 ? "home" : "away" } ?? ""
        ], in: nil, contentWorld: .defaultClient)
        guard let data = raw as? [String: Any], data["ready"] as? Bool == true else { return nil }
        return Snapshot(shots: data["shots"] as? [String] ?? [], goalies: data["goalies"] as? [String] ?? [])
    }

    static let script = #"""
    const clean = value => String(value ?? '').replace(/\s+/g,' ').trim();
    const key = value => clean(value).normalize('NFKD').replace(/[\u0300-\u036f]/g,'').toLowerCase().replace(/[^a-z0-9]/g,'');
    const names = {away, home};
    const ids = {away:awayID, home:homeID};
    const number = v => /^\d+$/.test(clean(v)) ? Number(v) : null;
    const tables = Array.from(document.querySelectorAll('table')).filter(t => t.getBoundingClientRect().width > 0);
    const headers = table => Array.from(table.tHead?.rows[0]?.cells || [], c=>clean(c.textContent));
    const rows = table => Array.from(table.tBodies).flatMap(body=>Array.from(body.rows));
    function section(table) {
        const labels = [table.caption?.innerText, table.getAttribute('aria-label')];
        for (let node = table, i=0; node && i<5; node=node.parentElement, i++) {
            const prev = node.previousElementSibling;
            if (prev && !prev.querySelector('table') && clean(prev.textContent).length<65) labels.push(prev.textContent);
        }
        return labels.filter(Boolean).map(key);
    }
    const teamLogos = {away:new Set(), home:new Set()};
    const logos = el => Array.from(el.querySelectorAll('img[src]'), img=>img.currentSrc||img.src);
    function identify(el, acceptLogo=true) {
        const text = key(el.innerText), found = new Set();
        for (const side of ['away','home']) {
            if (text && text===key(names[side])) found.add(side);
            for(const a of el.querySelectorAll('a[href]')) {
                const id=a.pathname.match(/\/teams\/(\d+)(?:\/|$)/)?.[1];
                if (id && Number(id)===ids[side]) found.add(side);
            }
            if (acceptLogo && logos(el).some(url=>teamLogos[side].has(url))) found.add(side);
        }
        return found.size===1 ? [...found][0] : null;
    }
    const bySide = {}, sections=tables.map(section);
    for (let n=0;n<tables.length;n++) {
        const table=tables[n], head=headers(table), total=head.findIndex(h=>key(h)==='total');
        if(total<1) continue;
        for(const r of rows(table)) {
            const cells=Array.from(r.cells), label=cells[0]; if(!label) continue;
            const side=identify(label,false); if(!side) continue;
            for(const url of logos(label)) teamLogos[side].add(url);
            if(!sections[n].some(h=>['shots','shotsonnet','shotsongoal','shotsbyperiod','shotsongoalbyperiod'].includes(h))) continue;
            const sum=number(cells[total]?.innerText);
            if(sum===null || (sum===0 && (side==='away'?awayScore:homeScore)>0)) continue;
            const periods=head.slice(1,total).map((period,i)=>({period,value:number(cells[i+1]?.innerText)}));
            bySide[side]={sum,periods};
        }
    }
    const shots=[], goalies=[], visited=new Set(), team = favorite==='home'||favorite==='away'?favorite:null;
    const sides=team?[team,team==='home'?'away':'home']:['away','home'];
    const totals=sides.filter(side=>bySide[side]).map(side=>team?(side===team?'for ':'against ')+bySide[side].sum:names[side]+' '+bySide[side].sum);
    if(totals.length) shots.push('Shots on goal · '+(team?names[team]+' · ':'')+totals.join(' · '));
    const decidedByShootout = shootout || /\b(?:final\s*\/\s*so|shootout)\b/i.test(document.body?.innerText||'') ||
        tables.some(t=>headers(t).some(h=>['so','shootout'].includes(key(h))));
    if(team && !decidedByShootout) {
        const against = bySide[sides[1]]?.sum, allowed = team==='home'?awayScore:homeScore;
        if(against>0 && against>=allowed) {
            const saves=against-allowed;
            shots.push('Team saves · '+saves+' of '+against+' ('+(100*saves/against).toFixed(1)+'%)');
        }
    }
    const first=bySide[sides[0]],second=bySide[sides[1]];
    if(first && second && first.periods.length && first.periods.length===second.periods.length &&
        first.periods.every((p,i)=>p.value!==null && second.periods[i].value!==null && key(p.period)===key(second.periods[i].period))) {
        shots.push('Shots by period ('+(team?'for–against':'visitor–home')+') · '+first.periods.map((p,i)=>p.period+' '+p.value+'–'+second.periods[i].value).join(' · '));
    }
    const fields={sa:'Shots faced',shotsagainst:'Shots faced',shotsfaced:'Shots faced',ga:'Goals against',goalsagainst:'Goals against',
        sv:'Saves',saves:'Saves',svpct:'Save %',savepct:'Save %',savepercentage:'Save %',min:'Minutes',toi:'Time on ice',
        minutes:'Minutes',mp:'Minutes',on:'On',off:'Off',dec:'Decision',decision:'Decision',so:'Shutouts'};
    for(const table of tables) {
        const head=headers(table), cols=head.map(h=>h.includes('%')?'svpct':key(h));
        const goalieCol=cols.findIndex(c=>c==='goalie'||c==='goaltender');
        if(goalieCol<0) continue;
        for(const r of rows(table)) {
            const cells=Array.from(r.cells), label=cells[goalieCol]; if(!label) continue;
            let side=identify(label);
            const winner=homeScore===awayScore?null:(homeScore>awayScore?'home':'away');
            const decision=clean(label.innerText).match(/\(([WL])\)\s*$/i)?.[1]?.toUpperCase();
            if(!side && decision && winner) side=decision==='W'?winner:(winner==='home'?'away':'home');
            if(team && side!==team) continue;
            const identity=clean(label.innerText).replace(/\s*\([WLT]\)\s*$/i,'');
            const who=identity && !/^(?:not available|n\/a|unknown|-)$/i.test(identity)?identity:'Goalie';
            const stats=new Map();
            for(let i=0;i<cols.length;i++) {
                const field=fields[cols[i]], value=clean(cells[i]?.innerText);
                if(field && value && !/^(?:[-–—]+|n\/a|not available)$/i.test(value)) stats.set(field,value);
            }
            if(decision && !stats.has('Decision')) stats.set('Decision',decision);
            const sa=number(stats.get('Shots faced')), ga=number(stats.get('Goals against'));
            if(!stats.has('Saves') && sa!==null && ga!==null && sa>=ga) stats.set('Saves',String(sa-ga));
            const sv=number(stats.get('Saves'));
            if(!stats.has('Save %') && sa>0 && sv!==null && sv<=sa) stats.set('Save %',(100*sv/sa).toFixed(1)+'%');
            if(!stats.size) continue;
            const priority=['Saves','Shots faced','Goals against','Save %','Minutes','Time on ice','Decision','Shutouts','On','Off'];
            const line=(side?names[side]:'Team unspecified')+' · '+who+' · '+priority.filter(k=>stats.has(k)).map(k=>k+' '+stats.get(k)).join(' · ');
            if(!visited.has(line)){goalies.push(line);visited.add(line);}
        }
    }
    return {ready:/\bfinal\b/i.test(document.body?.innerText||'') && tables.length>0, shots, goalies};
    """#
}
