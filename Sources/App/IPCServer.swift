import Foundation
import Darwin

/// Line-delimited JSON over a Unix socket. Each connection carries one request and one reply.
/// The handler runs on the main thread and may reply asynchronously.
final class IPCServer {
    typealias Reply = ([String: Any]) -> Void
    private var fd: Int32 = -1
    private let handler: ([String: Any], @escaping Reply) -> Void
    init(handler: @escaping ([String: Any], @escaping Reply) -> Void) { self.handler = handler }

    func start() {
        let path = LPaths.socket
        unlink(path)   // a stale socket from a crashed run would make bind fail
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { Log.ipc.error("socket() failed: errno=\(errno)"); return }
        guard let bound = IPC.withAddress(path, { bind(fd, $0, $1) }) else {
            Log.ipc.error("socket path too long for sun_path"); return
        }
        guard bound == 0, listen(fd, IPC.listenBacklog) == 0 else { Log.ipc.error("cannot bind the socket: errno=\(errno)"); return }
        chmod(path, 0o600)   // only this user may drive the viewer
        Thread.detachNewThread { [weak self] in self?.acceptLoop() }
    }

    func stop() { if fd >= 0 { close(fd) }; unlink(LPaths.socket) }

    private func acceptLoop() {
        while true {
            let c = accept(fd, nil, nil)
            if c < 0 { return }   // the listening socket was closed by stop()
            Thread.detachNewThread { [weak self] in self?.serve(c) }
        }
    }

    private func serve(_ c: Int32) {
        defer { close(c) }
        guard let line = IPC.readLine(c) else { return }
        guard let obj = JSON.object(line) else {
            Log.ipc.error("request is not a JSON object")
            return IPC.writeLine(c, ["error": "request is not a JSON object"])
        }
        let sem = DispatchSemaphore(value: 0)
        var result: [String: Any] = ["error": "Lantern did not answer in time"]
        DispatchQueue.main.async { [handler] in
            handler(obj) { r in result = r; sem.signal() }
        }
        if sem.wait(timeout: .now() + IPC.replyTimeout) == .timedOut {
            Log.ipc.error("request timed out: cmd=\(obj["cmd"] as? String ?? "?", privacy: .public)")
        }
        IPC.writeLine(c, result)
    }
}
