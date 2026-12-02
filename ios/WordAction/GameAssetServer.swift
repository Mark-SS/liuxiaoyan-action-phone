import Foundation
import Network

final class GameAssetServer {
    // The fixed origin keeps WebKit's existing game save address stable.
    static let host = "127.0.0.1"
    static let port: UInt16 = 38743
    static let entry = URL(string: "http://\(host):\(port)/index.html?mobile=1")!

    private let directory: URL
    private let listener: NWListener
    private let queue = DispatchQueue(label: "game-assets")

    init(directory: URL) throws {
        self.directory = directory
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.requiredLocalEndpoint = .hostPort(
            host: NWEndpoint.Host(Self.host), port: NWEndpoint.Port(rawValue: Self.port)!
        )
        listener = try NWListener(using: parameters)
    }

    func start(onReady: @escaping (Result<URL, Error>) -> Void) {
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: DispatchQueue.main.async { onReady(.success(Self.entry)) }
            case .failed(let error): DispatchQueue.main.async { onReady(.failure(error)) }
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            connection.start(queue: self.queue)
            self.receive(connection, header: Data())
        }
        listener.start(queue: queue)
    }

    deinit { listener.cancel() }

    private func receive(_ connection: NWConnection, header: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] bytes, _, complete, error in
            guard let self, let bytes, error == nil else { connection.cancel(); return }
            var request = header
            request.append(bytes)
            if let end = request.range(of: Data([13, 10, 13, 10])) {
                let text = String(decoding: request[..<end.lowerBound], as: UTF8.self)
                self.serve(connection, request: text)
            } else if complete || request.count >= 8192 {
                self.send(connection, status: "400 Bad Request")
            } else {
                self.receive(connection, header: request)
            }
        }
    }

    private func serve(_ connection: NWConnection, request: String) {
        let lines = request.components(separatedBy: "\r\n")
        let target = lines[0].split(separator: " ")
        guard target.count == 3, target[0] == "GET" || target[0] == "HEAD",
              lines.dropFirst().contains(where: {
                  $0.caseInsensitiveCompare("Host: \(Self.host):\(Self.port)") == .orderedSame
              }),
              let path = URLComponents(string: String(target[1]))?.path, path.hasPrefix("/") else {
            send(connection, status: "400 Bad Request")
            return
        }
        let name = path == "/" ? "index.html" : String(path.dropFirst())
        guard !name.split(separator: "/", omittingEmptySubsequences: false).contains(where: {
            $0.isEmpty || $0.hasPrefix(".")
        }) else {
            send(connection, status: "404 Not Found")
            return
        }
        let file = directory.appendingPathComponent(name)
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, let length = info.fileSize,
              let handle = try? FileHandle(forReadingFrom: file) else {
            send(connection, status: "404 Not Found")
            return
        }
        let mime: String
        switch file.pathExtension {
        case "html": mime = "text/html; charset=utf-8"
        case "js": mime = "text/javascript; charset=utf-8"
        case "png": mime = "image/png"
        case "jpg": mime = "image/jpeg"
        case "md": mime = "text/plain; charset=utf-8"
        default: mime = "application/octet-stream"
        }
        send(connection, status: "200 OK", type: mime, length: length,
             file: target[0] == "GET" ? handle : nil)
    }

    private func send(_ connection: NWConnection, status: String,
                      type: String = "text/plain", length: Int = 0, file: FileHandle? = nil) {
        let header = [
            "HTTP/1.1 \(status)", "Content-Type: \(type)", "Content-Length: \(length)",
            "Connection: close", "Cache-Control: no-cache", "X-Content-Type-Options: nosniff",
            "Cross-Origin-Resource-Policy: same-origin", "", ""
        ].joined(separator: "\r\n")
        connection.send(content: Data(header.utf8), isComplete: file == nil, completion: .contentProcessed { [weak self] error in
            guard let self, let file, error == nil else { connection.cancel(); return }
            self.sendChunk(connection, file: file)
        })
    }

    private func sendChunk(_ connection: NWConnection, file: FileHandle) {
        guard let bytes = try? file.read(upToCount: 128 * 1024), !bytes.isEmpty else {
            connection.send(content: nil, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
            return
        }
        connection.send(content: bytes, isComplete: false, completion: .contentProcessed { [weak self] error in
            guard let self, error == nil else { connection.cancel(); return }
            self.sendChunk(connection, file: file)
        })
    }
}
