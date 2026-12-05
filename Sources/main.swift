import AppKit
import CryptoKit

if CommandLine.arguments.contains("--version") {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    print("IceMiceTV \(version)")
    exit(0)
}

if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--trash-old-version" {
    do {
        try FileManager.default.trashItem(at: URL(fileURLWithPath: CommandLine.arguments[2]), resultingItemURL: nil)
        exit(0)
    } catch {
        fputs("Could not move the old item to Trash. \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}

// Ask only running copies of this viewer to quit before a user-requested update.
// A stale keychain sheet can leave the old viewer unable to handle a normal quit.
if CommandLine.arguments.contains("--quit-previous-viewer") {
    let mine = ProcessInfo.processInfo.processIdentifier
    let bundleName = Set(["IceMiceTV.app", "IceMice.app", "Rink Guide.app", "RinkGuide.app"])
    let old = NSWorkspace.shared.runningApplications.filter { app in
        guard app.processIdentifier != mine, let id = app.bundleIdentifier,
              let url = app.bundleURL, bundleName.contains(url.lastPathComponent) else { return false }
        if id.range(of: #"^org\.icemicetv\.viewer\.build-[0-9a-f]{24}$"#, options: .regularExpression) != nil { return true }
        guard id.range(of: #"^[^.]+\.[^.]+\.(?:rinkguide|(?:icemice|icemicetv)\.build-[0-9a-f]{24})$"#,
                       options: .regularExpression) != nil else { return false }
        let publisher = id.split(separator: ".").prefix(2).joined(separator: ".")
        let digest = SHA256.hash(data: Data(publisher.utf8)).map { String(format: "%02x", $0) }.joined()
        return digest == "43335d82fdf628ed20b58c0c4ef203ce72fa7e3e9873727328947440280a9919"
    }
    old.forEach { _ = $0.terminate() }
    func waitForExit(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while old.contains(where: { !$0.isTerminated }) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
    }
    waitForExit(4)
    old.filter { !$0.isTerminated }.forEach { _ = $0.forceTerminate() }
    waitForExit(3)
    exit(old.allSatisfy { $0.isTerminated } ? 0 : 1)
}

let application = NSApplication.shared
let viewer = Viewer()
application.setActivationPolicy(.regular)
application.delegate = viewer
application.run()
