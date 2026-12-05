import AppKit

final class DashboardProcess {
    private let resources: URL
    private let tune: (Int, Int) -> Void
    private let report: (String) -> Void
    private var task: Process?
    private var input: Pipe?
    private var lanMode = false
    private var ready = false
    private var partial = Data()
    private let home = URL(string: "http://127.0.0.1:8741/")!

    init(resources: URL, tune: @escaping (Int, Int) -> Void, report: @escaping (String) -> Void) {
        self.resources = resources
        self.tune = tune
        self.report = report
    }

    func start(lan: Bool) {
        if task?.isRunning == true && lanMode == lan {
            if ready { NSWorkspace.shared.open(home) }
            return
        }
        stop()
        let child = Process()
        let pipe = Pipe()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        child.arguments = [resources.appendingPathComponent("dashboard.py").path, "--mac-viewer"] + (lan ? ["--lan"] : [])
        child.standardOutput = pipe
        child.standardError = FileHandle.nullDevice
        input = pipe
        task = child
        lanMode = lan
        partial.removeAll()
        ready = false
        pipe.fileHandleForReading.readabilityHandler = { [weak self, weak child] handle in
            let bytes = handle.availableData
            if bytes.isEmpty { handle.readabilityHandler = nil; return }
            DispatchQueue.main.async {
                guard let self, let child, self.task === child else { return }
                self.lines(bytes)
            }
        }
        child.terminationHandler = { [weak self] finished in
            DispatchQueue.main.async {
                guard let self, self.task === finished else { return }
                self.input?.fileHandleForReading.readabilityHandler = nil
                self.task = nil
                self.input = nil
                self.report(self.ready ? "The dashboard stopped." : "The dashboard could not start on port 8741.")
            }
        }
        do { try child.run() }
        catch { stop(); report("The dashboard could not start. \(error.localizedDescription)") }
    }

    private func lines(_ bytes: Data) {
        partial.append(bytes)
        while let end = partial.firstIndex(of: 10) {
            let line = String(decoding: partial[..<end], as: UTF8.self)
            partial.removeSubrange(...end)
            if line == "Dashboard on port 8741" {
                ready = true
                NSWorkspace.shared.open(home)
            } else {
                let parts = line.split(separator: " ")
                if parts.count == 3, parts[0] == "TUNE", let pane = Int(parts[1]),
                   (1...2).contains(pane), let id = Int(parts[2]) { tune(pane - 1, id) }
            }
        }
    }

    func stop() {
        let child = task
        task = nil
        input?.fileHandleForReading.readabilityHandler = nil
        input = nil
        if let child, child.isRunning {
            child.terminate()
            child.waitUntilExit()
        }
        ready = false
    }
}
