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
        let context = try await page.callAsyncJavaScript("""
            const clean = v=>(v||'').replace(/\\s+/g,' ').trim();
            const safe = v=>clean(v).replace(/\\b[A-Z][a-z]+\\s+[A-Z][a-z]+\\b/g,'[label]').slice(0,90);
            return Array.from(document.querySelectorAll('table')).filter(t=>t.getBoundingClientRect().width).map(t=>{
                let el=t; const ctx=[];
                for(let n=0; el && n<6;n++,el=el.parentElement){
                    ctx.push([el.tagName,el.className, Array.from(el.children).slice(0,6).map(x=>[x.tagName,x.className,(x.matches('h1,h2,h3,h4,h5,caption')?clean(x.innerText):x.childElementCount<2?safe(x.innerText):'')]),
                        el.previousElementSibling?.tagName, safe(el.previousElementSibling?.innerText)]);
                }
                return {ctx, heads:Array.from(t.querySelectorAll('th'),x=>clean(x.textContent)).slice(0,20),
                  row:Array.from(t.tBodies[0]?.rows[0]?.cells||[], c=>({number:/^[\\d:#. -]+$/.test(clean(c.textContent))?clean(c.textContent):'text',title:c.getAttribute('title'),cls:c.className, imgs:Array.from(c.querySelectorAll('img'),i=>i.alt)}))};
            });
            """, arguments: [:], in:nil, contentWorld:.defaultClient)
        let bytes = try JSONSerialization.data(withJSONObject: context)
        print("Public table markup:", String(decoding:bytes,as:UTF8.self))
        guard shape["final"] as? Bool == true else { exit(1) }
    }
}