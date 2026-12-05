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
        guard shape["final"] as? Bool == true else { exit(1) }
    }
}