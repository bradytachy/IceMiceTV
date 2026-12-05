import AppKit
import WebKit

// Watch only public season suggestions produced by the provider’s own search box.
private let observe = #"""
(() => {
  const calls = [];
  Object.defineProperty(window, 'iceMiceDirectoryChecks', {value: calls});
  const route = value => {
    try {
      const u = new URL(value, location.href);
      if (u.origin === 'https://gateway.gamesheet.io' && u.pathname.replace(/\/$/,'') === '/stats/seasons/search') return u;
    } catch (_) {}
  };
  const allowedKey = k => !/key|auth|token|secret|cookie|mail|password|user|header/i.test(k);
  const safeParams = entries => Object.fromEntries(Array.from(entries).filter(([k]) => allowedKey(k))
    .map(([k,v]) => [k, /^(?:SHAW|Waterloo Black|Toronto Marlboros|Sun Prairie|Wisconsin|[0-9]{1,5})$/i.test(String(v)) ? String(v) : '(other value)']));
  function bodyFields(body) {
    if (!body) return {};
    if (body instanceof URLSearchParams || body instanceof FormData) return safeParams(body.entries());
    if (typeof body !== 'string') return {};
    try {
      const data = JSON.parse(body);
      return data && typeof data === 'object' && !Array.isArray(data) ? safeParams(Object.entries(data)) : {};
    } catch (_) {return safeParams(new URLSearchParams(body).entries());}
  }
  function inspect(payload, record) {
    const sample = (value, level) => {
      if (Array.isArray(value)) return {count: value.length, first: value.length && level<4 ? sample(value[0], level+1) : null};
      if (!value || typeof value !== 'object' || level >= 4) return typeof value;
      const keys = Object.keys(value).filter(allowedKey);
      const r = {keys};
      for (const k of keys) {
        const v = value[k];
        if (v && typeof v === 'object' && !/player|staff|manager|roster|trainer|coach|contact/i.test(k)) r[k] = sample(v,level+1);
        else if (/^(id|type|sport|name|title|season_?id|league_?id|year|starts?(_at)?|ends?(_at)?|active|total|page|next_page|per_page)$/i.test(k)
                   && ['number','string','boolean'].includes(typeof v)) r[k] = String(v).slice(0,130);
      }
      return r;
    };
    record.response = sample(payload,0);
  }
  const nativeFetch = window.fetch;
  window.fetch = function(input, init) {
    const u = route(typeof input === 'string' || input instanceof URL ? input : input?.url);
    const p = nativeFetch.apply(this,arguments);
    if (u) {
      const record = {method:init?.method || input?.method || 'GET', params:safeParams(u.searchParams), body:bodyFields(init?.body)};
      calls.push(record);
      p.then(async r => {record.status = r.status; try{inspect(await r.clone().json(),record)}catch(_){} }).catch(()=>{record.failed=true;});
    }
    return p;
  };
  const originalOpen=XMLHttpRequest.prototype.open, originalSend=XMLHttpRequest.prototype.send;
  const requests = new WeakMap();
  XMLHttpRequest.prototype.open = function(method, url) {
    const u=route(url);
    if (u) requests.set(this,{method, params:safeParams(u.searchParams)});
    else requests.delete(this);
    return originalOpen.apply(this,arguments);
  };
  XMLHttpRequest.prototype.send = function(body) {
    const record = requests.get(this);
    if(record) {
      record.body=bodyFields(body); calls.push(record);
      this.addEventListener('loadend',()=>{
        record.status=this.status;
        try{inspect(this.responseType==='json' ? this.response : JSON.parse(this.responseText),record)}catch(_){}
      },{once:true});
    }
    return originalSend.apply(this,arguments);
  };
})();
"""#

@main enum DirectoryProbe {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(WKUserScript(source: observe, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: NSRect(x:0,y:0,width:900,height:700),configuration:config)
        web.load(URLRequest(url:URL(string:"https://www.gamesheetinc.com/stats")!))
        func wait(_ seconds: TimeInterval) { RunLoop.current.run(until:Date().addingTimeInterval(seconds)) }
        func js(_ script:String) -> Any? {
            var complete=false, result:Any?
            web.evaluateJavaScript(script){value,_ in result=value;complete=true}
            let end=Date().addingTimeInterval(3)
            while !complete && Date()<end {wait(0.05)}
            return result
        }
        let selector = "Array.from(document.querySelectorAll('input')).find(e=>/league|tournament/i.test(e.placeholder))"
        let deadline=Date().addingTimeInterval(18)
        while Date()<deadline && js("Boolean("+selector+")") as? Bool != true {wait(0.2)}
        guard js("Boolean("+selector+")") as? Bool == true else {print("Could not load the public directory.");exit(1)}
        for query in ["Wisconsin","SHAW","Waterloo Black","Sun Prairie","Toronto Marlboros"] {
            let before=(js("window.iceMiceDirectoryChecks.length") as? NSNumber)?.intValue ?? 0
            let literal=String(decoding:try! JSONEncoder().encode(query),as:UTF8.self)
            _=js("(()=>{const e="+selector+";e.value="+literal+";e.dispatchEvent(new Event('input',{bubbles:true}));return true})()")
            let end=Date().addingTimeInterval(8)
            while Date()<end {
                if js("window.iceMiceDirectoryChecks.slice("+String(before)+").some(r=>r.response||r.failed||r.status>=400)") as? Bool == true {break}
                wait(0.15)
            }
            wait(0.3)
            let report=js("""
            JSON.stringify({requests:window.iceMiceDirectoryChecks.slice(\(before)), suggestions:[...document.querySelectorAll('a[href*="seasonId"],a[href*="leagueId"]')].slice(0,3).map(a=>a.textContent.trim())})
            """) as? String ?? "Unable to observe provider response."
            print("\(query): \(report)")
        }
    }
}
