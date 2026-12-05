import Foundation

enum LiveBarn {
    static let playerHost = "watch.livebarn.com"
    static let loginHosts: Set<String> = [playerHost, "auth.watch.livebarn.com", "prod-watch-oktaapi.livebarn.com"]

    static func allowed(_ url: URL) -> Bool {
        url.scheme == "https" && loginHosts.contains(url.host ?? "") &&
            (url.port == nil || url.port == 443) && url.user == nil && url.password == nil
    }

    static func loginPage(_ url: URL) -> Bool {
        guard allowed(url) else { return false }
        let path = url.path.lowercased()
        guard !path.split(separator: "/").contains("callback") else { return false }
        return path.range(of: #"^/(?:[a-z]{2}/)?(?:signin|login)(?:/|$)|^/u/login(?:/(?:identifier|password))?/?$"#,
                          options: .regularExpression) != nil
    }

    static func landingPage(_ url: URL) -> Bool {
        guard allowed(url), url.host == playerHost else { return false }
        let parts = url.path.split(separator: "/").map(String.init)
        let route = parts.first?.count == 2 ? Array(parts.dropFirst()) : parts
        return route.isEmpty || ["home", "favorite", "favorites", "venue", "venues", "search", "dashboard"].contains(route[0])
    }

    static func surfaceID(_ url: URL) -> Int? {
        guard allowed(url), url.host == playerHost else { return nil }
        let parts = url.path.split(separator: "/")
        let route = parts.first?.count == 2 ? Array(parts.dropFirst()) : parts
        guard route.count == 3, route[0] == "video", route[2] == "live",
              route[1].allSatisfy({ $0.isASCII && $0.isNumber }), let id = Int(route[1]), id > 0 else { return nil }
        return id
    }

    static func watch(_ id: Int) -> URL { URL(string: "https://watch.livebarn.com/en/video/\(id)/live")! }
}

enum PaneAction: Equatable {
    case load(Int, Int), waiting(Int), empty(Int), needsAuthorization(Int)
}

// A second selection may arrive from the guide while the first pane is signing in.
// Only the owner performs an interactive login. Each pane keeps its most recent selection.
struct FeedQueue {
    private(set) var targets: [Int?] = [nil, nil]
    private(set) var owner: Int?
    private(set) var waiting: Set<Int> = []
    private(set) var signingIn: Int?
    private(set) var needsAuthorization: Set<Int> = []
    private var hasUsedProfile = false
    private var explicitlyAllowed: Set<Int> = []
    private var sawLogin: Set<Int> = []
    private var resumed: Set<Int> = []
    private var sessionReady = false

    mutating func select(_ pane: Int, _ id: Int?) -> [PaneAction] {
        targets[pane] = id
        if signingIn == pane { signingIn = nil }
        explicitlyAllowed.remove(pane)
        needsAuthorization.remove(pane)
        sawLogin.remove(pane)
        resumed.remove(pane)
        waiting.remove(pane)
        guard let id else {
            if targets.allSatisfy({ $0 == nil }) { hasUsedProfile = false; sessionReady = false }
            return [.empty(pane)] + failed(pane)
        }
        if let owner, owner != pane {
            waiting.insert(pane)
            return [.waiting(pane)]
        }
        if !sessionReady { owner = pane }
        return [.load(pane, id)]
    }

    // Only the first provider sign-in can start automatically. A later challenge in another
    // player may be a distinct provider login even though the WebKit data store is shared.
    mutating func requestLogin(_ pane: Int) -> [PaneAction] {
        guard targets[pane] != nil, !needsAuthorization.contains(pane), !waiting.contains(pane) else { return [] }
        if let owner, owner != pane {
            waiting.insert(pane)
            return [.waiting(pane)]
        }
        if hasUsedProfile && signingIn != pane && !explicitlyAllowed.contains(pane) {
            return parkLogin(pane)
        }
        explicitlyAllowed.remove(pane)
        owner = pane
        signingIn = pane
        hasUsedProfile = true
        sessionReady = false
        sawLogin.insert(pane)
        return []
    }

    mutating func parkLogin(_ pane: Int) -> [PaneAction] {
        guard targets[pane] != nil else { return [] }
        explicitlyAllowed.remove(pane)
        needsAuthorization.insert(pane)
        return [.needsAuthorization(pane)] + failed(pane)
    }

    mutating func authorize(_ pane: Int) -> [PaneAction] {
        guard needsAuthorization.contains(pane), let target = targets[pane] else { return [] }
        let actions = select(pane, target)
        explicitlyAllowed.insert(pane)
        return actions
    }

    mutating func landed(_ pane: Int, url: URL) -> [PaneAction] {
        guard owner == pane, sawLogin.contains(pane), !resumed.contains(pane),
              let target = targets[pane], LiveBarn.landingPage(url) else { return [] }
        resumed.insert(pane)
        return [.load(pane, target)]
    }

    mutating func mediaReady(_ pane: Int) -> [PaneAction] {
        guard targets[pane] != nil, !needsAuthorization.contains(pane), !waiting.contains(pane),
              owner == nil || owner == pane else { return [] }
        signingIn = nil
        hasUsedProfile = true
        explicitlyAllowed.remove(pane)
        sessionReady = true
        sawLogin.remove(pane)
        resumed.remove(pane)
        owner = nil
        let queued = waiting.sorted()
        waiting.removeAll()
        return queued.compactMap { i in targets[i].map { .load(i, $0) } }
    }

    mutating func failed(_ pane: Int) -> [PaneAction] {
        guard owner == pane else { return [] }
        if signingIn == pane { signingIn = nil }
        owner = nil
        sawLogin.remove(pane)
        resumed.remove(pane)
        guard let next = waiting.sorted().first, let id = targets[next] else { return [] }
        waiting.remove(next)
        owner = next
        return [.load(next, id)]
    }
}
