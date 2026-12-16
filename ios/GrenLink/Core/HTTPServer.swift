import Foundation
import Network

/// Une requête reçue par le petit serveur HTTP du téléphone.
struct HTTPRequest {
    var method: String
    var path: String
    var query: [String: String]
    var headers: [String: String]
    /// L'adresse IP de l'appareil qui parle.
    var remoteHost: String?
}

struct HTTPResponse {
    var status: Int
    var body = Data()
    var contentType = "application/json"

    static func json<T: Encodable>(_ value: T) -> HTTPResponse {
        HTTPResponse(status: 200, body: (try? JSONEncoder().encode(value)) ?? Data())
    }

    static func status(_ code: Int, _ message: String? = nil) -> HTTPResponse {
        guard let message else { return HTTPResponse(status: code) }
        let body = (try? JSONEncoder().encode(["message": message])) ?? Data()
        return HTTPResponse(status: code, body: body)
    }

    var reason: String {
        switch status {
        case 200: "OK"
        case 204: "No Content"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 409: "Conflict"
        case 413: "Payload Too Large"
        case 429: "Too Many Requests"
        default: "Internal Server Error"
        }
    }
}

enum HTTPError: Error {
    case closed
    case malformed
    case tooLarge
}

/// Une connexion : on lit UNE requête, on répond, on ferme.
///
/// Le corps n'est jamais lu d'un bloc : une vidéo de 4 Go passe morceau par
/// morceau, du réseau au fichier (`nextBodyChunk`).
final class HTTPConnection {
    private let connection: NWConnection
    private var buffer = Data()
    private var bodyRemaining: Int64 = 0
    private var chunked = false
    private var chunkRemaining = 0
    private var bodyFinished = false

    init(_ connection: NWConnection) {
        self.connection = connection
    }

    private var remoteHost: String? {
        guard case let .hostPort(host, _) = connection.endpoint else { return nil }
        var text: String
        switch host {
        case let .ipv4(a): text = "\(a)"
        case let .ipv6(a): text = "\(a)"
        case let .name(n, _): text = n
        @unknown default: return nil
        }
        if let i = text.firstIndex(of: "%") { text = String(text[..<i]) }
        if text.hasPrefix("::ffff:") { text = String(text.dropFirst(7)) }
        return text
    }

    /// Un morceau du réseau ; `false` quand l'autre a fermé.
    private func fill() async throws -> Bool {
        let data: Data? = try await withCheckedThrowingContinuation { cont in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, complete, error in
                if let error {
                    cont.resume(throwing: error)
                } else if let data, !data.isEmpty {
                    cont.resume(returning: data)
                } else if complete {
                    cont.resume(returning: nil)
                } else {
                    cont.resume(returning: Data())
                }
            }
        }
        guard let data else { return false }
        buffer.append(data)
        return true
    }

    private func readLine(limit: Int = 16 * 1024) async throws -> String {
        let crlf = Data("\r\n".utf8)
        while true {
            if let r = buffer.range(of: crlf) {
                let line = String(decoding: buffer[buffer.startIndex..<r.lowerBound], as: UTF8.self)
                buffer.removeSubrange(buffer.startIndex..<r.upperBound)
                return line
            }
            if buffer.count > limit { throw HTTPError.tooLarge }
            guard try await fill() else { throw HTTPError.closed }
        }
    }

    private func readHead() async throws -> HTTPRequest {
        // Une poignée de main TLS (on ne parle que http) : on coupe tout de
        // suite, l'autre réessaiera en http sans attendre son délai.
        if buffer.isEmpty { guard try await fill() else { throw HTTPError.closed } }
        if buffer.first == 0x16 { throw HTTPError.malformed }
        let first = try await readLine()
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else { throw HTTPError.malformed }
        var headers: [String: String] = [:]
        while true {
            let line = try await readLine()
            if line.isEmpty { break }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            headers[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if headers.count > 100 { throw HTTPError.tooLarge }
        }
        let target = String(parts[1])
        let components = URLComponents(string: "http://x" + target)
        var query: [String: String] = [:]
        for item in components?.queryItems ?? [] { query[item.name] = item.value ?? "" }
        chunked = headers["transfer-encoding"]?.lowercased().contains("chunked") ?? false
        bodyRemaining = Int64(headers["content-length"] ?? "") ?? 0
        bodyFinished = !chunked && bodyRemaining == 0
        return HTTPRequest(method: String(parts[0]).uppercased(), path: components?.path ?? target,
                           query: query, headers: headers, remoteHost: remoteHost)
    }

    /// Le morceau suivant du corps ; `nil` à la fin.
    func nextBodyChunk() async throws -> Data? {
        if bodyFinished { return nil }
        if chunked {
            if chunkRemaining == 0 {
                let sizeLine = try await readLine()
                let hex = sizeLine.split(separator: ";").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
                guard let size = Int(hex, radix: 16) else { throw HTTPError.malformed }
                if size == 0 {
                    // Les en-têtes de fin éventuels, puis la ligne vide.
                    while true {
                        let trailer = try await readLine()
                        if trailer.isEmpty { break }
                    }
                    bodyFinished = true
                    return nil
                }
                chunkRemaining = size
            }
            if buffer.isEmpty { guard try await fill() else { throw HTTPError.closed } }
            let n = min(chunkRemaining, buffer.count)
            let piece = Data(buffer.prefix(n))
            buffer.removeFirst(n)
            chunkRemaining -= n
            if chunkRemaining == 0 { _ = try await readLine() } // le \r\n après le morceau
            return piece
        }
        if buffer.isEmpty { guard try await fill() else { throw HTTPError.closed } }
        let n = Int(min(Int64(buffer.count), bodyRemaining))
        let piece = Data(buffer.prefix(n))
        buffer.removeFirst(n)
        bodyRemaining -= Int64(n)
        if bodyRemaining <= 0 { bodyFinished = true }
        return piece
    }

    /// Tout le corps, pour les petites requêtes JSON.
    func readBody(limit: Int = 4 * 1024 * 1024) async throws -> Data {
        var all = Data()
        while let piece = try await nextBodyChunk() {
            all.append(piece)
            if all.count > limit { throw HTTPError.tooLarge }
        }
        return all
    }

    func serve(_ handler: @escaping (HTTPRequest, HTTPConnection) async -> HTTPResponse) async {
        let response: HTTPResponse
        do {
            let request = try await readHead()
            response = await handler(request, self)
        } catch HTTPError.tooLarge {
            response = .status(413)
        } catch {
            response = .status(400)
        }
        await send(response)
    }

    private func send(_ r: HTTPResponse) async {
        var head = "HTTP/1.1 \(r.status) \(r.reason)\r\n"
        if !r.body.isEmpty { head += "Content-Type: \(r.contentType)\r\n" }
        head += "Content-Length: \(r.body.count)\r\nConnection: close\r\n\r\n"
        var data = Data(head.utf8)
        data.append(r.body)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            connection.send(content: data, contentContext: .finalMessage, isComplete: true,
                            completion: .contentProcessed { _ in cont.resume() })
        }
        // Laisser partir les derniers octets avant de fermer.
        try? await Task.sleep(for: .milliseconds(150))
        connection.cancel()
    }
}

/// Le serveur : écoute sur le port 53317 tant que l'app est ouverte.
final class HTTPServer {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "grenlink.serveur")
    var onState: ((String?) -> Void)?

    func start(port: UInt16, handler: @escaping (HTTPRequest, HTTPConnection) async -> HTTPResponse) {
        stop()
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            parameters.includePeerToPeer = false
            let listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port)!)
            listener.newConnectionHandler = { [queue] connection in
                connection.start(queue: queue)
                Task { await HTTPConnection(connection).serve(handler) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready: self?.onState?(nil)
                case let .failed(error): self?.onState?("Le port \(port) est indisponible (\(error.localizedDescription)).")
                default: break
                }
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            onState?("Impossible d'ouvrir le port \(port) : \(error.localizedDescription)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }
}
