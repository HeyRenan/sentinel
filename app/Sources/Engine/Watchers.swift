import Darwin
import Foundation

/// Event-driven kernel watcher using GCD `DispatchSource` (kqueue) with 0% idle CPU.
final class PathWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.sentinel.pathwatcher", qos: .utility)
    private let plistDirs: [String]
    private let plistSet: Set<String>
    private let configSet: Set<String>
    private let watchedPaths: [String]
    private let onPersistChange: @Sendable () -> Void
    private let onBackdoorChange: @Sendable () -> Void
    private let onConfigChange: (@Sendable () -> Void)?

    private var sources: [String: DispatchSourceFileSystemObject] = [:]
    private var debounceWork: DispatchWorkItem?
    private var pendingPersist = false
    private var pendingBackdoor = false
    private var pendingConfig = false
    private var needsRebuild = false
    private var isRunning = false

    init(
        plistDirs: [String],
        configPaths: [String] = [],
        onPersistChange: @escaping @Sendable () -> Void,
        onBackdoorChange: @escaping @Sendable () -> Void,
        onConfigChange: (@Sendable () -> Void)? = nil
    ) {
        self.plistDirs = plistDirs
        self.plistSet = Set(plistDirs)
        self.configSet = Set(configPaths)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let sshDir = (home as NSString).appendingPathComponent(".ssh")
        let authKeys = (sshDir as NSString).appendingPathComponent("authorized_keys")
        var seen: Set<String> = []
        self.watchedPaths = (plistDirs + ["/etc", "/etc/hosts", sshDir, authKeys] + configPaths).filter { seen.insert($0).inserted }
        self.onPersistChange = onPersistChange
        self.onBackdoorChange = onBackdoorChange
        self.onConfigChange = onConfigChange
    }

    func start() {
        queue.async { [weak self] in
            guard let self, !self.isRunning else { return }
            self.isRunning = true
            self.rebuildWatches()
        }
    }

    func stop() {
        queue.sync {
            isRunning = false
            debounceWork?.cancel()
            debounceWork = nil
            cancelAllSources()
        }
    }

    private func cancelAllSources() {
        for source in sources.values {
            source.cancel()
        }
        sources.removeAll()
    }

    private func rebuildWatches() {
        cancelAllSources()
        guard isRunning else { return }
        for path in watchedPaths {
            guard FileManager.default.fileExists(atPath: path) else { continue }
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }

            let mask: DispatchSource.FileSystemEvent = [.write, .delete, .rename, .attrib, .extend]
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: mask,
                queue: queue
            )
            source.setEventHandler { [weak self, weak source] in
                guard let self, self.isRunning, let source else { return }
                let flags = source.data
                if self.plistSet.contains(path) {
                    self.pendingPersist = true
                }
                if self.configSet.contains(path) {
                    self.pendingConfig = true
                } else {
                    self.pendingBackdoor = true
                }
                if flags.contains(.delete) || flags.contains(.rename) {
                    self.needsRebuild = true
                }
                self.scheduleFlush()
            }
            source.setCancelHandler {
                close(fd)
            }
            sources[path] = source
            source.resume()
        }
    }

    private func scheduleFlush() {
        debounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning else { return }
            let runPersist = self.pendingPersist
            let runBackdoor = self.pendingBackdoor
            let runConfig = self.pendingConfig
            let shouldRebuild = self.needsRebuild
            self.pendingPersist = false
            self.pendingBackdoor = false
            self.pendingConfig = false
            self.needsRebuild = false

            if runPersist {
                self.onPersistChange()
            }
            if runBackdoor {
                self.onBackdoorChange()
            }
            if runConfig {
                self.onConfigChange?()
            }
            if shouldRebuild {
                self.rebuildWatches()
            }
        }
        debounceWork = work
        queue.asyncAfter(deadline: .now() + 0.35, execute: work)
    }
}

/// Real-time unified log stream watcher for SSH, Screen Sharing, and login authentication events.
final class AuthStreamWatcher: @unchecked Sendable {
    private static let authOkTokens = [
        "accepted password",
        "accepted publickey",
        "accepted keyboard-interactive",
        "authentication succeeded",
        "session started",
    ]
    private static let authBadTokens = [
        "failed password",
        "failed publickey",
        "authentication failure",
        "authentication failed",
        "invalid user",
        "incorrect password",
    ]
    private static let predicate =
        #"process == "sshd" OR process == "sshd-session" OR process == "sshd-auth" OR process == "screensharingd" OR process == "login""#
    private static let actorRegex = try? NSRegularExpression(pattern: #" for (?:invalid user )?(\S+) from (\S+)"#)

    private let queue = DispatchQueue(label: "com.sentinel.authstream", qos: .utility)
    private let onAuthEvent: @Sendable (_ ok: Bool, _ service: String, _ who: String, _ detail: String) -> Void

    private var process: Process?
    private var pipe: Pipe?
    private var buffer = Data()
    private var lastBody = ""
    private var isRunning = false

    init(onAuthEvent: @escaping @Sendable (_ ok: Bool, _ service: String, _ who: String, _ detail: String) -> Void) {
        self.onAuthEvent = onAuthEvent
    }

    func start() {
        queue.async { [weak self] in
            guard let self, !self.isRunning else { return }
            self.isRunning = true
            self.launchStream()
        }
    }

    func stop() {
        queue.sync {
            isRunning = false
            teardownProcess()
        }
    }

    private func teardownProcess() {
        if let pipe {
            pipe.fileHandleForReading.readabilityHandler = nil
            try? pipe.fileHandleForReading.close()
        }
        pipe = nil
        if let proc = process {
            proc.terminationHandler = nil
            if proc.isRunning {
                proc.terminate()
                DispatchQueue.global(qos: .utility).async {
                    let deadline = Date().addingTimeInterval(1.0)
                    while proc.isRunning && Date() < deadline {
                        usleep(50_000)
                    }
                    if proc.isRunning {
                        kill(proc.processIdentifier, SIGKILL)
                    }
                    proc.waitUntilExit()
                }
            } else {
                proc.waitUntilExit()
            }
        }
        process = nil
        buffer.removeAll(keepingCapacity: false)
    }

    private func launchStream() {
        teardownProcess()
        guard isRunning else { return }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        proc.arguments = ["stream", "--style", "compact", "--predicate", Self.predicate]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard let self else { return }
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            self.queue.async { [weak self] in
                self?.consume(chunk)
            }
        }

        proc.terminationHandler = { [weak self] _ in
            guard let self else { return }
            self.queue.asyncAfter(deadline: .now() + 5.0) { [weak self] in
                guard let self, self.isRunning else { return }
                self.launchStream()
            }
        }

        do {
            try proc.run()
            self.process = proc
            self.pipe = outPipe
        } catch {
            queue.asyncAfter(deadline: .now() + 10.0) { [weak self] in
                guard let self, self.isRunning else { return }
                self.launchStream()
            }
        }
    }

    private func consume(_ chunk: Data) {
        guard isRunning else { return }
        buffer.append(chunk)
        let newline: UInt8 = 0x0A
        while let range = buffer.firstRange(of: Data([newline])) {
            let lineData = buffer.subdata(in: 0..<range.lowerBound)
            buffer.removeSubrange(0..<range.upperBound)
            guard let line = String(data: lineData, encoding: .utf8) else { continue }
            processLine(line)
        }
        if buffer.count > 65536 {
            buffer.removeAll(keepingCapacity: true)
        }
    }

    private func processLine(_ line: String) {
        let body = Self.stripTimestampPrefix(line).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, body != lastBody else { return }
        let low = body.lowercased()

        let isOk = Self.authOkTokens.contains { low.contains($0) }
        let isBad = Self.authBadTokens.contains { low.contains($0) }
        guard isOk || isBad else { return }

        lastBody = body
        let service = low.contains("sshd") ? "SSH" : (low.contains("screensharing") ? "Tela" : "Login")
        let who = Self.extractActor(from: body)
        onAuthEvent(isOk, service, who, String(body.prefix(200)))
    }

    static func stripTimestampPrefix(_ line: String) -> String {
        if let range = line.range(of: #"^\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2}\.\d+\s+"#, options: .regularExpression) {
            return String(line[range.upperBound...])
        }
        return line
    }

    static func extractActor(from body: String) -> String {
        guard let regex = actorRegex,
              let match = regex.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
              let userRange = Range(match.range(at: 1), in: body),
              let hostRange = Range(match.range(at: 2), in: body) else {
            return tr("origin hidden by macOS", pt: "origem oculta pelo macOS")
        }
        return "\(body[userRange]) \(tr("from", pt: "de")) \(body[hostRange])"
    }
}
