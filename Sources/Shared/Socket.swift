import Foundation
import Darwin

/// The Unix socket the app listens on and the CLI talks to: one JSON object per line each way.
enum IPC {
    /// How long the app's socket thread waits for the main thread to answer one request.
    static let replyTimeout: TimeInterval = 30
    static let readChunk = 65536
    static let listenBacklog: Int32 = 8
    static let newline = UInt8(ascii: "\n")
    /// Where `snapshot` writes when no path is given.
    static let defaultSnapshot = "/tmp/lantern.png"

    /// Run `body` with a `sockaddr` for `path`. Nil (and nothing runs) when the path does not fit in `sun_path`.
    static func withAddress<R>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> R) -> R? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard path.utf8.count < capacity else { return nil }
        withUnsafeMutablePointer(to: &addr.sun_path) { p in
            p.withMemoryRebound(to: CChar.self, capacity: capacity) { _ = strlcpy($0, path, capacity) }
        }
        return withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }

    /// Read from `fd` until a newline or EOF. Nil when the peer closed before sending anything.
    static func readLine(_ fd: Int32) -> Data? {
        var buf = Data()
        var chunk = [UInt8](repeating: 0, count: readChunk)
        while !buf.contains(newline) {
            let n = read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            buf.append(chunk, count: n)
        }
        return buf.isEmpty ? nil : buf
    }

    /// Write one JSON object followed by a newline.
    static func writeLine(_ fd: Int32, _ obj: [String: Any]) {
        var out = JSON.data(obj) ?? Data("{}".utf8)
        out.append(newline)
        let written = out.withUnsafeBytes { write(fd, $0.baseAddress, out.count) }
        if written != out.count { Log.ipc.error("short socket write: \(written) of \(out.count) bytes") }
    }
}
