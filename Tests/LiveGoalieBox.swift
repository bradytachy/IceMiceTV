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
        let v = try await page.callAsyncJavaScript("""
            return {labels:[...document.querySelectorAll('[role=tab],button,a')].map(e=>({label:e.innerText.trim(), path:e.pathname||''})).filter(e=>e.label.length<50 && /summary|roster|goalie|player stats|box score|statistics|scoring|game stats/i.test(e.label)).slice(0,30),
              images:[...document.querySelectorAll('table')].filter(t=>t.getBoundingClientRect().width).map(t=>[...t.tBodies[0].rows[0].querySelectorAll('img')].map(i=>i.getAttribute('src')?.split('?')[0])),
              headings:[...document.querySelectorAll('h1,h2,h3,h4')].map(e=>e.textContent.trim()).filter(t=>/scor|team|goalie|player|shot/i.test(t)).slice(0,40)};
            """, arguments: [:], in:nil, contentWorld:.defaultClient)
        let bytes = try JSONSerialization.data(withJSONObject: v)
        print("Public goalie sections:", String(decoding:bytes,as:UTF8.self))
        guard shape["final"] as? Bool == true else { exit(1) }
    }
}