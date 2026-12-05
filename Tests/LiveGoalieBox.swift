import AppKit
import WebKit

@main struct LiveGoalieBox {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let page = WKWebView(frame: CGRect(x: 0, y: 0, width: 1100, height: 800), configuration: config)
        page.load(URLRequest(url: URL(string: "https://gamesheetstats.com/seasons/17096/games/3224064")!))
        var shape: [String: Any] = [:]
        for _ in 0..<25 {
            try await Task.sleep(nanoseconds: 800_000_000)
            shape = (try? await page.callAsyncJavaScript("""
                const resources = performance.getEntriesByType('resource').map(x=>new URL(x.name))
                  .filter(u=>/gamesheet/.test(u.hostname) && /api|gateway/.test(u.hostname+u.pathname)).map(u=>u.origin+u.pathname);
                return { resources: Array.from(new Set(resources)), tables:Array.from(document.querySelectorAll('table'), t=>(t.tHead?.innerText||'').slice(0,200)), final:/\\bfinal\\b/i.test(document.body?.innerText||'') };
                """, arguments: [:], in: nil, contentWorld: .defaultClient)) as? [String: Any] ?? [:]
            if shape["final"] as? Bool == true { break }
        }
        print("Public box score structure:", shape)
        let fields = try? await page.callAsyncJavaScript("""
            const urls = [...new Set(performance.getEntriesByType('resource').map(x=>x.name))].filter(s=>{
                const url = new URL(s);
                return /(^|\\.)gamesheet(stats\\.com|\\.io)$/.test(url.hostname) && /api|gateway/.test(url.hostname+url.pathname) && /game|box/i.test(url.pathname);
            });
            const outline = (o, depth) => {
                if (o === null || typeof o !== 'object') return typeof o;
                if (Array.isArray(o)) return o.length ? [outline(o[0],depth)] : [];
                if (depth<=0) return Object.keys(o).slice(0,90);
                return Object.fromEntries(Object.entries(o).filter(([k])=> !/penalt|goalsBy|coach|scoring|referee|official|plays|sponsor|branding/i.test(k)).slice(0,90).map(([k,v])=>[k, outline(v,depth-1)]));
            };
            const shapes = [];
            for (const url of urls.slice(0,10)) {
                try { const res=await fetch(url); if(res.ok) shapes.push([new URL(url).pathname, outline(await res.json(),4)]); } catch {}
            }
            return JSON.stringify(shapes);
            """, arguments: [:], in: nil, contentWorld: .defaultClient)
        print("Public JSON schema:", fields as? String ?? "")
        guard shape["final"] as? Bool == true else { exit(1) }
    }
}