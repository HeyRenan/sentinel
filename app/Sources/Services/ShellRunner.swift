import Darwin
import Foundation

func shellQuote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

func isPrivilegedCancel(_ stderr: String) -> Bool {
    stderr.contains("(-128)") || stderr.contains("User canceled")
}

@discardableResult
func runShell(_ args: [String], timeout: TimeInterval = 15) -> String {
    guard let executable = args.first else { return "" }
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: executable)
    proc.arguments = Array(args.dropFirst())
    let outPipe = Pipe()
    proc.standardOutput = outPipe
    proc.standardError = FileHandle.nullDevice
    do {
        try proc.run()
    } catch {
        return ""
    }

    let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
    timer.schedule(deadline: .now() + max(0.5, timeout))
    timer.setEventHandler {
        if proc.isRunning {
            proc.terminate()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.0) {
                if proc.isRunning {
                    kill(proc.processIdentifier, SIGKILL)
                }
            }
        }
    }
    timer.resume()
    defer { timer.cancel() }

    let data = outPipe.fileHandleForReading.readDataToEndOfFile()
    proc.waitUntilExit()
    return String(data: data, encoding: .utf8) ?? ""
}

func runPrivilegedShell(_ script: String) -> (exitCode: Int32, stderr: String) {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    proc.arguments = [
        "-e", "on run argv",
        "-e", "do shell script (item 1 of argv) with administrator privileges",
        "-e", "end run",
        "--", script,
    ]
    let errPipe = Pipe()
    proc.standardOutput = FileHandle.nullDevice
    proc.standardError = errPipe
    let errData: Data
    do {
        try proc.run()
        errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
    } catch {
        return (-1, error.localizedDescription)
    }
    let errText = String(data: errData, encoding: .utf8) ?? ""
    return (proc.terminationStatus, errText)
}

func isLoopbackPortOpen(_ port: UInt16) -> Bool {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    var tv = timeval(tv_sec: 0, tv_usec: 300_000)
    _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    var addr = sockaddr_in()
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = port.bigEndian
    inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr)
    let result = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    return result == 0
}

private func writeAllBytes(_ data: Data, to fd: Int32) -> Bool {
    data.withUnsafeBytes { rawBuf in
        guard let base = rawBuf.baseAddress else { return true }
        var written = 0
        while written < rawBuf.count {
            let n = write(fd, base.advanced(by: written), rawBuf.count - written)
            if n < 0 {
                if errno == EINTR { continue }
                return false
            }
            if n == 0 { return false }
            written += n
        }
        return true
    }
}

@discardableResult
func appendUTF8Line(_ line: String, to url: URL, permissions: Int = 0o600) -> Bool {
    let parent = url.deletingLastPathComponent()
    try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)

    let data = Data(line.utf8)
    let fd = open(url.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, mode_t(permissions))
    guard fd >= 0 else { return false }
    defer { close(fd) }
    _ = fchmod(fd, mode_t(permissions))

    return writeAllBytes(data, to: fd)
}

@discardableResult
func writePrivateAtomically(_ data: Data, to url: URL, permissions: Int = 0o600) -> Bool {
    let parent = url.deletingLastPathComponent()
    do {
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
        let tmp = parent.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(permissions))
        guard fd >= 0 else { return false }
        _ = fchmod(fd, mode_t(permissions))
        let ok = writeAllBytes(data, to: fd) && fsync(fd) == 0
        close(fd)
        guard ok else {
            try? FileManager.default.removeItem(at: tmp)
            return false
        }
        if rename(tmp.path, url.path) != 0 {
            try? FileManager.default.removeItem(at: tmp)
            return false
        }
        return true
    } catch {
        return false
    }
}

func readTailUTF8(url: URL, maxBytes: Int = 512 * 1024) -> String? {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
          let fileSize = attrs[.size] as? NSNumber else {
        return nil
    }
    let size = fileSize.int64Value
    if size <= Int64(maxBytes) {
        return try? String(contentsOf: url, encoding: .utf8)
    }
    guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? fh.close() }
    let offset = UInt64(max(0, size - Int64(maxBytes)))
    do {
        try fh.seek(toOffset: offset)
        let data = try fh.readToEnd() ?? Data()
        let text = String(decoding: data, as: UTF8.self)
        if let firstNewline = text.firstIndex(of: "\n") {
            return String(text[text.index(after: firstNewline)...])
        }
        return ""
    } catch {
        return nil
    }
}
